#!/usr/bin/env bash
# VITA · Prüfungen des Wächters (Sicherheitsprüfung von außen). Endet mit 1, sobald eine Prüfung fehlschlägt.
# Nur Bordmittel: bash, curl, openssl, sha256sum, timeout (kein jq, keine fremden Actions).
#
#   VITA_DOMAIN              Adresse des Pilot-Servers
#   VITA_ERWARTETE_INDEX     index.html aus dem Repo (Vergleich per SHA-256, erkennt Manipulation)
#   VITA_ERWARTETE_VERSION   VERSION.json aus dem Repo (Standard: neben VITA_ERWARTETE_INDEX)
#   VITA_WARTEN_SEK          so lange auf die neue Version warten (Server holt alle 2 Minuten)
# Nur für lokale Tests:
#   VITA_URL                 statt https://<VITA_DOMAIN> (z. B. http://localhost:8080)
#   VITA_OHNE_TLS=1          HTTP→HTTPS, TLS-Versionen und Zertifikat überspringen
#   VITA_OHNE_PORT=1         Port-Prüfung überspringen
#   VITA_TLS_PORT, VITA_SSH_PORT  andere Ports als 443 und 22
set -uo pipefail

DOMAIN="${VITA_DOMAIN:?VITA_DOMAIN fehlt}"
URL="${VITA_URL:-https://$DOMAIN}"
INDEX="${VITA_ERWARTETE_INDEX:?VITA_ERWARTETE_INDEX fehlt}"
VERSION="${VITA_ERWARTETE_VERSION:-$(dirname "$INDEX")/VERSION.json}"
WARTEN="${VITA_WARTEN_SEK:-600}"
OHNE_TLS="${VITA_OHNE_TLS:-0}"
OHNE_PORT="${VITA_OHNE_PORT:-0}"
TLS_PORT="${VITA_TLS_PORT:-443}"
SSH_PORT="${VITA_SSH_PORT:-22}"

# Erwartete Sicherheits-Kopfzeilen, 1:1 wie vercel.json und /etc/vita/vita-gemeinsam.caddy
# (deploy/hetzner/test-lokal.sh prüft, dass diese Liste genau vercel.json entspricht).
ERWARTET=(
  "content-security-policy: default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'; upgrade-insecure-requests"
  "strict-transport-security: max-age=63072000; includeSubDomains"
  "x-content-type-options: nosniff"
  "x-frame-options: DENY"
  "referrer-policy: strict-origin-when-cross-origin"
  "permissions-policy: camera=(), microphone=(), geolocation=(), payment=(), usb=(), browsing-topics=()"
  "cross-origin-opener-policy: same-origin"
)

ANZAHL=0
FEHLER=0
ok() { ANZAHL=$((ANZAHL + 1)); echo "OK      $*"; }
rot() { ANZAHL=$((ANZAHL + 1)); FEHLER=$((FEHLER + 1)); echo "FEHLER  $*"; }
code() { local c; c="$(curl -sS --max-time 20 -o /dev/null -w '%{http_code}' "$@" 2>/dev/null)"; echo "${c:-000}"; }
kopf() { curl -sS --max-time 20 -D - -o /dev/null "$@" 2>/dev/null | tr -d '\r'; }
wert() { # wert <kopfzeilen> <name>: erster Wert dieser Kopfzeile (ohne Groß/klein beim Namen)
  printf '%s\n' "$1" | awk -v n="$2" 'tolower(substr($0,1,length(n)+1))==tolower(n)":" {sub(/^[^:]*:[ ]*/,""); print; exit}'
}
fehlende_kopfzeilen() { # fehlende_kopfzeilen <kopfzeilen>: Namen der fehlenden oder abweichenden
  local zeile name f=""
  for zeile in "${ERWARTET[@]}"; do
    name="${zeile%%:*}"
    [ "$name: $(wert "$1" "$name")" = "$zeile" ] || f="$f $name"
  done
  printf '%s' "${f# }"
}
antwort() { case "${1:-000}" in 000) echo "keine Antwort" ;; *) echo "Antwort $1" ;; esac; }
quell_commit() { grep -Eo '"quelle_commit"[[:space:]]*:[[:space:]]*"[0-9a-f]{40}"' | grep -Eo '[0-9a-f]{40}' | head -n 1; }

echo "VITA-Wächter · $(date -u '+%d.%m.%Y %H:%M') UTC · prüft $URL von außen"
SOLL_SHA="$(sha256sum "$INDEX" | awk '{print $1}')"
SOLL_COMMIT=""
[ -f "$VERSION" ] && SOLL_COMMIT="$(quell_commit < "$VERSION" || true)"
echo "Erwartet laut Repo: index.html $SOLL_SHA · Quell-Commit ${SOLL_COMMIT:-unbekannt}"
echo

# 1) Auf die Version aus dem Repo warten (der Server holt sie alle 2 Minuten).
ENDE=$((SECONDS + WARTEN))
while :; do
  IST_SHA="$(curl -sS --max-time 20 "$URL/pilot" 2>/dev/null | sha256sum | awk '{print $1}')"
  IST_COMMIT="$(curl -sS --max-time 20 "$URL/VERSION.json" 2>/dev/null | quell_commit || true)"
  [ "$IST_SHA" = "$SOLL_SHA" ] && [ -n "$SOLL_COMMIT" ] && [ "$IST_COMMIT" = "$SOLL_COMMIT" ] && break
  [ "$SECONDS" -ge "$ENDE" ] && break
  sleep 30
done
if [ "$IST_SHA" = "$SOLL_SHA" ]; then
  ok "Die App auf dem Server ist genau die aus dem Repo (Prüfsumme der index.html gleich)."
else
  rot "Die App auf dem Server weicht vom Repo ab (index.html $IST_SHA statt $SOLL_SHA). Alte Version oder verändert."
fi
if [ -z "$SOLL_COMMIT" ]; then
  rot "VERSION.json im Repo fehlt oder ist unlesbar: Stand nicht vergleichbar."
elif [ "$IST_COMMIT" = "$SOLL_COMMIT" ]; then
  ok "VERSION.json auf dem Server nennt denselben Quell-Commit wie das Repo (${SOLL_COMMIT:0:7})."
else
  rot "VERSION.json auf dem Server nennt ${IST_COMMIT:-nichts} statt ${SOLL_COMMIT:0:7}: Der Server hat den neuen Stand nicht."
fi

# 2) Seiten erreichbar.
C="$(code "$URL/pilot")"
if [ "$C" = 200 ]; then ok "Pilot-Seite /pilot lädt (200)."; else rot "Pilot-Seite /pilot lädt nicht ($(antwort "$C") statt 200)."; fi
C="$(code "$URL/willkommen?demo=1")"
if [ "$C" = 200 ]; then ok "Beispiel-App /willkommen?demo=1 lädt (200)."; else rot "Beispiel-App /willkommen?demo=1 lädt nicht ($(antwort "$C") statt 200)."; fi

# 3) Sicherheits-Kopfzeilen auf /pilot: alle 7 genau wie vercel.json, nichts Verräterisches.
K="$(kopf "$URL/pilot")"
F="$(fehlende_kopfzeilen "$K")"
if [ -z "$F" ]; then ok "Alle 7 Sicherheits-Kopfzeilen auf /pilot stimmen genau."; else rot "Sicherheits-Kopfzeilen auf /pilot fehlen oder weichen ab: $F"; fi
if [ -z "$(wert "$K" server)" ]; then ok "Keine Server-Kopfzeile (verrät keine Software-Version)."; else rot "Server-Kopfzeile wird gesendet ('$(wert "$K" server)')."; fi
if [ -z "$(wert "$K" alt-svc)" ]; then ok "Keine alt-svc-Kopfzeile (kein HTTP/3-Angebot, wie geplant)."; else rot "alt-svc-Kopfzeile wird gesendet ('$(wert "$K" alt-svc)')."; fi

# 4) Startseite leitet auf /pilot.
K="$(kopf "$URL/")"
C="$(printf '%s\n' "$K" | awk 'NR==1 {print $2}')"
LOC="$(wert "$K" location)"
if [ "$C" = 302 ] && { [ "$LOC" = "/pilot" ] || [ "$LOC" = "$URL/pilot" ]; }; then ok "Startseite / leitet auf /pilot (302)."; else rot "Startseite / leitet nicht auf /pilot ($(antwort "$C") '$LOC')."; fi

# 5) Keine Schnittstelle auf diesem Server, auch Fehlerseiten mit Sicherheits-Kopfzeilen.
for p in /api/me /api; do
  K="$(kopf "$URL$p")"
  C="$(printf '%s\n' "$K" | awk 'NR==1 {print $2}')"
  F="$(fehlende_kopfzeilen "$K")"
  if [ "$C" = 404 ] && [ -z "$F" ]; then
    ok "$p gibt es nicht (404), mit allen Sicherheits-Kopfzeilen."
  else
    rot "$p: $(antwort "$C") statt 404${F:+, Kopfzeilen fehlen: $F}."
  fi
done

# 6) Fehlende Programmdatei: 404 und nie zwischenspeichern (kein Rückfall auf die App).
K="$(kopf "$URL/assets/gibt-es-nicht.js")"
C="$(printf '%s\n' "$K" | awk 'NR==1 {print $2}')"
CC="$(wert "$K" cache-control)"
if [ "$C" = 404 ] && [ "$CC" = "no-store" ]; then ok "Fehlende Datei unter /assets: 404 und nicht zwischengespeichert."; else rot "Fehlende Datei unter /assets: $(antwort "$C"), Cache-Control '$CC' (erwartet 404 und no-store)."; fi

# 7) Fernwartung (SSH, Port 22) von außen zu.
if [ "$OHNE_PORT" != 1 ]; then
  if timeout 5 bash -c "</dev/tcp/$DOMAIN/$SSH_PORT" 2>/dev/null; then
    rot "Port $SSH_PORT (Fernwartung) ist von außen offen. In der Hetzner-Firewall wieder schließen."
  else
    ok "Port $SSH_PORT (Fernwartung) ist von außen zu."
  fi
fi

if [ "$OHNE_TLS" != 1 ]; then
  # 8) http:// leitet auf https:// um.
  K="$(kopf "http://$DOMAIN/pilot")"
  C="$(printf '%s\n' "$K" | awk 'NR==1 {print $2}')"
  LOC="$(wert "$K" location)"
  case "$C:$LOC" in
    3??:https://"$DOMAIN"/*) ok "Unverschlüsselter Aufruf (http) wird auf https umgeleitet ($C)." ;;
    *) rot "Unverschlüsselter Aufruf (http) wird nicht auf https umgeleitet ($(antwort "$C") '$LOC')." ;;
  esac

  # 9) TLS-Versionen: alte (1.0, 1.1) abgelehnt, aktuelle (1.2, 1.3) gehen.
  #    SECLEVEL=0, damit der Prüf-Rechner die alten Versionen überhaupt anbieten kann.
  tls_versuch() { echo | timeout 15 openssl s_client -connect "$DOMAIN:$TLS_PORT" -servername "$DOMAIN" "$1" -cipher 'DEFAULT:@SECLEVEL=0' 2>&1; }
  for v in "1.0:-tls1" "1.1:-tls1_1"; do
    name="${v%%:*}"
    if AUS="$(tls_versuch "${v#*:}")"; then
      rot "TLS $name wird angenommen: alte, unsichere Verschlüsselung ist erlaubt."
    elif grep -qi 'no protocols available' <<< "$AUS"; then
      rot "TLS $name nicht prüfbar: Der Prüf-Rechner kann TLS $name nicht anbieten (Prüfung anpassen)."
    else
      ok "TLS $name wird abgelehnt (alte, unsichere Verschlüsselung geht nicht)."
    fi
  done
  for v in "1.2:-tls1_2" "1.3:-tls1_3"; do
    name="${v%%:*}"
    if tls_versuch "${v#*:}" >/dev/null; then ok "TLS $name geht (sichere Verschlüsselung)."; else rot "TLS $name geht nicht: Browser können die Seite womöglich nicht sicher öffnen."; fi
  done

  # 10) Zertifikat: von Let's Encrypt, vertrauenswürdig, passt zur Adresse, > 14 Tage gültig.
  VERB="$(echo | timeout 15 openssl s_client -connect "$DOMAIN:$TLS_PORT" -servername "$DOMAIN" -verify_hostname "$DOMAIN" 2>/dev/null)"
  ZERT="$(printf '%s\n' "$VERB" | openssl x509 2>/dev/null)"
  if [ -z "$ZERT" ]; then
    rot "Kein Zertifikat erhalten: Die Seite ist nicht sicher (https) erreichbar."
  else
    AUSSTELLER="$(printf '%s\n' "$ZERT" | openssl x509 -noout -issuer 2>/dev/null)"
    if grep -Eq "O ?= ?Let's Encrypt" <<< "$AUSSTELLER"; then ok "Zertifikat stammt von Let's Encrypt."; else rot "Zertifikat stammt nicht von Let's Encrypt (${AUSSTELLER#issuer=})."; fi
    if printf '%s\n' "$ZERT" | openssl x509 -noout -checkhost "$DOMAIN" 2>/dev/null | grep -q 'does match' \
       && grep -q 'Verify return code: 0 (ok)' <<< "$VERB"; then
      ok "Zertifikat passt zur Adresse $DOMAIN und ist vertrauenswürdig."
    else
      rot "Zertifikat passt nicht zur Adresse $DOMAIN oder ist nicht vertrauenswürdig ($(grep -o 'Verify return code: .*' <<< "$VERB" | head -n 1))."
    fi
    if printf '%s\n' "$ZERT" | openssl x509 -noout -checkend $((14 * 86400)) >/dev/null 2>&1; then
      ok "Zertifikat ist noch mehr als 14 Tage gültig (bis $(printf '%s\n' "$ZERT" | openssl x509 -noout -enddate | cut -d= -f2))."
    else
      rot "Zertifikat läuft in weniger als 14 Tagen ab (Caddy erneuert es normalerweise selbst)."
    fi
  fi
fi

echo
if [ "$FEHLER" -ne 0 ]; then
  echo "Zusammenfassung: $((ANZAHL - FEHLER)) von $ANZAHL Prüfungen in Ordnung, $FEHLER mit FEHLER."
  echo "Was tun: Die Zeilen mit FEHLER sagen, was nicht stimmt. Anleitung: deploy/hetzner/NOTFALL.md im VITA-Repo."
  echo "Wächter: ROT"
  exit 1
fi
echo "Zusammenfassung: alle $ANZAHL Prüfungen in Ordnung."
echo "Wächter: alles grün"

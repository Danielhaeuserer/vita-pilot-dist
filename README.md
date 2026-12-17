# vita-pilot-dist

Dieses Repo enthält **nur die fertige VITA-Webseite** für den Pilot-Server (Ordner `site/`).
Kein Quellcode, keine Zugangsdaten, keine Nutzerdaten.

- Geschrieben wird es ausschließlich von `scripts/deploy-dist.sh` aus dem privaten VITA-Repo. Bitte nicht von Hand ändern.
- Der Pilot-Server holt sich den Stand von `main` alle 2 Minuten selbst und prüft ihn vor dem Umschalten.
- `site/VERSION.json` nennt den Quell-Commit und die Bauzeit.
- Der Wächter (`.github/workflows/waechter.yml`, Prüfungen in `.github/waechter.sh`) prüft den Server von außen: alle 15 Minuten, nach jedem Push und von Hand (Actions › Waechter › „Run workflow“). Geprüft wird: genau diese `index.html` und dieser Quell-Commit (`VERSION.json`) werden ausgeliefert, die 7 Sicherheits-Kopfzeilen stimmen, keine `Server`-/`alt-svc`-Kopfzeile, `/` → `/pilot`, `/api` gibt es nicht, http → https, nur TLS 1.2/1.3, Zertifikat von Let's Encrypt (passt, > 14 Tage gültig), Port 22 von außen zu. Jede Prüfung ist eine Zeile `OK` oder `FEHLER`; bei einem Fehler wird der Lauf rot und GitHub schickt eine E-Mail.

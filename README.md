# maat

**Persönliche Planung auf Apple Kalender und Erinnerungen.**

maat führt Termine, Aufgaben und Fristen aus Apple Kalender und Erinnerungen in einer Ansicht zusammen, ohne eine der beiden Apps zu ersetzen. Darauf plant man Tage und Wochen nach verfügbarer Zeit, Fristen und Bereichen, auf Wunsch mit einem Sprachmodell, dessen Schreibvorschläge erst nach Bestätigung in maat wirksam werden.

## Voraussetzungen

- macOS 15 oder neuer.
- Installiertes Xcode, nur als Toolchain (Compiler, SDKs); es gibt kein Xcode-Projekt.
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (das Bauskript setzt diesen Wert, falls er fehlt).

## Bauen und starten

```sh
scripts/build-app.sh
open .build/app/maat.app
```

Das Skript baut das SwiftPM-Produkt `MaatMac`, legt daraus `.build/app/maat.app` an, signiert und prüft das Bundle; es startet die App nie. `MAAT_CONFIGURATION=release` baut die Release-Variante (Vorgabe `debug`).

**Demo-Modus** für Präsentationen: synthetische Daten, kein Zugriff auf Kalender oder Erinnerungen, kein Schlüssel nötig.

```sh
open .build/app/maat.app --args --demo
```

## Signatur

Das Skript wählt die Signier-Identität so:

1. Ist `MAAT_SIGN_IDENTITY` gesetzt, wird diese Identität verwendet; `-` bedeutet Ad-hoc-Signatur (z. B. `MAAT_SIGN_IDENTITY=- scripts/build-app.sh`).
2. Sonst verwendet es das Zertifikat «maat Local Signing», wenn `security find-identity -p codesigning` es im Schlüsselbund findet.
3. Sonst signiert es ad hoc.

Das Skript legt das Zertifikat nicht selbst an. Wer eine gleichbleibende lokale Signatur möchte, legt es einmalig in der App «Schlüsselbundverwaltung» an: Menü «Schlüsselbundverwaltung» › «Zertifikatsassistent» › «Zertifikat erstellen …», Name `maat Local Signing`, Identitätstyp «Selbst signierter Stamm», Zertifikattyp «Codesignatur». Ein kostenpflichtiges Apple-Konto ist nicht nötig.

## Daten und Zugriffe

- maats eigene Daten (Bereiche, Zuordnungen, gebuchte Zeiten, Vorschläge, Einstellungen) liegen lokal in `~/Library/Application Support/maat/maat.store`. Termine und Erinnerungen bleiben in Apple Kalender und Erinnerungen.
- Zugangsdaten für Modellanbieter liegen nur im Schlüsselbund.
- macOS fragt beim ersten Bedarf nach Zugriff auf Kalender, Erinnerungen und den Schlüsselbund sowie, für einen OpenAI-kompatiblen Anbieter im lokalen Netzwerk, nach Zugriff auf das lokale Netzwerk. Diese Abfragen beantwortet nur die Person, die maat nutzt; der Zugriff lässt sich später in den Systemeinstellungen ändern.

## Prüfungen für Entwickler

Im Ordner `MaatKit/`:

```sh
swift build
swift test
```

Die Tests laufen ohne Zugriff auf echte Apple-Daten, den Schlüsselbund oder das Netzwerk.

<sub>[Erste Präsentation](docs/initial-presentation-maat.pdf)<br>
Frei für persönliche und nicht kommerzielle Nutzung · kommerzielle Nutzung nur mit Erlaubnis · [PolyForm Noncommercial 1.0.0](LICENSE.md)</sub>

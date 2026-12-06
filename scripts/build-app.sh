#!/usr/bin/env bash
# Baut das SwiftPM-Produkt MaatMac und legt daraus .build/app/maat.app an, signiert und
# geprüft. Das Skript startet die App nie.
#
# Umgebungsvariablen:
#   DEVELOPER_DIR        Toolchain; Vorgabe /Applications/Xcode.app/Contents/Developer (L3)
#   MAAT_CONFIGURATION   debug (Vorgabe) oder release
#   MAAT_SIGN_IDENTITY   Signier-Identität; "-" = ad hoc. Ohne Angabe: "maat Local Signing",
#                        falls `security find-identity -p codesigning` sie nennt, sonst ad hoc.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PACKAGE_DIR="$ROOT/MaatKit"
INFO_PLIST="$ROOT/App/Info.plist"
APP_DIR="$ROOT/.build/app/maat.app"
DEFAULT_IDENTITY="maat Local Signing"

if [[ -z "${DEVELOPER_DIR:-}" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

CONFIGURATION="${MAAT_CONFIGURATION:-debug}"

swift build --package-path "$PACKAGE_DIR" --configuration "$CONFIGURATION" --product MaatMac

BIN_DIR="$(swift build --package-path "$PACKAGE_DIR" --configuration "$CONFIGURATION" --show-bin-path)"
BINARY="$BIN_DIR/MaatMac"
if [[ ! -x "$BINARY" ]]; then
    echo "error: Binary nicht gefunden: $BINARY" >&2
    exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
cp "$BINARY" "$APP_DIR/Contents/MacOS/maat"
cp "$INFO_PLIST" "$APP_DIR/Contents/Info.plist"

if [[ -n "${MAAT_SIGN_IDENTITY:-}" ]]; then
    IDENTITY="$MAAT_SIGN_IDENTITY"
else
    # Ausgabe zuerst vollständig lesen: Eine Pipe in `grep -q` könnte `security` mit SIGPIPE
    # beenden und unter `pipefail` fälschlich zur Ad-hoc-Signatur führen.
    IDENTITIES="$(security find-identity -p codesigning 2>/dev/null || true)"
    if grep -Fq "\"$DEFAULT_IDENTITY\"" <<<"$IDENTITIES"; then
        IDENTITY="$DEFAULT_IDENTITY"
    else
        IDENTITY="-"
    fi
fi

codesign --force --sign "$IDENTITY" --timestamp=none "$APP_DIR"

plutil -lint "$APP_DIR/Contents/Info.plist" >/dev/null
codesign --verify --strict "$APP_DIR"

if [[ "$IDENTITY" == "-" ]]; then
    echo "signing: adhoc"
else
    echo "signing: identity $IDENTITY"
fi
echo "$APP_DIR"

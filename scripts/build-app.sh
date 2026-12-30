#!/bin/bash
# Assemble build/RecordCall.app à partir du paquet SwiftPM.
# Signature : RECORDCALL_SIGN_ID si défini, sinon la première identité
# « Apple Development » du trousseau, sinon ad hoc (macOS redemande alors
# les autorisations après chaque construction).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/RecordCall"
APP="build/RecordCall.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/RecordCall"
cp Resources/Info.plist "$APP/Contents/Info.plist"

SIGN_ID="${RECORDCALL_SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
codesign --force --sign "${SIGN_ID:--}" "$APP"
echo "Signature : ${SIGN_ID:-ad hoc}"
echo "Construit : $APP"

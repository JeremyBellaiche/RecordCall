#!/bin/bash
# Assemble build/RecordCall.app à partir du paquet SwiftPM.
# RECORDCALL_SIGN_ID : identité de signature stable (sinon signature ad hoc,
# et macOS peut redemander les autorisations après chaque construction).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/RecordCall"
APP="build/RecordCall.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/RecordCall"
cp Resources/Info.plist "$APP/Contents/Info.plist"

codesign --force --sign "${RECORDCALL_SIGN_ID:--}" "$APP"
echo "Construit : $APP"

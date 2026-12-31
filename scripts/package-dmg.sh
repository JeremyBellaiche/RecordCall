#!/bin/bash
# Emballe build/RecordCall.app dans build/RecordCall.dmg, avec un raccourci
# vers Applications pour l'installation par glisser-déposer.
# À lancer après scripts/build-app.sh. RECORDCALL_SIGN_ID, s'il est défini,
# signe aussi l'image disque.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/RecordCall.app"
DMG="build/RecordCall.dmg"
[ -d "$APP" ] || { echo "Introuvable : $APP (lancer scripts/build-app.sh d'abord)" >&2; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -quiet -volname RecordCall -srcfolder "$STAGE" -format UDZO "$DMG"
if [ -n "${RECORDCALL_SIGN_ID:-}" ]; then
  codesign --force --timestamp --sign "$RECORDCALL_SIGN_ID" "$DMG"
fi
echo "Image disque : $DMG"

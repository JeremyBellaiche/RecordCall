#!/bin/bash
# Packages build/RecordCall.app into build/RecordCall.dmg, with a shortcut
# to Applications for drag-and-drop installation. The window opens on a
# background picture with the two icons side by side: the picture comes from
# scripts/make-dmg-background.swift, the layout from scripts/make-dmg-layout.sh.
# Run after scripts/build-app.sh. RECORDCALL_SIGN_ID, if set,
# also signs the disk image.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/RecordCall.app"
DMG="build/RecordCall.dmg"
[ -d "$APP" ] || { echo "Introuvable : $APP (lancer scripts/build-app.sh d'abord)" >&2; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir "$STAGE/.background"
cp Resources/dmg-background.tiff "$STAGE/.background/background.tiff"
cp Resources/dmg-DS_Store "$STAGE/.DS_Store"

rm -f "$DMG"
hdiutil create -quiet -volname RecordCall -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
if [ -n "${RECORDCALL_SIGN_ID:-}" ]; then
  codesign --force --timestamp --sign "$RECORDCALL_SIGN_ID" "$DMG"
fi
echo "Image disque : $DMG"

#!/bin/bash
# Assemble build/RecordCall.app à partir du paquet SwiftPM.
# Signature : RECORDCALL_SIGN_ID si défini, sinon la première identité
# « Apple Development » du trousseau, sinon ad hoc (macOS redemande alors
# les autorisations après chaque construction).
# Une identité « Developer ID » active en plus le runtime renforcé, exigé par
# la notarisation. RECORDCALL_VERSION et RECORDCALL_BUILD remplacent la version
# et le numéro de build d'Info.plist (utilisés par la CI).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/RecordCall"
APP="build/RecordCall.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/RecordCall"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Icon: regenerate with scripts/make-icon.swift, then iconutil -c icns.
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Les traductions vont dans le bundle principal : macOS y lit la langue à afficher
# et les textes des demandes d'autorisation (InfoPlist.strings).
cp -R Sources/RecordCallCore/Resources/*.lproj "$APP/Contents/Resources/"
if [ -n "${RECORDCALL_VERSION:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $RECORDCALL_VERSION" "$APP/Contents/Info.plist"
fi
if [ -n "${RECORDCALL_BUILD:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $RECORDCALL_BUILD" "$APP/Contents/Info.plist"
fi

SIGN_ID="${RECORDCALL_SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
case "$SIGN_ID" in
  "Developer ID"*)
    codesign --force --options runtime --timestamp \
      --entitlements Resources/RecordCall.entitlements --sign "$SIGN_ID" "$APP" ;;
  *)
    codesign --force --sign "${SIGN_ID:--}" "$APP" ;;
esac
echo "Signature : ${SIGN_ID:-ad hoc}"
echo "Construit : $APP"

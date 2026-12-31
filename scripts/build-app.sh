#!/bin/bash
# Assemble build/RecordCall.app à partir du paquet SwiftPM.
# Signature : RECORDCALL_SIGN_ID si défini, sinon la première identité
# « Apple Development » du trousseau, sinon ad hoc (macOS redemande alors
# les autorisations après chaque construction).
# Une identité « Developer ID » active en plus le runtime renforcé, exigé par
# la notarisation. RECORDCALL_VERSION et RECORDCALL_BUILD remplacent la version
# et le numéro de build d'Info.plist (utilisés par la CI).
# RECORDCALL_FEED_URL, s'il est défini, devient l'adresse du flux de mises à jour
# (SUFeedURL) ; sans lui, l'app ne cherche aucune mise à jour.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/RecordCall"
APP="build/RecordCall.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/RecordCall"
# Sparkle (mises à jour) : ditto garde les liens symboliques du framework.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
ditto "$(dirname "$BIN")/Sparkle.framework" "$SPARKLE"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/RecordCall"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Icon: regenerate with scripts/make-icon.swift, then iconutil -c icns.
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Les traductions vont dans le bundle principal : macOS y lit la langue à afficher
# et les textes des demandes d'autorisation (InfoPlist.strings).
cp -R Sources/RecordCallCore/Resources/*.lproj "$APP/Contents/Resources/"
cp Sources/RecordCallCore/Resources/room.jpg "$APP/Contents/Resources/room.jpg"
if [ -n "${RECORDCALL_VERSION:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $RECORDCALL_VERSION" "$APP/Contents/Info.plist"
fi
if [ -n "${RECORDCALL_BUILD:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $RECORDCALL_BUILD" "$APP/Contents/Info.plist"
fi

if [ -n "${RECORDCALL_FEED_URL:-}" ]; then
  /usr/libexec/PlistBuddy -c "Add :SUFeedURL string $RECORDCALL_FEED_URL" "$APP/Contents/Info.plist"
fi

SIGN_ID="${RECORDCALL_SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
case "$SIGN_ID" in
  "Developer ID"*) HARDENED=(--options runtime --timestamp) ;;
  *) HARDENED=() ;;
esac
# Les composants de Sparkle se signent de l'intérieur vers l'extérieur, avant l'app.
sign() { codesign --force ${HARDENED[@]+"${HARDENED[@]}"} --sign "${SIGN_ID:--}" "$@"; }
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
case "$SIGN_ID" in
  "Developer ID"*) sign --entitlements Resources/RecordCall.entitlements "$APP" ;;
  *) sign "$APP" ;;
esac
echo "Signature : ${SIGN_ID:-ad hoc}"
echo "Construit : $APP"

#!/bin/bash
# Assembles build/RecordCall.app from the SwiftPM package.
# Signing: RECORDCALL_SIGN_ID if set, otherwise the first "Apple Development"
# identity in the keychain, otherwise ad hoc (macOS then asks for the
# permissions again after every build).
# A "Developer ID" identity also enables the hardened runtime, required by
# notarization. RECORDCALL_VERSION and RECORDCALL_BUILD override the version
# and build number in Info.plist (used by CI).
# RECORDCALL_FEED_URL, if set, becomes the address of the update feed
# (SUFeedURL); without it, the app does not look for any update.
# RECORDCALL_DIAGNOSTICS=1 keeps the diagnostic commands (--record-test, --render-ui...)
# in the app: for local use only, never for a build that gets distributed.
set -euo pipefail
cd "$(dirname "$0")/.."

FLAGS=()
if [ "${RECORDCALL_DIAGNOSTICS:-}" = "1" ]; then
  FLAGS=(-Xswiftc -DRECORDCALL_DIAGNOSTICS)
fi
swift build -c release ${FLAGS[@]+"${FLAGS[@]}"}
BIN="$(swift build -c release ${FLAGS[@]+"${FLAGS[@]}"} --show-bin-path)/RecordCall"
APP="build/RecordCall.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/RecordCall"
# The MCP server assistants launch to read the meetings.
cp "$(dirname "$BIN")/recordcall-mcp" "$APP/Contents/MacOS/recordcall-mcp"
# Sparkle (updates): ditto keeps the framework's symbolic links.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
ditto "$(dirname "$BIN")/Sparkle.framework" "$SPARKLE"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/RecordCall"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Icon: regenerate with scripts/make-icon.swift, then iconutil -c icns.
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The translations go in the main bundle: macOS reads from it the language to display
# and the texts of the permission prompts (InfoPlist.strings).
cp -R Sources/RecordCallCore/Resources/*.lproj "$APP/Contents/Resources/"
cp Sources/RecordCallCore/Resources/room.jpg "$APP/Contents/Resources/room.jpg"
cp Sources/RecordCallCore/Resources/room-light.jpg "$APP/Contents/Resources/room-light.jpg"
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
# Sparkle's components are signed from the inside out, before the app.
sign() { codesign --force ${HARDENED[@]+"${HARDENED[@]}"} --sign "${SIGN_ID:--}" "$@"; }
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
# No entitlements: it only reads files.
sign "$APP/Contents/MacOS/recordcall-mcp"
case "$SIGN_ID" in
  "Developer ID"*) sign --entitlements Resources/RecordCall.entitlements "$APP" ;;
  *) sign "$APP" ;;
esac
echo "Signature : ${SIGN_ID:-ad hoc}"
echo "Construit : $APP"

#!/bin/bash
# Records how the disk image window looks (size, background, icon positions) in
# Resources/dmg-DS_Store, which scripts/package-dmg.sh copies into every disk image.
# Run it by hand after changing the layout below or the names of the items, then commit
# the result. It drives Finder, which opens a window for a few seconds: macOS may ask to
# let the terminal control Finder. CI never runs it.
# The positions must match the ones in scripts/make-dmg-background.swift.
set -euo pipefail
cd "$(dirname "$0")/.."

VOLUME="RecordCall"
OUT="Resources/dmg-DS_Store"
[ -f Resources/dmg-background.tiff ] || { echo "Missing Resources/dmg-background.tiff (run scripts/make-dmg-background.swift)" >&2; exit 1; }
# The background is found again by volume name and path: the volume must mount under its own name.
[ ! -e "/Volumes/$VOLUME" ] || { echo "Eject /Volumes/$VOLUME first" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'hdiutil detach -quiet "/Volumes/$VOLUME" 2>/dev/null || true; rm -rf "$WORK"' EXIT
mkdir -p "$WORK/stage/.background" "$WORK/stage/RecordCall.app"
cp Resources/dmg-background.tiff "$WORK/stage/.background/background.tiff"
ln -s /Applications "$WORK/stage/Applications"
hdiutil create -quiet -volname "$VOLUME" -srcfolder "$WORK/stage" -fs HFS+ -format UDRW "$WORK/layout.dmg"
hdiutil attach -quiet -noautoopen "$WORK/layout.dmg"

osascript - "$VOLUME" <<'APPLESCRIPT'
on run argv
  tell application "Finder"
    tell disk (item 1 of argv)
      open
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      -- 660 x 400 points under a classic title bar.
      set bounds of container window to {200, 120, 860, 548}
      set options to icon view options of container window
      set arrangement of options to not arranged
      set icon size of options to 128
      set text size of options to 13
      set background picture of options to file ".background:background.tiff"
      set position of item "RecordCall.app" of container window to {170, 170}
      set position of item "Applications" of container window to {490, 170}
      close
      open
      update without registering applications
      delay 2
      close
    end tell
  end tell
end run
APPLESCRIPT

sync
# Finder writes the file a moment after the window closes.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  [ -s "/Volumes/$VOLUME/.DS_Store" ] && break
  sleep 1
done
cp "/Volumes/$VOLUME/.DS_Store" "$OUT"

# Finder also records whether this Mac shows the tab bar in its windows, which would then
# open on everyone's. The window settings are a binary property list inside the file: its
# ShowTabView value is switched off in place, so that nothing else moves.
python3 - "$OUT" <<'PYTHON'
import sys

path = sys.argv[1]
data = bytearray(open(path, "rb").read())
start = data.find(b"bplist00", data.find(b"bwspblob"))
if start < 0:
    sys.exit("No window settings in " + path)
plist = memoryview(data)[start:start + int.from_bytes(data[start - 4:start], "big")]
offset_size, ref_size = plist[-26], plist[-25]
end = len(plist)
top, table = (int.from_bytes(plist[end - 16 + 8 * i:end - 8 + 8 * i], "big") for i in range(2))

def offset(ref):
    return int.from_bytes(plist[table + ref * offset_size:table + (ref + 1) * offset_size], "big")

def refs(at, n):
    return [int.from_bytes(plist[at + i * ref_size:at + (i + 1) * ref_size], "big") for i in range(n)]

at = offset(top)
size = plist[at] & 0x0F
if plist[at] >> 4 != 0xD or size == 0x0F:
    sys.exit("Unexpected window settings in " + path)
keys, values = refs(at + 1, size), refs(at + 1 + size * ref_size, size)
for key, value in zip(keys, values):
    k = offset(key)
    if bytes(plist[k + 1:k + 1 + (plist[k] & 0x0F)]) == b"ShowTabView" and plist[offset(value)] == 0x09:
        if values.count(value) > 1:
            sys.exit("ShowTabView shares its value with another setting")
        plist[offset(value)] = 0x08
        open(path, "wb").write(data)
PYTHON
echo "Layout: $OUT"

#!/bin/bash
# Pack a built Waystation.app into a drag-to-Applications disk image.
#   ./scripts/make-dmg.sh path/to/Waystation.app dist/Waystation-v1.2.0.dmg
# Finder lays out the window, so it opens briefly and macOS may ask to let the terminal control Finder.
set -euo pipefail

APP="${1:?Usage: $0 Waystation.app out.dmg}"
OUT="${2:?Usage: $0 Waystation.app out.dmg}"
ASSETS="$(cd "$(dirname "$0")" && pwd)/dmg"
NOTE="If macOS blocks it.txt"
VOLUME="Waystation"

# Finder finds the disk by name, so a second one called Waystation would get the layout instead.
[[ ! -e "/Volumes/$VOLUME" ]] || { echo "❌ Eject the mounted $VOLUME disk first." >&2; exit 1; }

WORK="$(mktemp -d)"
cleanup() {
  [[ ! -e "$WORK/mounted" ]] || hdiutil detach "/Volumes/$VOLUME" -force -quiet || true
  rm -rf "$WORK"
}
trap cleanup EXIT

mkdir -p "$WORK/root/.background"
ditto "$APP" "$WORK/root/Waystation.app"
ln -s /Applications "$WORK/root/Applications"
cp "$ASSETS/background.tiff" "$WORK/root/.background/"
cp "$ASSETS/$NOTE" "$WORK/root/"

hdiutil create -quiet -volname "$VOLUME" -srcfolder "$WORK/root" -fs HFS+ -format UDRW "$WORK/rw.dmg"
hdiutil attach -quiet -readwrite -noverify -noautoopen "$WORK/rw.dmg"
touch "$WORK/mounted"

osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOLUME"
    open
    set win to container window
    set current view of win to icon view
    set toolbar visible of win to false
    set statusbar visible of win to false
    set bounds of win to {200, 120, 860, 588}
    set opts to icon view options of win
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Waystation.app" to {180, 180}
    set position of item "Applications" to {480, 180}
    set position of item "$NOTE" to {330, 325}
    update without registering applications
    delay 2
    close
  end tell
end tell
APPLESCRIPT

sync
[[ -s "/Volumes/$VOLUME/.DS_Store" ]] || { echo "❌ Finder did not save the window layout." >&2; exit 1; }
hdiutil detach -quiet "/Volumes/$VOLUME" || { sleep 3; hdiutil detach -quiet "/Volumes/$VOLUME"; }
rm "$WORK/mounted"
mkdir -p "$(dirname "$OUT")"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -ov -o "$OUT"
hdiutil verify -quiet "$OUT"
ls -lh "$OUT"

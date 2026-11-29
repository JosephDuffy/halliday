#!/bin/sh
# Rebuilds app/Resources/AppIcon.icns from the SVG drawings in app/Resources/icon/.
# Needs rsvg-convert (brew install librsvg); the .icns is committed, so a normal build does not.
set -eu
cd "$(dirname "$0")/.."
command -v rsvg-convert >/dev/null || { echo "rsvg-convert not found: brew install librsvg" >&2; exit 1; }
SRC=app/Resources/icon
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
SET=$TMP/AppIcon.iconset
mkdir -p "$SET"
# name:pixels. The 16 and 32 px images come from the simplified drawing.
for entry in 16x16:16 16x16@2x:32 32x32:32 32x32@2x:64 128x128:128 128x128@2x:256 \
             256x256:256 256x256@2x:512 512x512:512 512x512@2x:1024; do
    name=${entry%%:*}; px=${entry##*:}
    if [ "$px" -le 32 ]; then svg=$SRC/AppIcon-small.svg; else svg=$SRC/AppIcon.svg; fi
    rsvg-convert -w "$px" -h "$px" "$svg" -o "$SET/icon_$name.png"
done
iconutil -c icns "$SET" -o app/Resources/AppIcon.icns
echo "wrote app/Resources/AppIcon.icns"

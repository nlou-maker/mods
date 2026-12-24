#!/bin/bash
# Turn icon.svg into a macOS icon file (.icns) with transparent corners.
# Usage: bash icon/make-icon.sh OUTPUT.icns
# Quick Look renders SVGs onto an opaque background, so the icon is drawn
# twice (on white and on black) and matte.py works out the transparency.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$1"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir "$T/w" "$T/b" "$T/YT-MP3.iconset"
cp "$HERE/icon.svg" "$T/w/icon.svg"
sed 's#</defs>#</defs><rect width="1024" height="1024" fill="\#000"/>#' "$HERE/icon.svg" > "$T/b/icon.svg"
qlmanage -t -s 1024 -o "$T/w" "$T/w/icon.svg" >/dev/null 2>&1
qlmanage -t -s 1024 -o "$T/b" "$T/b/icon.svg" >/dev/null 2>&1
/usr/bin/python3 -I "$HERE/matte.py" "$T/w/icon.svg.png" "$T/b/icon.svg.png" "$T/icon_1024.png" >/dev/null
for s in 16 32 128 256 512; do
  sips -z $s $s "$T/icon_1024.png" --out "$T/YT-MP3.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d "$T/icon_1024.png" --out "$T/YT-MP3.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$T/YT-MP3.iconset" -o "$OUT"

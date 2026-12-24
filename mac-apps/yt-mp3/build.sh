#!/bin/bash
# Build "YT-MP3.app" from the files in this folder and install it.
# Usage: bash build.sh [destination folder]   (default: /Applications)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
DEST="${1:-/Applications}"
NAME="YT-MP3"
WORK="$(mktemp -d)"
APP="$WORK/$NAME.app"
trap 'rm -rf "$WORK"' EXIT

# 1. Compile the AppleScript into an app.
osacompile -o "$APP" "$HERE/YT-MP3.applescript"

# 2. Add the album-lookup helper and the icon.
cp "$HERE/mbtag.py" "$APP/Contents/Resources/mbtag.py"
bash "$HERE/icon/make-icon.sh" "$APP/Contents/Resources/applet.icns"
# Without this, macOS shows the default script icon from Assets.car instead.
/usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$APP/Contents/Info.plist" 2>/dev/null || true

# 3. Sign it (ad hoc) so macOS will run it after the changes.
codesign --force --deep -s - "$APP"

# 4. Install, replacing any older copy.
rm -rf "$DEST/$NAME.app"
ditto "$APP" "$DEST/$NAME.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST/$NAME.app" || true

echo "Installed $DEST/$NAME.app"

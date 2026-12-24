#!/bin/bash
# Builds Edges from the source beside this file and puts it in Applications.
set -euo pipefail
trap 'echo; echo "Something went wrong. Copy everything in this window and send it to Claude."' ERR
cd "$(dirname "$0")"
work=$(mktemp -d)
echo "Checking the touch logic..."
clang test.c -o "$work/test" && "$work/test"
echo "Building..."
app="$work/Edges.app"
mkdir -p "$app/Contents/MacOS"
clang -fobjc-arc -O2 -mmacosx-version-min=13.0 main.m -o "$app/Contents/MacOS/Edges" \
  -framework Cocoa -framework AudioToolbox -framework CoreAudio -framework ServiceManagement
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.naudia.edges</string>
<key>CFBundleName</key><string>Edges</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>Edges</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
mkdir -p "$app/Contents/Resources"
cp AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
killall Edges 2>/dev/null || true
# A rebuilt app counts as new to macOS, so clear the old permission or it silently fails
tccutil reset Accessibility local.naudia.edges >/dev/null 2>&1 || true
rm -rf /Applications/Edges.app
ditto "$app" /Applications/Edges.app
open /Applications/Edges.app
echo
echo "Done. Switch Edges on in System Settings > Privacy & Security > Accessibility."

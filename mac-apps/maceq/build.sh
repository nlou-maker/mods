#!/bin/bash
# Builds MacEQ.app (locally signed) and installs it in /Applications.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d); app="$work/MacEQ.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O -parse-as-library -target arm64-apple-macos13.0 Sources/App.swift Sources/Audio.swift -o "$app/Contents/MacOS/MacEQ"
cp Info.plist "$app/Contents/"
cp AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
rm -rf /Applications/MacEQ.app
ditto "$app" /Applications/MacEQ.app
echo "Installed /Applications/MacEQ.app"

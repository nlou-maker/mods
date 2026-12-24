#!/bin/bash
# Double-click: Switchboard runs in the background now and every time you log in. No Terminal window needed.
cd "$(dirname "$0")" || exit 1
DIR="$PWD"
LABEL="com.switchboard.server"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

case "$DIR" in *"&"*|*"<"*) echo "Move the switchboard folder to a path without & or < and try again."; exit 1 ;; esac

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null  # replace an older copy, if any
if lsof -nP -iTCP:8484 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "Switchboard is already open in another Terminal window. Close that window, then double-click this again."
  exit 1
fi

mkdir -p "$HOME/Library/LaunchAgents" "$DIR/data"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/usr/bin/python3</string><string>$DIR/server.py</string></array>
  <key>WorkingDirectory</key><string>$DIR</string>
  <key>RunAtLoad</key><true/>
  <!-- Restart it if it stops, but only while server.py still exists (so a deleted folder doesn't loop forever). -->
  <key>KeepAlive</key>
  <dict><key>PathState</key><dict><key>$DIR/server.py</key><true/></dict></dict>
  <key>StandardOutPath</key><string>$DIR/data/switchboard.log</string>
  <key>StandardErrorPath</key><string>$DIR/data/switchboard.log</string>
</dict>
</plist>
EOF

if ! launchctl bootstrap "gui/$(id -u)" "$PLIST"; then
  echo "Couldn't start Switchboard in the background."
  exit 1
fi
sleep 2
echo
echo "  Switchboard now runs in the background and starts when you log in."
echo "  You can close this window."
echo "  Need the pairing code? On the Mac, open http://localhost:8484 and click Connect tablet."
echo "  To turn this off, double-click 'Stop background.command'."
echo
open "http://localhost:8484"

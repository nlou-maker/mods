#!/bin/bash
# Double-click: stops background Switchboard and stops it starting at login.
LABEL="com.switchboard.server"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
echo
echo "  Switchboard is stopped and won't start at login anymore. You can close this window."
echo

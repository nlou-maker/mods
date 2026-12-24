#!/bin/bash
# Double-click to start Switchboard. Keep the window open while you use the tablet.
cd "$(dirname "$0")" || exit 1
exec /usr/bin/python3 server.py

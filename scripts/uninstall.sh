#!/usr/bin/env bash
set -euo pipefail

UID_NUM="$(id -u)"
LAUNCH_DIR="${HOME}/Library/LaunchAgents"

launchctl bootout "gui/${UID_NUM}/com.deskhub.menubar" 2>/dev/null || true
launchctl bootout "gui/${UID_NUM}/com.deskhub.monitor" 2>/dev/null || true

rm -f "${LAUNCH_DIR}/com.deskhub.menubar.plist" \
      "${LAUNCH_DIR}/com.deskhub.monitor.plist"

echo "Desk Hub LaunchAgents stopped and removed."
echo "You can now safely delete this repository folder if desired."

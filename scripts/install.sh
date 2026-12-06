#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LAUNCH_DIR="${HOME}/Library/LaunchAgents"
MONITOR_PLIST="${LAUNCH_DIR}/com.deskhub.monitor.plist"
MENUBAR_PLIST="${LAUNCH_DIR}/com.deskhub.menubar.plist"
PORT="${PORT:-3456}"

echo "==> Checking dependencies..."
if [[ "$(uname -m)" != "arm64" ]]; then
  echo "Warning: macmon requires Apple Silicon (arm64)." >&2
fi

if ! command -v node >/dev/null 2>&1; then
  echo "Error: Node.js (>= 18) is required. Install via Homebrew: brew install node" >&2
  exit 1
fi
NODE_BIN="$(python3 -c 'import os,shutil; print(os.path.realpath(shutil.which("node")))')"

if ! command -v macmon >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    echo "==> Installing macmon via Homebrew..."
    brew install macmon
  else
    echo "Error: macmon is required. Install via Homebrew: brew install macmon" >&2
    exit 1
  fi
fi
MACMON_BIN="$(command -v macmon)"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Error: Xcode Command Line Tools (swiftc) is required. Run: xcode-select --install" >&2
  exit 1
fi

echo "==> Compiling native macOS helpers..."
rm -f "${PROJECT_DIR}/scripts/gui-apps"
swiftc -swift-version 5 -O -framework Cocoa \
  "${PROJECT_DIR}/scripts/gui-apps.swift" \
  -o "${PROJECT_DIR}/scripts/gui-apps"
codesign --force --sign - "${PROJECT_DIR}/scripts/gui-apps" >/dev/null 2>&1 || true

chmod +x "${PROJECT_DIR}/menubar/build.sh" "${PROJECT_DIR}/scripts/frame-ctl.sh"
"${PROJECT_DIR}/menubar/build.sh"

echo "==> Installing LaunchAgents..."
mkdir -p "${LAUNCH_DIR}"

cat > "${MONITOR_PLIST}" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.deskhub.monitor</string>
  <key>ProgramArguments</key>
  <array>
    <string>${NODE_BIN}</string>
    <string>${PROJECT_DIR}/server.js</string>
  </array>
  <key>WorkingDirectory</key>
  <string>${PROJECT_DIR}</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PORT</key>
    <string>${PORT}</string>
    <key>MACMON_BIN</key>
    <string>${MACMON_BIN}</string>
    <key>PATH</key>
    <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>${PROJECT_DIR}/desk-hub.log</string>
  <key>StandardErrorPath</key>
  <string>${PROJECT_DIR}/desk-hub.err.log</string>
</dict>
</plist>
EOF

cat > "${MENUBAR_PLIST}" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.deskhub.menubar</string>
  <key>ProgramArguments</key>
  <array>
    <string>${PROJECT_DIR}/menubar/DeskHubMenu.app/Contents/MacOS/DeskHubMenu</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>DESK_HUB_DIR</key>
    <string>${PROJECT_DIR}</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
</dict>
</plist>
EOF

UID_NUM="$(id -u)"
launchctl bootout "gui/${UID_NUM}/com.deskhub.monitor" 2>/dev/null || true
launchctl bootout "gui/${UID_NUM}/com.deskhub.menubar" 2>/dev/null || true
launchctl bootstrap "gui/${UID_NUM}" "${MONITOR_PLIST}"
launchctl bootstrap "gui/${UID_NUM}" "${MENUBAR_PLIST}"

LAN_IP="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || echo '127.0.0.1')"
echo ""
echo "Desk Hub is installed and running!"
echo "  Local preview:  http://127.0.0.1:${PORT}"
echo "  Photo frame URL: http://${LAN_IP}:${PORT}"
echo "  Menu bar app:   DeskHubMenu (check your macOS menu bar)"

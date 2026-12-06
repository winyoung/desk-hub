#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${DIR}/DeskHubMenu.app"
BIN_DIR="${APP_DIR}/Contents/MacOS"

mkdir -p "${BIN_DIR}"

cat > "${APP_DIR}/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>DeskHubMenu</string>
  <key>CFBundleIdentifier</key>
  <string>com.deskhub.menubar</string>
  <key>CFBundleName</key>
  <string>DeskHub</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
  </dict>
</dict>
</plist>
EOF

rm -f "${BIN_DIR}/DeskHubMenu"

swiftc -swift-version 5 -O -framework Cocoa -framework SwiftUI \
  "${DIR}/DeskHubMenu.swift" \
  -o "${BIN_DIR}/DeskHubMenu"

codesign --force --deep --sign - "${APP_DIR}" >/dev/null 2>&1 || true

echo "Built ${APP_DIR}"

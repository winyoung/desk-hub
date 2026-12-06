#!/usr/bin/env bash
set -euo pipefail

FRAME_PORT="${FRAME_PORT:-5555}"
SERVER_PORT="${PORT:-3456}"

detect_frame_ip() {
  if [[ -n "${FRAME_IP:-}" ]]; then
    echo "${FRAME_IP}"
    return
  fi
  # Auto-discover the latest connected photo frame IP from local desk-hub server
  local ip
  ip=$(curl -fsS --max-time 1 "http://127.0.0.1:${SERVER_PORT}/api/status" 2>/dev/null \
    | python3 -c "import sys,json; d=json.load(sys.stdin); ip=d.get('lastClientIp') or ''; print(ip if ip not in ('','127.0.0.1','::1') else '')" 2>/dev/null || true)
  echo "${ip}"
}

RESOLVED_IP="$(detect_frame_ip)"
TARGET="${RESOLVED_IP:+${RESOLVED_IP}:${FRAME_PORT}}"

adb_cmd() {
  if [[ -n "${TARGET}" ]] && adb devices | grep -q "${TARGET}[[:space:]]*device"; then
    adb -s "${TARGET}" "$@"
  else
    adb "$@"
  fi
}

case "${1:-help}" in
  connect)
    if [[ -z "${TARGET}" ]]; then
      echo "No photo frame IP detected. Pass FRAME_IP=<frame-ip> ./scripts/frame-ctl.sh connect" >&2
      exit 1
    fi
    adb connect "${TARGET}"
    adb devices -l
    ;;
  launch)
    adb_cmd shell "monkey -p xyz.wallpanel.app -c android.intent.category.LAUNCHER 1"
    ;;
  reload)
    adb_cmd shell "am force-stop xyz.wallpanel.app"
    adb_cmd shell "monkey -p xyz.wallpanel.app -c android.intent.category.LAUNCHER 1"
    ;;
  settings)
    adb_cmd shell "am start -n xyz.wallpanel.app/.ui.activities.SettingsActivity"
    ;;
  android-settings)
    adb_cmd shell "am start -a android.settings.SETTINGS"
    ;;
  uhale)
    adb_cmd shell "su -c 'pm enable com.zeasn.frame'"
    adb_cmd shell "am force-stop xyz.wallpanel.app"
    adb_cmd shell "monkey -p com.zeasn.frame -c android.intent.category.LAUNCHER 1"
    ;;
  kiosk)
    adb_cmd shell "su -c 'pm disable com.zeasn.frame'"
    adb_cmd shell "input keyevent 3"
    ;;
  brightness)
    VAL="${2:-160}"
    adb_cmd shell "settings put system screen_brightness_mode 0"
    adb_cmd shell "settings put system screen_brightness ${VAL}"
    echo "Brightness set to ${VAL} (0-255)"
    ;;
  screen-off)
    adb_cmd shell "input keyevent 223"
    ;;
  screen-on)
    adb_cmd shell "input keyevent 224"
    ;;
  screenshot)
    OUT="${2:-./frame-screenshot.png}"
    adb_cmd exec-out screencap -p > "${OUT}"
    echo "Saved screenshot to ${OUT}"
    ;;
  *)
    cat <<EOF
Usage: [FRAME_IP=<ip>] ./scripts/frame-ctl.sh <command>

If FRAME_IP is omitted, the script auto-discovers the active photo frame IP
from http://127.0.0.1:${SERVER_PORT}/api/status (or falls back to USB ADB).

Commands:
  connect              Connect to photo frame over Wi-Fi ADB
  launch               Launch Desk Hub dashboard (WallPanel)
  reload               Force-restart WallPanel to reload dashboard
  settings             Open WallPanel settings UI on the frame
  android-settings     Open stock Android Settings on the frame
  uhale                Re-enable and switch back to original Uhale photo frame app
  kiosk                Disable Uhale launcher and lock frame into pure Desk Hub mode
  brightness <0-255>   Set frame screen brightness (e.g. 60 for night, 200 for day)
  screen-off           Turn frame screen off
  screen-on            Wake frame screen up
  screenshot [file]    Capture current frame screen to PNG
EOF
    ;;
esac

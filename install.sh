#!/bin/zsh
set -euo pipefail

REFRESH_INTERVAL="${1:-300}"
if ! [[ "$REFRESH_INTERVAL" =~ '^[0-9]+$' ]] || [[ "$REFRESH_INTERVAL" -lt 30 ]]; then
  echo "Usage: $0 [refresh_interval_seconds]"
  echo "refresh_interval_seconds must be an integer >= 30. Default: 300."
  exit 2
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd -P)"
APP_SUPPORT_DIR="$HOME/Library/Application Support/oh-my-agent-plane"
LEGACY_SUPPORT_DIR="$HOME/Library/Application Support/openai-egress-monitor"
LOG_DIR="$HOME/Library/Logs/oh-my-agent-plane"
APPLICATIONS_DIR="$HOME/Applications"
APP_BUNDLE="$APPLICATIONS_DIR/OhMyAgentPlane.app"
LEGACY_APP_BUNDLE="$APPLICATIONS_DIR/EgressMonitor.app"
OLD_APP_BUNDLE="$APPLICATIONS_DIR/OpenAI Egress Status.app"

LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
NEW_PLIST="$LAUNCH_AGENTS_DIR/com.local.oh-my-agent-plane.plist"
LEGACY_PLIST_1="$LAUNCH_AGENTS_DIR/com.local.egress-monitor.plist"
LEGACY_PLIST_2="$LAUNCH_AGENTS_DIR/com.local.openai-egress-status.plist"
LEGACY_PLIST_3="$LAUNCH_AGENTS_DIR/com.local.openai-egress-monitor.plist"

mkdir -p "$APP_SUPPORT_DIR" "$LOG_DIR" "$APPLICATIONS_DIR" "$LAUNCH_AGENTS_DIR"

swift build -c release --product OhMyAgentPlane --package-path "$SCRIPT_DIR"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$SCRIPT_DIR/.build/release/OhMyAgentPlane" "$APP_BUNDLE/Contents/MacOS/OhMyAgentPlane"
chmod 755 "$APP_BUNDLE/Contents/MacOS/OhMyAgentPlane"
cp "$SCRIPT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
if [[ -f "$SCRIPT_DIR/config/compute-capacity.json" ]]; then
  cp "$SCRIPT_DIR/config/compute-capacity.json" "$APP_BUNDLE/Contents/Resources/compute-capacity.json"
  if [[ ! -f "$APP_SUPPORT_DIR/compute-capacity.json" ]]; then
    cp "$SCRIPT_DIR/config/compute-capacity.json" "$APP_SUPPORT_DIR/compute-capacity.json"
  fi
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>OhMyAgentPlane</string>
  <key>CFBundleIdentifier</key>
  <string>com.local.oh-my-agent-plane</string>
  <key>CFBundleName</key>
  <string>OhMyAgentPlane</string>
  <key>CFBundleDisplayName</key>
  <string>oh-my-agent-plane</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>2.2.0</string>
  <key>CFBundleVersion</key>
  <string>3</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
</dict>
</plist>
PLIST

CONF_FILE="$APP_SUPPORT_DIR/oh-my-agent-plane.conf"
if [[ ! -f "$CONF_FILE" ]]; then
  cp "$SCRIPT_DIR/config/oh-my-agent-plane.conf" "$CONF_FILE"
  if [[ -f "$LEGACY_SUPPORT_DIR/openai-egress-monitor.conf" ]]; then
    for k in EXPECTED_LOCS PUBLIC_IP_PROBES NOTIFY_ON_CHANGE NOTIFY_ON_UNEXPECTED NOTIFICATION_OPEN_URL; do
      legacy_val="$(grep -E "^${k}=" "$LEGACY_SUPPORT_DIR/openai-egress-monitor.conf" | tail -n 1 | cut -d'=' -f2- || true)"
      if [[ -n "$legacy_val" ]]; then
        sed -i '' "s#^${k}=.*#${k}=${legacy_val}#" "$CONF_FILE"
      fi
    done
  fi
fi

ensure_config_key() {
  local key="$1"
  local value="$2"
  if ! grep -q "^${key}=" "$CONF_FILE"; then
    printf '\n%s="%s"\n' "$key" "$value" >> "$CONF_FILE"
  fi
}

if [[ $# -ge 1 ]]; then
  sed -i '' "s#^REFRESH_INTERVAL_SECONDS=.*#REFRESH_INTERVAL_SECONDS=\"${REFRESH_INTERVAL}\"#" "$CONF_FILE"
else
  ensure_config_key "REFRESH_INTERVAL_SECONDS" "300"
fi
ensure_config_key "MASK_LOGGED_IPS" "1"
ensure_config_key "PUBLIC_IP_PROBES" "ipinfo-json|https://ipinfo.io/json;ipapi-json|https://ipapi.co/json/;ipwhois-json|https://ipwho.is/"
ensure_config_key "CHATGPT_TRACE_URL" "https://chatgpt.com/cdn-cgi/trace"
ensure_config_key "CHATGPT_API_URL" "https://api.openai.com"
ensure_config_key "GEMINI_EDGE_TRACE_URL" "https://www.youtube.com/sw.js_data"
ensure_config_key "GEMINI_WEB_URL" "https://gemini.google.com/"
ensure_config_key "EXPECTED_LOCS" "JP SG"
ensure_config_key "KIMI_BIN" "\$HOME/.kimi-code/bin/kimi"
ensure_config_key "CODEX_BIN" "\$HOME/.local/bin/codex"
ensure_config_key "AGY_BIN" "\$HOME/.local/bin/agy"
ensure_config_key "KIMI_QUOTA_WINDOWS" "5h,monthly"
ensure_config_key "CHATGPT_QUOTA_WINDOWS" "auto"
ensure_config_key "GEMINI_QUOTA_WINDOWS" "auto"
ensure_config_key "KIMI_BILLING_ANCHOR_DAY" "0"
ensure_config_key "CHATGPT_BILLING_ANCHOR_DAY" "0"
ensure_config_key "GEMINI_BILLING_ANCHOR_DAY" "0"
ensure_config_key "COMPUTE_CAPACITY_FILE" "\$HOME/Library/Application Support/oh-my-agent-plane/compute-capacity.json"
ensure_config_key "WORKDAYS" "1 2 3 4 5"
ensure_config_key "WORK_HOURS" "09:30-12:30,14:00-19:00,20:30-23:00"
ensure_config_key "OFF_HOURS_WEIGHT" "0.15"
ensure_config_key "NON_WORKDAY_WEIGHT" "0.25"

APP_EXECUTABLE="$APP_BUNDLE/Contents/MacOS/OhMyAgentPlane"
cat > "$NEW_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.local.oh-my-agent-plane</string>
  <key>ProgramArguments</key>
  <array>
    <string>$APP_EXECUTABLE</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>HOME</key>
    <string>$HOME</string>
    <key>PATH</key>
    <string>$HOME/.local/bin:$HOME/.kimi-code/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$LOG_DIR/daemon.out</string>
  <key>StandardErrorPath</key>
  <string>$LOG_DIR/daemon.err</string>
</dict>
</plist>
PLIST

plutil -lint "$APP_BUNDLE/Contents/Info.plist" >/dev/null
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null
plutil -lint "$NEW_PLIST" >/dev/null

for old_label in "com.local.egress-monitor" "com.local.openai-egress-status" "com.local.openai-egress-monitor"; do
  launchctl bootout "gui/$(id -u)/${old_label}" >/dev/null 2>&1 || true
done
for old_plist in "$LEGACY_PLIST_1" "$LEGACY_PLIST_2" "$LEGACY_PLIST_3"; do
  launchctl bootout "gui/$(id -u)" "$old_plist" >/dev/null 2>&1 || true
  rm -f "$old_plist"
done
pkill -x EgressMonitor >/dev/null 2>&1 || true
rm -rf "$LEGACY_APP_BUNDLE" "$OLD_APP_BUNDLE"

launchctl bootout "gui/$(id -u)" "$NEW_PLIST" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$NEW_PLIST"
launchctl enable "gui/$(id -u)/com.local.oh-my-agent-plane"
launchctl kickstart -k "gui/$(id -u)/com.local.oh-my-agent-plane"

echo "Installed oh-my-agent-plane"
echo "App: $APP_BUNDLE"
echo "LaunchAgent: $NEW_PLIST"
echo "Refresh interval: ${REFRESH_INTERVAL}s"
echo "Config: $CONF_FILE"
echo "Latest: $LOG_DIR/latest.txt"
echo "History: $LOG_DIR/agent-plane.jsonl"

#!/bin/zsh
set -euo pipefail

NEW_PLIST="$HOME/Library/LaunchAgents/com.local.oh-my-agent-plane.plist"
LEGACY_PLIST_1="$HOME/Library/LaunchAgents/com.local.egress-monitor.plist"
LEGACY_PLIST_2="$HOME/Library/LaunchAgents/com.local.openai-egress-status.plist"
LEGACY_PLIST_3="$HOME/Library/LaunchAgents/com.local.openai-egress-monitor.plist"

APP_BUNDLE="$HOME/Applications/OhMyAgentPlane.app"
LEGACY_APP_BUNDLE="$HOME/Applications/EgressMonitor.app"
OLD_APP_BUNDLE="$HOME/Applications/OpenAI Egress Status.app"

for lbl in "com.local.oh-my-agent-plane" "com.local.egress-monitor" "com.local.openai-egress-status" "com.local.openai-egress-monitor"; do
  launchctl bootout "gui/$(id -u)/${lbl}" >/dev/null 2>&1 || true
done
for p in "$NEW_PLIST" "$LEGACY_PLIST_1" "$LEGACY_PLIST_2" "$LEGACY_PLIST_3"; do
  launchctl bootout "gui/$(id -u)" "$p" >/dev/null 2>&1 || true
  rm -f "$p"
done
pkill -x OhMyAgentPlane >/dev/null 2>&1 || true
pkill -x EgressMonitor >/dev/null 2>&1 || true

rm -rf "$APP_BUNDLE" "$LEGACY_APP_BUNDLE" "$OLD_APP_BUNDLE"

echo "Uninstalled oh-my-agent-plane"
echo "Kept config and logs under:"
echo "  $HOME/Library/Application Support/oh-my-agent-plane"
echo "  $HOME/Library/Logs/oh-my-agent-plane"

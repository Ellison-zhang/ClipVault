#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_APP="$ROOT_DIR/dist/ClipVault.app"
DEST_APP="/Applications/ClipVault.app"
PLIST_PATH="$HOME/Library/LaunchAgents/com.ellison.clipvault.plist"
UID_NUM="$(id -u)"

if [[ "${1:-}" == "--build" || ! -d "$DIST_APP" ]]; then
  "$ROOT_DIR/scripts/build_app.sh"
fi

echo "==> Stopping any running ClipVault instance..."
launchctl bootout "gui/$UID_NUM" "$PLIST_PATH" 2>/dev/null || true
pkill -x ClipVault 2>/dev/null || true
sleep 0.4

echo "==> Installing to $DEST_APP..."
rm -rf "$DEST_APP"
ditto "$DIST_APP" "$DEST_APP"
codesign --verify --deep --strict "$DEST_APP"

echo "==> Installing LaunchAgent at $PLIST_PATH..."
mkdir -p "$(dirname "$PLIST_PATH")"
cat > "$PLIST_PATH" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.ellison.clipvault</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Applications/ClipVault.app/Contents/MacOS/ClipVault</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
PLIST

plutil -lint "$PLIST_PATH"

echo "==> Launching ClipVault via LaunchAgent..."
launchctl bootstrap "gui/$UID_NUM" "$PLIST_PATH"
launchctl kickstart -k "gui/$UID_NUM/com.ellison.clipvault" 2>/dev/null || open "$DEST_APP"

sleep 1.2
if pgrep -x ClipVault >/dev/null; then
  echo "==> ClipVault is running (PID: $(pgrep -x ClipVault | tr '\n' ' '))"
else
  echo "Warning: ClipVault process not detected after bootstrap; launching via open..."
  open "$DEST_APP"
fi

#!/bin/bash
# Builds and installs FanCurve. Run as your normal user: macOS asks for your password once.
set -euo pipefail
cd "$(dirname "$0")/.."
[ "$EUID" -ne 0 ] || { echo "Run without sudo: the password is asked for in a dialog."; exit 1; }

./scripts/build.sh

echo "Installing the daemon and the app (administrator password needed)..."
osascript - "$PWD/scripts/install-root.sh" "$PWD/build" <<'APPLESCRIPT'
on run argv
    do shell script (quoted form of item 1 of argv) & " " & (quoted form of item 2 of argv) ¬
        with administrator privileges with prompt "FanCurve quiere instalar su servicio de ventiladores."
end run
APPLESCRIPT

# Menu bar app: per-user LaunchAgent so it starts at login.
AGENT=local.fancurve.menubar
mkdir -p "$HOME/Library/LaunchAgents"
launchctl bootout "gui/$UID/$AGENT" 2>/dev/null || true
for _ in $(seq 50); do launchctl print "gui/$UID/$AGENT" >/dev/null 2>&1 || break; sleep 0.2; done
cp "build/$AGENT.plist" "$HOME/Library/LaunchAgents/$AGENT.plist"
launchctl bootstrap "gui/$UID" "$HOME/Library/LaunchAgents/$AGENT.plist"

echo "FanCurve installed. Log: /var/log/fancurved.log"

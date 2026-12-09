#!/bin/bash
# Builds and installs FanCurve. Run as your normal user: macOS asks for Touch ID
# (or your password) once.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/as-root.sh
[ "$EUID" -ne 0 ] || { echo "Run without sudo: Touch ID is asked for when needed."; exit 1; }

./scripts/build.sh

echo "Installing the daemon and the app (Touch ID or administrator password)..."
as_root "$PWD/scripts/install-root.sh" "$PWD/build"

# Menu bar app: per-user LaunchAgent so it starts at login.
AGENT=local.fancurve.menubar
mkdir -p "$HOME/Library/LaunchAgents"
launchctl bootout "gui/$UID/$AGENT" 2>/dev/null || true
for _ in $(seq 50); do launchctl print "gui/$UID/$AGENT" >/dev/null 2>&1 || break; sleep 0.2; done
cp "build/$AGENT.plist" "$HOME/Library/LaunchAgents/$AGENT.plist"
launchctl bootstrap "gui/$UID" "$HOME/Library/LaunchAgents/$AGENT.plist"

echo "FanCurve installed. Log: /var/log/fancurved.log"

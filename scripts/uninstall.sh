#!/bin/bash
# Removes FanCurve and gives the fans back to macOS. Run as your normal user:
# macOS asks for Touch ID (or your password) once.
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/as-root.sh

AGENT=local.fancurve.menubar
launchctl bootout "gui/$UID/$AGENT" 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/$AGENT.plist"

as_root "$PWD/scripts/uninstall-root.sh"
echo "FanCurve removed; macOS controls the fans again."

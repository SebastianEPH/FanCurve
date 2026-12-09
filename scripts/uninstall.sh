#!/bin/bash
# Removes FanCurve and gives the fans back to macOS. Run as your normal user.
set -uo pipefail
cd "$(dirname "$0")/.."

AGENT=local.fancurve.menubar
launchctl bootout "gui/$UID/$AGENT" 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/$AGENT.plist"

osascript - "$PWD/scripts/uninstall-root.sh" <<'APPLESCRIPT'
on run argv
    do shell script (quoted form of item 1 of argv) ¬
        with administrator privileges with prompt "FanCurve quiere desinstalar su servicio de ventiladores."
end run
APPLESCRIPT
echo "FanCurve removed; macOS controls the fans again."

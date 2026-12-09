#!/bin/bash
# Privileged half of the installer (run as root by install.sh).
set -euo pipefail
BUILD="$1"
LABEL=local.fancurve.daemon

# Stop the running daemon (it hands the fans back to macOS on SIGTERM) and wait for it.
launchctl bootout "system/$LABEL" 2>/dev/null || true
for _ in $(seq 50); do launchctl print "system/$LABEL" >/dev/null 2>&1 || break; sleep 0.2; done

install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
install -o root -g wheel -m 755 "$BUILD/fancurved" /Library/PrivilegedHelperTools/fancurved
install -o root -g wheel -m 644 "$BUILD/$LABEL.plist" "/Library/LaunchDaemons/$LABEL.plist"

rm -rf /Applications/FanCurve.app
ditto "$BUILD/FanCurve.app" /Applications/FanCurve.app
chown -R root:wheel /Applications/FanCurve.app

launchctl bootstrap system "/Library/LaunchDaemons/$LABEL.plist"

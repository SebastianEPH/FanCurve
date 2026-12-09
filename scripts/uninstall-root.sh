#!/bin/bash
# Privileged half of the uninstaller (run as root by uninstall.sh).
set -uo pipefail
LABEL=local.fancurve.daemon

launchctl bootout "system/$LABEL" 2>/dev/null
for _ in $(seq 50); do launchctl print "system/$LABEL" >/dev/null 2>&1 || break; sleep 0.2; done
# Belt and braces: make sure macOS controls the fans again.
[ -x /Library/PrivilegedHelperTools/fancurved ] && /Library/PrivilegedHelperTools/fancurved restore

rm -f "/Library/LaunchDaemons/$LABEL.plist" /Library/PrivilegedHelperTools/fancurved
rm -rf /Applications/FanCurve.app "/Library/Application Support/FanCurve"
rm -f /var/log/fancurved.log

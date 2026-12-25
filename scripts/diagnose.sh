#!/bin/bash
# Collects everything needed to find out why FanCurve does not work on a Mac.
# Briefly spins the fans (needs Touch ID / password) and gives them back to macOS.
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/as-root.sh
swift build -c release >&2 || exit 1
OUT="$PWD/fancurve-diagnostico.txt"
{
    as_root "$PWD/.build/release/fancurved" doctor
    echo; echo "== Service"
    launchctl print system/local.fancurve.daemon 2>&1 | grep -E 'state|last exit|runs|pid|Could not'
    echo; echo "== Log"
    tail -n 40 /var/log/fancurved.log 2>&1
    echo; echo "== SMC keys"
    ./.build/release/smcprobe
} 2>&1 | tee "$OUT"
echo; echo "Report saved to: $OUT"

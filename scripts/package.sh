#!/bin/bash
# Packs ./build into build/FanCurve.zip, the file the app downloads to update itself.
set -euo pipefail
cd "$(dirname "$0")/.."
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir "$STAGE/FanCurve"
ditto build/FanCurve.app "$STAGE/FanCurve/FanCurve.app"
cp build/fancurved build/*.plist scripts/install-root.sh "$STAGE/FanCurve/"
rm -f build/FanCurve.zip
ditto -c -k --keepParent "$STAGE/FanCurve" build/FanCurve.zip
echo "Packed: build/FanCurve.zip"

#!/bin/bash
# Builds the daemon and the menu bar app into ./build (no root needed).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)"

rm -rf build
mkdir -p build/FanCurve.app/Contents/MacOS
cp Resources/Info.plist build/FanCurve.app/Contents/Info.plist
VERSION="$(./scripts/version.sh)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion ${VERSION##*.}" build/FanCurve.app/Contents/Info.plist
cp "$BIN/FanCurveBar" build/FanCurve.app/Contents/MacOS/FanCurve
cp "$BIN/fancurved" build/fancurved
cp launchd/*.plist build/

codesign --force --sign - build/fancurved
codesign --force --sign - build/FanCurve.app
echo "Built $VERSION: build/FanCurve.app, build/fancurved"

#!/bin/bash
# Build MNet.app. Usage: ./build.sh [destination.app]
set -euo pipefail
cd "$(dirname "$0")"
APP="${1:-$HOME/Applications/MNet.app}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build

# MAC vendor table (Wireshark's public copy of the IEEE registry). Fetched once and cached.
if [ ! -s build/manuf.txt ]; then
    curl -fsSL --max-time 60 https://www.wireshark.org/download/automated/data/manuf -o build/manuf.txt \
        || echo "warning: vendor table download failed; vendors will show as Unknown"
fi
[ -s build/manuf.txt ] && cp build/manuf.txt "$APP/Contents/Resources/manuf.txt"

# App icon, drawn by a small script.
if [ ! -s build/AppIcon.icns ] && [ -f tools/icon.swift ]; then
    swiftc -O tools/icon.swift -o build/icon-gen && build/icon-gen build/AppIcon.iconset \
        && iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns || echo "warning: icon not built"
fi
[ -s build/AppIcon.icns ] && cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

swiftc -O -swift-version 5 -parse-as-library \
    -target "$(uname -m)-apple-macosx14.0" \
    Sources/*.swift -o "$APP/Contents/MacOS/MNet"
cp Info.plist "$APP/Contents/Info.plist"

# A real signing identity keeps the Location / Bluetooth / Local Network grants across rebuilds.
# Ad-hoc signing works too, but macOS asks again after every build.
IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID/ {print $2; exit}')"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"

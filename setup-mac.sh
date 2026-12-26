#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -d "Ioniq6OBDBridge.xcodeproj" ]; then
    if command -v xcodegen >/dev/null 2>&1; then
        echo "Generating Ioniq6OBDBridge.xcodeproj..."
        xcodegen generate
    else
        echo "Ioniq6OBDBridge.xcodeproj missing and xcodegen not installed."
        exit 1
    fi
fi

echo "Connected iOS devices:"
xcrun devicectl list devices 2>/dev/null || xcrun xctrace list devices 2>/dev/null || true

echo "Opening Xcode..."
open Ioniq6OBDBridge.xcodeproj
echo ""
echo "In Xcode:"
echo "  1. Select Ioniq6OBDBridge target -> Signing & Capabilities -> choose your Personal Team."
echo "  2. If bundle ID dev.ioniq6.obdbridge is taken, change it to e.g. com.<yourname>.ioniq6obdbridge."
echo "  3. Select your connected iPhone at the top and press Cmd+R (Run)."
echo "  4. On iPhone: Settings -> General -> VPN & Device Management -> Trust your developer profile."

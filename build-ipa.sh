#!/usr/bin/env bash
# Builds an unsigned Release .ipa on Mac WITHOUT needing an iPhone Developer Disk Image.
# Drop the resulting Ioniq6OBDBridge-v0.2.0.ipa straight into iLoader!
set -euo pipefail
cd "$(dirname "$0")"

rm -rf build-ipa Payload Ioniq6OBDBridge-v0.3.0.ipa

echo "Building unsigned arm64 Release app (no Developer Disk Image needed)..."
xcodebuild \
  -project Ioniq6OBDBridge.xcodeproj \
  -target Ioniq6OBDBridge \
  -configuration Release \
  -sdk iphoneos \
  ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CONFIGURATION_BUILD_DIR="$PWD/build-ipa"

mkdir -p Payload
cp -R "build-ipa/Ioniq6OBDBridge.app" Payload/
zip -qry "Ioniq6OBDBridge-v0.3.0.ipa" Payload
rm -rf Payload build-ipa

echo ""
echo "DONE -> $PWD/Ioniq6OBDBridge-v0.3.0.ipa"
echo "Drop Ioniq6OBDBridge-v0.3.0.ipa into iLoader to install on your iPhone!"
open -R "Ioniq6OBDBridge-v0.3.0.ipa" 2>/dev/null || true

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodegen generate
xcodebuild -quiet -project CheckIn.xcodeproj -scheme CheckInMac -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/local \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS= CODE_SIGN_ENTITLEMENTS= CODE_SIGNING_ALLOWED=NO build
app=.build/local/Build/Products/Release/CheckInMac.app
codesign --force --entitlements Local.entitlements -s - "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"

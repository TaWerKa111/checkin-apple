#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodegen generate --spec local.yml
xcodebuild -quiet -project CheckInLocal.xcodeproj -scheme CheckInMac -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/local \
  OTHER_CFLAGS="\$(inherited) -ffile-prefix-map=$PWD=." \
  OTHER_CPLUSPLUSFLAGS="\$(inherited) -ffile-prefix-map=$PWD=." \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS=PRO_ENABLED CODE_SIGN_ENTITLEMENTS= CODE_SIGNING_ALLOWED=NO build
app=.build/local/Build/Products/Release/CheckInMac.app
xcrun strip -S "$app/Contents/MacOS/CheckInMac"
codesign --force --entitlements Local.entitlements -s - "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"

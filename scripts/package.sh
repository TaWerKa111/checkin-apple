#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEVELOPER_DIR="$(xcode-select -p)"
export DEVELOPER_DIR
if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi
mode="$1"
mkdir -p .build/releases
stage=$(mktemp -d "$PWD/.build/distribution.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
verify_groups() {
    local app="$1" extension="$2" component entitlements
    for component in "$app" "$extension"; do
        entitlements="$stage/groups.plist"
        codesign -d --xml --entitlements - "$component" > "$entitlements"
        [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.application-groups:0' "$entitlements")" == group.tech.dadg.CheckIn ]] ||
            { echo "Missing widget group on $component" >&2; exit 1; }
    done
}
case "$mode" in
  preview)
    ./build-local.sh
    app="$PWD/.build/local/Build/Products/Release/CheckInMac.app"
    ;;
  developer-id|store-mac|store-ios)
    : "${DEVELOPMENT_TEAM:?Specify your Apple development team}"
    [[ "$DEVELOPMENT_TEAM" =~ ^[A-Z0-9]{10}$ ]] || { echo "Invalid team identifier" >&2; exit 1; }
    scheme=CheckInMac
    platform=macOS
    method="app-store-connect"
    if [[ "$mode" == store-ios ]]; then scheme=CheckInMobile; platform=iOS; fi
    if [[ "$mode" == developer-id ]]; then
      method=developer-id
      : "${NOTARY_PROFILE:?Specify a notarytool keychain profile}"
      security find-identity -p codesigning -v | grep -F "Developer ID Application:" | grep -F "($DEVELOPMENT_TEAM)" >/dev/null ||
        { echo "No Developer ID Application identity for this team" >&2; exit 1; }
    fi
    xcodegen generate
    archive="$stage/CheckIn.xcarchive"
    xcodebuild -project CheckIn.xcodeproj -scheme "$scheme" -destination "generic/platform=$platform" \
      -archivePath "$archive" -configuration Release DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
      OTHER_CFLAGS="\$(inherited) -ffile-prefix-map=$PWD=." \
      OTHER_CPLUSPLUSFLAGS="\$(inherited) -ffile-prefix-map=$PWD=." archive
    host="$archive/Products/Applications/$scheme.app"
    if [[ "$scheme" == CheckInMac ]]; then
        verify_groups "$host" "$host/Contents/PlugIns/OverviewMac.appex"
    else
        verify_groups "$host" "$host/PlugIns/OverviewMobile.appex"
    fi
    opts="$stage/ExportOptions.plist"
    plutil -create xml1 "$opts"
    plutil -insert method -string "$method" "$opts"
    plutil -insert teamID -string "$DEVELOPMENT_TEAM" "$opts"
    plutil -insert destination -string export "$opts"
    plutil -insert signingStyle -string automatic "$opts"
    plutil -insert iCloudContainerEnvironment -string Production "$opts"
    out="$PWD/.build/releases/$mode"
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out" -exportOptionsPlist "$opts"
    if [[ "$method" == app-store-connect ]]; then echo "Store export at $out"; exit 0; fi
    app="$out/$scheme.app"
    verify_groups "$app" "$app/Contents/PlugIns/OverviewMac.appex"
    codesign --verify --strict --deep "$app"
    codesign -dv --verbose=4 "$app" 2>&1 | grep "^Authority=Developer ID Application:" >/dev/null
    ditto -c -k --keepParent "$app" "$stage/submit.zip"
    xcrun notarytool submit "$stage/submit.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute "$app"
    ;;
  *) echo "Expected preview, store-mac, store-ios or developer-id" >&2; exit 2 ;;
esac
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
file="Check-in-$version-$mode-macOS.zip"
ditto -c -k --keepParent --norsrc --noextattr --noacl "$app" "$stage/$file"
ditto -x -k "$stage/$file" "$stage/extracted"
copy="$stage/extracted/CheckInMac.app"
codesign --verify --deep --strict "$copy"
if [[ "$mode" == developer-id ]]; then xcrun stapler validate "$copy"; fi
if LC_ALL=C grep -a -r -q -E '/Users/[^/]+/|/private/var/folders/|/tmp/checkin-' "$copy"; then
    echo "Local path in archive" >&2
    exit 1
fi
cd .build/releases
mv "$stage/$file" "$file"
shasum -a 256 "$file" > "$file.sha256"
shasum -a 256 --check "$file.sha256"

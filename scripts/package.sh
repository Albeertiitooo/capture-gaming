#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
name="CaptureGaming-$version"
mkdir -p dist
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
./build.sh
ditto --norsrc -c -k --keepParent "Capture Gaming.app" "$stage/$name.zip"
unzip -Z1 "$stage/$name.zip" | awk 'index($0,"Capture Gaming.app/")!=1 {exit 1}'
ditto -x -k "$stage/$name.zip" "$stage/check"
app="$stage/check/Capture Gaming.app"
codesign --verify --deep --strict "$app"
test -s "$app/Contents/Resources/AppIcon.icns"
"$app/Contents/MacOS/CaptureGaming" --test
"$app/Contents/MacOS/CaptureGaming" --rtc-test
"$app/Contents/MacOS/CaptureGaming" --hevc-test
mv "$stage/$name.zip" "dist/$name.zip"
cd dist
shasum -a 256 "$name.zip" > "$name.zip.sha256"

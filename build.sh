#!/bin/bash
set -eu
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/Capture Gaming.app"
mkdir -p "$app/Contents/"{MacOS,Frameworks,Resources}
cp Info.plist "$app/Contents/"
./scripts/icon.sh "$app/Contents/Resources/AppIcon.icns"
cp -RX Licenses "$app/Contents/Resources/Licenses"
./scripts/webrtc.sh "$stage"
framework="$stage/WebRTC.xcframework/macos-x86_64_arm64"
cp -RX "$framework/WebRTC.framework" "$app/Contents/Frameworks/WebRTC.framework"
codesign --force --sign - "$app/Contents/Frameworks/WebRTC.framework"
swiftc -swift-version 5 -parse-as-library -whole-module-optimization -O -target arm64-apple-macos26.0 -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$HOME/Library/Caches/CaptureGaming}" -F "$framework" -import-objc-header Core/RTCAudioDevice.h -Xlinker -rpath -Xlinker @executable_path/../Frameworks *.swift Core/*.swift -o "$app/Contents/MacOS/CaptureGaming"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/CaptureGaming" --test
"$app/Contents/MacOS/CaptureGaming" --rtc-test
ditto --norsrc "$app" "Capture Gaming.app"
codesign --verify --deep "Capture Gaming.app"

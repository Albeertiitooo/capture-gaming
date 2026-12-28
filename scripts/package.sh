#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
name="CaptureGaming-$version"
mkdir -p dist
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
./build.sh
mkdir "$stage/$name"
cp -RX "Capture Gaming.app" Instalar.command LEEME.txt "$stage/$name/"
ditto --norsrc -c -k --keepParent "$stage/$name" "dist/$name.zip"
ditto -x -k "dist/$name.zip" "$stage/check"
HOME="$stage/test" "$stage/check/$name/Instalar.command" --solo-copiar
app="$stage/test/Downloads/Projects/$name/Capture Gaming.app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/CaptureGaming" --test
"$app/Contents/MacOS/CaptureGaming" --rtc-test
cd dist
shasum -a 256 "$name.zip" > "$name.zip.sha256"

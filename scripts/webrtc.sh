#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
archive=.build/WebRTC-M157.zip
digest=ffb1221be2138ecc6bc92300ae4f0157e18694d652db9921e4251992ea91a328
if [[ ! -f "$archive" ]]; then
  temp=$(mktemp -d)
  trap 'rm -rf "$temp"' EXIT
  curl --proto '=https' --proto-redir '=https' --retry 2 -fsSL "https://github.com/stasel/WebRTC/releases/download/157.0.0/WebRTC-M157.xcframework.zip" -o "$temp/download"
  echo "$digest  $temp/download" | shasum -a 256 -c -
  mv "$temp/download" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 -c -
unzip -qo "$archive" 'WebRTC.xcframework/macos-x86_64_arm64/*' -d "$1"

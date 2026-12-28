#!/bin/bash
set -euo pipefail
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
base="$(cd "$(dirname "$0")/.." && pwd)"
mkdir "$stage/AppIcon.iconset"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
        px=$((size * scale))
        sips -z "$px" "$px" "$base/Assets/AppIcon.png" --out "$stage/AppIcon.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
swift -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$HOME/Library/Caches/CaptureGaming}" "$base/scripts/PackIcon.swift" "$stage/AppIcon.iconset" "$1"

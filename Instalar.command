#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="Capture Gaming.app"
codesign --verify --deep "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+([.][0-9]+)*$ ]] || exit 1
target="$HOME/Downloads/Projects/CaptureGaming-$version"
mkdir -p "$HOME/Downloads/Projects"
if ! mkdir "$target"; then
  echo "No se pudo crear $target. No se ha reemplazado ningún archivo."
  exit 1
fi
cp -RX "$app" LEEME.txt "$target/"
codesign --verify --deep "$target/$app"
echo "Copia comprobada en $target"
if [[ "${1:-}" != "--solo-copiar" ]]; then
  open "$target/$app"
fi

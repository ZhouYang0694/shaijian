#!/bin/bash
# Build locally with the macOS Command Line Tools, without Xcode or package downloads.
set -euo pipefail
cd "$(dirname "$0")"
dest="${1:-$PWD/build}"
temp="${2:-$dest/.intermediate}"
mkdir -p "$dest" "$temp"
app="$dest/晒笺.app"
swiftc -swift-version 5 -O -whole-module-optimization -target arm64-apple-macosx26.0 \
    -module-cache-path "$temp/mcache" Sources/*.swift -o "$temp/Shaijian"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$temp/Shaijian" "$app/Contents/MacOS/Shaijian"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns Resources/使用说明.txt LICENSE LICENSE-MemoLine LICENSE-Tendedero NOTICE "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"
printf '完成 %s\n' "$app"


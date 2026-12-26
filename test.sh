#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest="${1:-$PWD/build/tests}"
mkdir -p "$dest"
dest="$(cd "$dest" && pwd)"
opts=(-swift-version 5 -target arm64-apple-macosx26.0 -module-cache-path "$dest/mcache")
swiftc "${opts[@]}" Sources/Storage.swift Tests/StorageTests.swift -o "$dest/StorageTests"
"$dest/StorageTests"
swiftc "${opts[@]}" Sources/Storage.swift Sources/Insights.swift Tests/InsightTests.swift -o "$dest/InsightTests"
"$dest/InsightTests"
swiftc "${opts[@]}" Sources/{Storage,GrabArea,Line,LineView,Placement,MemoView,Stacks,Appearance}.swift Tests/PlacementTests.swift -o "$dest/PlacementTests"
"$dest/PlacementTests"
swiftc "${opts[@]}" Sources/WeChatClient.swift Tests/WeChatWireTests.swift -o "$dest/WeChatWireTests"
"$dest/WeChatWireTests"
if [[ "${2:-}" == "--ui" ]]; then
    bash Tools/compile-test.sh "$dest/InteractionTests"
    "$dest/InteractionTests"
fi

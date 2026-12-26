#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:?Specify the test program output path}"
files=()
for f in Sources/*.swift; do
    if [[ "$f" != Sources/App.swift ]]; then files+=("$f"); fi
done
swiftc -swift-version 5 -target arm64-apple-macosx26.0 -module-cache-path "$(dirname "$out")/mcache" "${files[@]}" Tests/InteractionTests.swift Tests/WeChatInteraction.swift -o "$out"

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=.build/Claude2Codex.app
mkdir -p "$app/Contents/MacOS"
export MACOSX_DEPLOYMENT_TARGET=14.0
swiftc -swift-version 5 Sources/Bridge.swift Sources/ConversationList.swift Tests/main.swift -o .build/test
.build/test
swiftc -swift-version 5 -O Sources/*.swift -o "$app/Contents/MacOS/Claude2Codex"
cp Info.plist "$app/Contents/"
codesign -fs - "$app"
codesign --verify --strict "$app"

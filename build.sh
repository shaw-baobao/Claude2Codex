#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=.build/Claude2Codex.app
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"
export MACOSX_DEPLOYMENT_TARGET=14.0
core=(Sources/{Bridge,ConversationList,Localization,Library}.swift)
swiftc -swift-version 5 "${core[@]}" Tests/main.swift -o .build/test
.build/test
for lang in Resources/*.lproj; do
  plutil -lint "$lang/Localizable.strings"
  ditto "$lang" "$resources/$(basename "$lang")"
done
xcrun actool "$PWD/Assets/AppIcon.icon" --compile "$PWD/$resources" \
  --app-icon AppIcon --platform macosx --target-device mac \
  --minimum-deployment-target "$MACOSX_DEPLOYMENT_TARGET" \
  --output-partial-info-plist "$PWD/.build/icon.plist" --output-format human-readable-text --warnings --errors
swiftc -swift-version 5 -O Sources/*.swift -o "$app/Contents/MacOS/Claude2Codex"
cp Info.plist "$app/Contents/"
codesign -fs - "$app"
codesign --verify --strict "$app"
# Incremental builds replace files inside the bundle without changing the directory date.
# Give Launch Services and the Dock a fresh modification time on each successful build.
test -s "$resources/AppIcon.icns"
test -s "$resources/Assets.car"
touch "$app"

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
release=false
case "${1:-}" in
  --release) release=true ;;
  "") ;;
  *) echo "Usage: $0 [--release]" >&2; exit 2 ;;
esac
mkdir -p .build
stage=$(mktemp -d "$PWD/.build/build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Claude2Codex.app"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"
export MACOSX_DEPLOYMENT_TARGET=14.0
core=(Sources/{Bridge,ConversationList,ImportDates,Installation,Localization,Library,Projects,Recovery,SidebarRepair,SidebarStore,Transcript}.swift)
swiftc -swift-version 5 -D INTEGRATION_TESTS "${core[@]}" Tests/*.swift -o "$stage/test"
"$stage/test"
for lang in Resources/*.lproj; do
  plutil -lint "$lang/Localizable.strings"
  ditto "$lang" "$resources/$(basename "$lang")"
done
xcrun actool "$PWD/Assets/AppIcon.icon" --compile "$resources" \
  --app-icon AppIcon --platform macosx --target-device mac \
  --minimum-deployment-target "$MACOSX_DEPLOYMENT_TARGET" \
  --output-partial-info-plist "$stage/icon.plist" --output-format human-readable-text --warnings --errors
binary="$app/Contents/MacOS/Claude2Codex"
if "$release"; then
  for arch in arm64 x86_64; do
    xcrun --sdk macosx swiftc -swift-version 5 -O -whole-module-optimization -D DISTRIBUTION \
      -target "$arch-apple-macosx$MACOSX_DEPLOYMENT_TARGET" Sources/*.swift -o "$stage/$arch"
  done
  xcrun lipo -create "$stage/arm64" "$stage/x86_64" -output "$binary"
else
  swiftc -swift-version 5 -O Sources/*.swift -o "$binary"
fi
cp Info.plist "$app/Contents/"
codesign -fs - "$app"
codesign --verify --strict --all-architectures "$app"
# Give Launch Services and the Dock a fresh modification time on each successful build.
test -s "$resources/AppIcon.icns"
test -s "$resources/Assets.car"
touch "$app"
"$stage/test" "$app"
if "$release"; then
  scripts/package-dmg.sh "$app" "$stage/Claude2Codex.dmg"
  mv "$stage/Claude2Codex.dmg" .build/Claude2Codex.dmg
  (cd .build && shasum -a 256 Claude2Codex.dmg > Claude2Codex.dmg.sha256)
fi
if [[ -e .build/Claude2Codex.app ]]; then
  mv .build/Claude2Codex.app "$stage/previous.app"
fi
mv "$app" .build/Claude2Codex.app

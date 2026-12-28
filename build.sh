#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
flags=(-O)
case "${1:-}" in
  --release) flags+=(-D DISTRIBUTION) ;;
  "") ;;
  *) echo "Usage: $0 [--release]" >&2; exit 2 ;;
esac
app=.build/Claude2Codex.app
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"
export MACOSX_DEPLOYMENT_TARGET=14.0
core=(Sources/{Bridge,ConversationList,Installation,Localization,Library,Projects,Recovery}.swift)
swiftc -swift-version 5 "${core[@]}" Tests/*.swift -o .build/test
.build/test
for lang in Resources/*.lproj; do
  plutil -lint "$lang/Localizable.strings"
  ditto "$lang" "$resources/$(basename "$lang")"
done
xcrun actool "$PWD/Assets/AppIcon.icon" --compile "$PWD/$resources" \
  --app-icon AppIcon --platform macosx --target-device mac \
  --minimum-deployment-target "$MACOSX_DEPLOYMENT_TARGET" \
  --output-partial-info-plist "$PWD/.build/icon.plist" --output-format human-readable-text --warnings --errors
swiftc -swift-version 5 "${flags[@]}" Sources/*.swift -o "$app/Contents/MacOS/Claude2Codex"
cp Info.plist "$app/Contents/"
codesign -fs - "$app"
codesign --verify --strict "$app"
# Incremental builds replace files inside the bundle without changing the directory date.
# Give Launch Services and the Dock a fresh modification time on each successful build.
test -s "$resources/AppIcon.icns"
test -s "$resources/Assets.car"
touch "$app"
.build/test "$app"
if [[ "${1:-}" == --release ]]; then
  version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
  archive=".build/Claude2Codex-$version-macOS-$(uname -m).zip"
  ditto -c -k --keepParent "$app" "$archive"
  unzip -tq "$archive"
fi

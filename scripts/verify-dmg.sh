#!/bin/bash
set -euo pipefail
dmg="${1:?Missing disk image}"
expected="${2:-}"
hdiutil verify -quiet "$dmg"
mount=$(mktemp -d "${TMPDIR:-/tmp}/Claude2Codex.XXXXXX")
cleanup() {
  hdiutil detach -quiet "$mount" || true
  rmdir "$mount" 2>/dev/null || true
}
trap cleanup EXIT
hdiutil attach -readonly -nobrowse -noautoopen -quiet -mountpoint "$mount" "$dmg"
app="$mount/Claude2Codex.app"
plist="$app/Contents/Info.plist"
test "$(readlink "$mount/Applications")" = /Applications
test -s "$mount/.DS_Store"
test -s "$mount/.VolumeIcon.icns"
test -s "$mount/.background.tiff"
for item in "$mount"/*; do
  if [[ "$item" != "$app" && "$item" != "$mount/Applications" ]]; then
    echo "Unexpected item in the disk image: ${item##*/}" >&2
    exit 1
  fi
done
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = com.shawbaobao.Claude2Codex
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
codesign --verify --strict --all-architectures "$app"
for arch in arm64 x86_64; do
  xcrun lipo "$app/Contents/MacOS/Claude2Codex" -verify_arch "$arch"
done
if [[ -n "$expected" ]]; then
  diff -qr "$expected" "$app"
fi
echo "Verified Claude2Codex $version (arm64 and x86_64) and Applications shortcut"

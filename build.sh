#!/bin/bash
# Builds Pebble.app next to this script. Set the version in Info.plist.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
app="$tmp/Pebble.app"; c="$app/Contents"
mkdir -p "$c/MacOS" "$c/Resources" "$c/Frameworks" "$tmp/AppIcon.iconset"

swift build -c release
bin=$(swift build -c release --show-bin-path)
cp "$bin/Pebble" "$c/MacOS/Pebble"
strip -S -x "$c/MacOS/Pebble"
# ditto keeps the links inside the framework; cp -R does not.
ditto "$bin/Sparkle.framework" "$c/Frameworks/Sparkle.framework"

swiftc -parse-as-library icon.swift Sources/CursorShape.swift -o "$tmp/icon"
for n in 16 32 128 256 512; do
  "$tmp/icon" $n "$tmp/AppIcon.iconset/icon_${n}x${n}.png"
  "$tmp/icon" $((n * 2)) "$tmp/AppIcon.iconset/icon_${n}x${n}@2x.png"
done
iconutil -c icns "$tmp/AppIcon.iconset" -o "$c/Resources/AppIcon.icns"

cp Info.plist "$c/"
# Sparkle compares this number, so it has to rise with every build. The clock does that by itself.
plutil -replace CFBundleVersion -string "${APP_BUILD:-$(date +%y%m%d%H%M)}" "$c/Info.plist"

# Ad-hoc, inside out. No hardened runtime: without a Team ID it would refuse to load Sparkle.
sign() { codesign --force --sign - --timestamp=none "$1" 2>/dev/null; }
find "$c/Frameworks/Sparkle.framework/Versions/B" \( -name '*.app' -o -name '*.xpc' \) -print0 |
  while IFS= read -r -d '' nested; do sign "$nested"; done
sign "$c/Frameworks/Sparkle.framework/Versions/B/Autoupdate"
sign "$c/Frameworks/Sparkle.framework"
sign "$app"
codesign --verify --deep --strict "$app"

rm -rf Pebble.app && mv "$app" Pebble.app
echo "Built $(pwd)/Pebble.app"

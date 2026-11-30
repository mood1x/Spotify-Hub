#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
swift build -c release "$@"
build_dir="$(swift build -c release "$@" --show-bin-path)"
app=".build/Spotify Hub.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Scripts/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp "$build_dir/SpotifyHub" "$app/Contents/MacOS/SpotifyHub"
codesign --force --sign - "$app"

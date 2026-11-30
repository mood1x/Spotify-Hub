#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

suffix=""
case "${1:-}" in
    --preview)
        suffix="-preview"
        ;;
    "")
        : "${SPOTIFY_HUB_SIGNING_IDENTITY:?Set a Developer ID Application signing identity}"
        : "${SPOTIFY_HUB_NOTARY_PROFILE:?Set a notarytool Keychain profile}"
        ;;
    *)
        printf '%s\n' "Usage: sh Scripts/release.sh [--preview]" >&2
        exit 2
        ;;
esac

sh Scripts/bundle.sh --arch arm64 --arch x86_64 --scratch-path .build/universal-release

stage="$(mktemp -d "$PWD/.build/release-stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Spotify Hub.app"
ditto ".build/Spotify Hub.app" "$app"

version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
executable="$app/Contents/MacOS/SpotifyHub"
architectures="$(lipo -archs "$executable")"
for architecture in arm64 x86_64; do
    case " $architectures " in
        *" $architecture "*) ;;
        *) printf 'Missing architecture: %s\n' "$architecture" >&2; exit 1 ;;
    esac
done
cmp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

if [ -z "$suffix" ]; then
    codesign --force --sign "$SPOTIFY_HUB_SIGNING_IDENTITY" --timestamp --options runtime \
        --entitlements Scripts/Distribution.entitlements "$app"
    codesign --verify --strict --all-architectures "$app"
    ditto -c -k --keepParent "$app" "$stage/notarize.zip"
    xcrun notarytool submit "$stage/notarize.zip" --keychain-profile "$SPOTIFY_HUB_NOTARY_PROFILE" \
        --wait --output-format json > "$stage/notarization.json"
    if [ "$(plutil -extract status raw "$stage/notarization.json")" != "Accepted" ]; then
        cat "$stage/notarization.json" >&2
        exit 1
    fi
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose "$app"
fi

codesign --verify --strict --all-architectures "$app"
mkdir -p .build/releases
archive="Spotify-Hub-${version}-macOS-universal${suffix}.zip"
ditto -c -k --keepParent "$app" "$stage/$archive"
mv -f "$stage/$archive" ".build/releases/$archive"
printf '%s\n' ".build/releases/$archive"

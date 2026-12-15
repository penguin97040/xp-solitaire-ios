#!/bin/bash
# Builds an unsigned iPhone app package (dist/XP Solitaire.ipa) for AltStore or
# SideStore, which sign it with your own Apple ID when they install it.
#
# Usage: tools/build_ipa.sh [--sol PATH] [--cards PATH]
# The options are passed to tools/build_assets.py; by default sol.exe and cards.dll
# are read from the folder above this repository.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$REPO/build"
DIST="$REPO/dist"
APP_NAME="XP Solitaire"

# Use the full Xcode even when xcode-select points at the Command Line Tools.
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

python3 -P "$REPO/tools/build_assets.py" "$@"

rm -rf "$BUILD/ipa" "$DIST"
xcodebuild -quiet \
    -project "$REPO/XPSolitaire.xcodeproj" \
    -target XPSolitaire \
    -configuration Release \
    -sdk iphoneos \
    SYMROOT="$BUILD/ipa/products" \
    OBJROOT="$BUILD/ipa/intermediates" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    build

APP="$BUILD/ipa/products/Release-iphoneos/$APP_NAME.app"
[ -d "$APP" ] || { echo "build_ipa.sh: $APP was not built" >&2; exit 1; }

STAGE="$BUILD/ipa/stage"
mkdir -p "$STAGE/Payload" "$DIST"
cp -R "$APP" "$STAGE/Payload/"
# Fixed timestamps and sorted entries keep the package the same from build to build.
find "$STAGE" -exec touch -h -t 200101010000 {} +
(cd "$STAGE" && find Payload | LC_ALL=C sort | zip -q -X -@ "$DIST/$APP_NAME.ipa")

echo "Built $DIST/$APP_NAME.ipa"

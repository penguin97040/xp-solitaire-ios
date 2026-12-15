#!/bin/bash
# Builds a signed copy of the app and installs it on an iPhone connected to this Mac
# (by cable, or over Wi-Fi once paired). Needs a paid Apple Developer account signed
# in to Xcode (Xcode > Settings > Accounts) and Config/Local.xcconfig with your Team ID.
#
# Usage: tools/install_on_iphone.sh [device-id] [--sol PATH] [--cards PATH]
# Without a device ID it uses the first paired iPhone that is available.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$REPO/build/device"

if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

if ! grep -Eq '^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Z0-9]{10}' \
        "$REPO/Config/Local.xcconfig" 2>/dev/null; then
    echo "install_on_iphone.sh: copy Config/Local.xcconfig.example to Config/Local.xcconfig and set DEVELOPMENT_TEAM" >&2
    exit 1
fi

DEVICE=""
if [ $# -gt 0 ] && [[ "$1" != --* ]]; then
    DEVICE="$1"
    shift
fi
if [ -z "$DEVICE" ]; then
    LIST="$(mktemp)"
    trap 'rm -f "$LIST"' EXIT
    xcrun devicectl list devices --json-output "$LIST" >/dev/null
    DEVICE="$(python3 - "$LIST" <<'PY'
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
for d in devices:
    hw = d.get("hardwareProperties", {})
    conn = d.get("connectionProperties", {})
    if hw.get("platform") == "iOS" and hw.get("reality") == "physical" \
            and conn.get("pairingState") == "paired":
        print(hw["udid"])
        break
PY
)"
fi
[ -n "$DEVICE" ] || { echo "install_on_iphone.sh: no paired iPhone found; plug it in and unlock it" >&2; exit 1; }

python3 "$REPO/tools/build_assets.py" "$@"

xcodebuild -quiet \
    -project "$REPO/XPSolitaire.xcodeproj" \
    -scheme XPSolitaire \
    -configuration Release \
    -destination "id=$DEVICE" \
    -derivedDataPath "$BUILD" \
    -allowProvisioningUpdates \
    build

APP="$BUILD/Build/Products/Release-iphoneos/XP Solitaire.app"
xcrun devicectl device install app --device "$DEVICE" "$APP"
echo "Installed on the iPhone. Open Solitaire from the Home Screen."

#!/bin/bash
# Builds a signed copy of the app and installs it on an iPhone connected to this Mac
# (by cable, or over Wi-Fi once paired). Needs a paid Apple Developer account signed
# in to Xcode (Xcode > Settings > Accounts) and Config/Local.xcconfig with your Team ID.
#
# Usage: tools/install_on_iphone.sh [device-id] [--sol PATH] [--cards PATH]
# Without a device ID it uses the first paired iPhone that is connected now.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$REPO/build/device"

if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

TEAM_LINE='^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Z0-9]{10}[[:space:]]*(//.*)?$'
if ! grep -Eq "$TEAM_LINE" "$REPO/Config/Local.xcconfig" 2>/dev/null \
        || grep -Eq '^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*ABCDE12345' "$REPO/Config/Local.xcconfig"; then
    echo "install_on_iphone.sh: copy Config/Local.xcconfig.example to Config/Local.xcconfig and set DEVELOPMENT_TEAM to your own Team ID" >&2
    exit 1
fi

# Picking a team in Xcode's Signing & Capabilities tab writes the Team ID into the
# tracked project file, where it would be published with the next commit.
if grep -q 'DEVELOPMENT_TEAM\|DevelopmentTeam' "$REPO/XPSolitaire.xcodeproj/project.pbxproj"; then
    echo "install_on_iphone.sh: XPSolitaire.xcodeproj/project.pbxproj contains a Team ID." >&2
    echo "Discard that change (git checkout -- XPSolitaire.xcodeproj/project.pbxproj) and keep the Team ID in Config/Local.xcconfig only." >&2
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
            and hw.get("deviceType") == "iPhone" \
            and conn.get("pairingState") == "paired" \
            and conn.get("tunnelState") == "connected":
        print(hw["udid"])
        break
PY
)"
fi
[ -n "$DEVICE" ] || { echo "install_on_iphone.sh: no connected, paired iPhone found; plug it in and unlock it" >&2; exit 1; }
echo "Installing on device $DEVICE"

python3 "$REPO/tools/build_assets.py" "$@"

xcodebuild -quiet \
    -project "$REPO/XPSolitaire.xcodeproj" \
    -scheme XPSolitaire \
    -configuration Release \
    -destination "id=$DEVICE" \
    -derivedDataPath "$BUILD" \
    -allowProvisioningUpdates \
    -allowProvisioningDeviceRegistration \
    build

APP="$BUILD/Build/Products/Release-iphoneos/XP Solitaire.app"
xcrun devicectl device install app --device "$DEVICE" "$APP"
echo "Installed on the iPhone. Open Solitaire from the Home Screen."

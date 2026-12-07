#!/bin/bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: ./ios/deploy.sh [device-identifier]

Run without an identifier to list devices. Pass an identifier to build and
install a signed release. Open ROM Room from the iPhone's Home Screen.

Optional signing overrides:
  ROM_ROOM_TEAM_ID    Apple development team ID
  ROM_ROOM_BUNDLE_ID  Bundle identifier for the signed app
EOF
}

case "${1:-}" in
    -h|--help)
        usage
        exit 0
        ;;
    "")
        usage
        printf '\n'
        exec xcrun devicectl list devices
        ;;
esac

if [[ $# -ne 1 || $1 == -* ]]; then
    usage >&2
    exit 2
fi

ios_dir="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
derived_data="$ios_dir/DerivedData"
app="$derived_data/Build/Products/Release-iphoneos/ROM Room.app"

signing_settings=(CODE_SIGNING_ALLOWED=YES)
if [[ -n ${ROM_ROOM_TEAM_ID:-} ]]; then
    signing_settings+=("DEVELOPMENT_TEAM=$ROM_ROOM_TEAM_ID")
fi
if [[ -n ${ROM_ROOM_BUNDLE_ID:-} ]]; then
    signing_settings+=("PRODUCT_BUNDLE_IDENTIFIER=$ROM_ROOM_BUNDLE_ID")
fi

xcodebuild -project "$ios_dir/ROM Room.xcodeproj" -scheme 'ROM Room' \
    -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath "$derived_data" -allowProvisioningUpdates \
    "${signing_settings[@]}" build

xcrun devicectl device install app --device "$1" "$app"
printf "Open ROM Room from the iPhone's Home Screen.\n"

#!/bin/bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: ./ios/package-ipa.sh

Package the signed Release iOS build under ios/DerivedData into
ios/build/ROM Room.ipa. The app and its provisioning profile are packaged as-is.
EOF
}

if [[ $# -eq 1 && ( $1 == -h || $1 == --help ) ]]; then
    usage
    exit 0
fi
if [[ $# -ne 0 ]]; then
    usage >&2
    exit 2
fi

ios_dir="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
app="$ios_dir/DerivedData/Build/Products/Release-iphoneos/ROM Room.app"
output_dir="$ios_dir/build"
ipa="$output_dir/ROM Room.ipa"

if [[ ! -f "$app/_CodeSignature/CodeResources" || ! -f "$app/embedded.mobileprovision" ]]; then
    printf 'A signed iOS Release build with an embedded provisioning profile is required.\nExpected app: %s\n' "$app" >&2
    exit 1
fi

mkdir -p "$output_dir"
work_dir="$(mktemp -d "$output_dir/.package-ipa.XXXXXXXX")"
trap 'rm -rf -- "$work_dir"' EXIT

mkdir "$work_dir/Payload"
ditto --norsrc "$app" "$work_dir/Payload/ROM Room.app"
ditto -c -k --norsrc --keepParent "$work_dir/Payload" "$work_dir/ROM Room.ipa"
mv -f "$work_dir/ROM Room.ipa" "$ipa"
printf 'Created %s\n' "$ipa"

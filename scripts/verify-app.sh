#!/bin/bash
# Works offline. It never launches the supplied bundle or requests administrator access.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
app="${1:-/Applications/MacAppSplit.app}"
if [[ "$app" != /* ]]; then app="$PWD/$app"; fi
cd "$(dirname "$0")/.."
source scripts/deps.sh
if [[ "$(uname -s)" != Darwin ]]; then
    echo "Bundle verification requires macOS" >&2
    exit 1
fi

mac="$app/Contents/MacOS"
resources="$app/Contents/Resources"
plist="$app/Contents/Info.plist"
codesign --verify --strict --deep --verbose=2 "$app"
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == io.github.flyingfiish.MacAppSplit ]]
[[ "$(plutil -extract CFBundleExecutable raw "$plist")" == MacAppSplit ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$(cat VERSION)" ]]
for binary in "$mac/MacAppSplit" "$mac/macappsplit-session" "$resources/sing-box"; do
    [[ -f "$binary" && ! -L "$binary" ]]
    lipo "$binary" -verify_arch arm64
done
helper_sha=$(plutil -extract MacAppSplitHelperSHA256 raw "$plist")
[[ "$helper_sha" =~ ^[0-9a-f]{64}$ ]]
verify_file "$mac/macappsplit-session" "$helper_sha"
engine_checksums darwin-arm64
verify_file "$resources/sing-box" "$engine_sha"
verify_file "$resources/Source/sing-box-$version-source.tar.gz" "$source_sha"
cmp LICENSE "$resources/Licenses/LICENSE"
cmp Resources/licenses/sing-box-LICENSE.txt "$resources/Licenses/sing-box-LICENSE.txt"
cmp Resources/licenses/GPL-3.0.txt "$resources/Licenses/GPL-3.0.txt"
echo "MacAppSplit integrity checks passed. Ad hoc signing does not verify publisher identity."

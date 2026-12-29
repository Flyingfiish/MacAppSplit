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
[[ "$(plutil -extract LSMinimumSystemVersion raw "$plist")" == 15.0 ]]
for binary in "$mac/MacAppSplit" "$mac/macappsplit-session" "$resources/sing-box"; do
    [[ -f "$binary" && ! -L "$binary" ]]
    lipo "$binary" -verify_arch arm64
    # Inspect the actual deployment target of every Mach-O, including the independent engine.
    otool -l "$binary" | awk '
        $1=="minos" {print "Minimum macOS " $2; if ($2+0 <= 15) ok=1; else bad=1}
        $1=="cmd" && $2=="LC_RPATH" {path=1}
        path && $1=="path" {if ($2!="/usr/lib/swift") bad=1; path=0}
        END {if (!ok || bad) exit 1}
    '
done
helper_sha=$(plutil -extract MacAppSplitHelperSHA256 raw "$plist")
[[ "$helper_sha" =~ ^[0-9a-f]{64}$ ]]
verify_file "$mac/macappsplit-session" "$helper_sha"
engine_checksums darwin-arm64
verify_file "$resources/sing-box" "$engine_sha"
verify_file "$resources/Source/sing-box-$version-source.tar.gz" "$source_sha"
verify_file "$resources/Source/sing-box-$version-darwin-arm64-vendor.tar" "$vendor_sha"
cmp docs/ENGINE.md "$resources/Source/ENGINE.md"
cmp scripts/deps.sh "$resources/Source/deps.sh"
cmp scripts/engine-sources.py "$resources/Source/engine-sources.py"
cmp LICENSE "$resources/Licenses/LICENSE"
cmp Resources/licenses/sing-box-LICENSE.txt "$resources/Licenses/sing-box-LICENSE.txt"
cmp Resources/licenses/GPL-3.0.txt "$resources/Licenses/GPL-3.0.txt"
echo "MacAppSplit integrity checks passed. Ad hoc signing does not verify publisher identity."

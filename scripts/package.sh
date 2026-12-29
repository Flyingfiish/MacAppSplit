#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
    echo "Packaging requires macOS and Xcode" >&2
    exit 1
fi
source scripts/deps.sh
prepare_engine darwin-arm64
fetch_source
python3 scripts/privacy.py

release=$(cat VERSION)
[[ "$release" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
swift build -c release --arch arm64
bin=$(swift build -c release --arch arm64 --show-bin-path)
stage=$(mktemp -d "$cache/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/image/MacAppSplit.app"
mac="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$mac" "$resources/Licenses" "$resources/Source" "$PWD/dist"
install -m 755 "$bin/MacAppSplit" "$mac/MacAppSplit"
install -m 755 "$bin/macappsplit-session" "$mac/macappsplit-session"
# SwiftPM also embeds the build machine's toolchain and loader paths. Only the OS
# Swift libraries are needed. Drop development search paths before ad hoc signing.
for binary in "$mac/MacAppSplit" "$mac/macappsplit-session"; do
    otool -l "$binary" > "$stage/load-commands"
    awk '/cmd LC_RPATH/ {path=1; next} path && $1=="path" {
        sub(/^ *path /,""); sub(/ \(offset [0-9]+\)$/,""); print; path=0
    }' "$stage/load-commands" > "$stage/rpaths"
    while IFS= read -r path; do
        if [[ "$path" != /usr/lib/swift ]]; then
            install_name_tool -delete_rpath "$path" "$binary"
        fi
    done < "$stage/rpaths"
done
strings -a "$mac/macappsplit-session" > "$stage/helper-strings"
if grep -E '/(opt/homebrew|usr/local)/bin/tailscale|/Tailscale.app/Contents/MacOS/Tailscale|TAILSCALE_BE_CLI|/usr/bin/osascript|/bin/sh$' "$stage/helper-strings"; then
    echo "Unexpected desktop or shell code linked to the privileged helper" >&2
    exit 1
fi
for executable in "$mac/MacAppSplit" "$mac/macappsplit-session" "$engine"; do
    lipo "$executable" -verify_arch arm64
done
# This is a byte-for-byte copy, treated as a sealed resource by codesign.
install -m 644 "$engine" "$resources/sing-box"
cp LICENSE THIRD_PARTY_NOTICES.md Resources/licenses/*.txt "$resources/Licenses/"
install -m 644 "$source_archive" "$vendor_archive" docs/ENGINE.md scripts/deps.sh scripts/engine-sources.py "$resources/Source/"
cp docs/VERIFY.ru.md "$resources/"
ln -s /Applications "$stage/image/Applications"

icons="$stage/AppIcon.iconset"
mkdir -p "$icons"
for points in 16 32 128 256 512; do
    for scale in 1 2; do
        size=$((points * scale))
        suffix=""
        if [[ "$scale" == 2 ]]; then suffix='@2x'; fi
        name=$(printf 'icon_%sx%s%s.png' "$points" "$points" "$suffix")
        sips -z "$size" "$size" Resources/AppIcon.png --out "$icons/$name" >/dev/null
    done
done
iconutil -c icns -o "$resources/AppIcon.icns" "$icons"

codesign --force --sign - --timestamp=none --identifier io.github.flyingfiish.MacAppSplit.session \
    "$mac/macappsplit-session"
digest=$(shasum -a 256 "$mac/macappsplit-session" | cut -d ' ' -f 1)
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>MacAppSplit</string>
  <key>CFBundleDisplayName</key><string>MacAppSplit</string>
  <key>CFBundleIdentifier</key><string>io.github.flyingfiish.MacAppSplit</string>
  <key>CFBundleExecutable</key><string>MacAppSplit</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
  <key>CFBundleShortVersionString</key><string>$release</string>
  <key>CFBundleVersion</key><string>$release</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>MacAppSplitHelperSHA256</key><string>$digest</string>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
./scripts/verify-app.sh "$app"
cmp "$engine" "$resources/sing-box"
cmp "$source_archive" "$resources/Source/$(basename "$source_archive")"
cmp "$vendor_archive" "$resources/Source/$(basename "$vendor_archive")"

file="MacAppSplit-$release-arm64.dmg"
hdiutil create -quiet -ov -fs HFS+ -volname MacAppSplit -srcfolder "$stage/image" -format UDZO "$PWD/dist/$file"
hdiutil verify "$PWD/dist/$file"
cp LICENSE THIRD_PARTY_NOTICES.md docs/VERIFY.ru.md "$PWD/dist/"
(
    cd dist
    shasum -a 256 "$file" > "$file.sha256"
    shasum -a 256 -c "$file.sha256"
    cat "$file.sha256"
)

#!/bin/bash
# Compile a separate, test-only AppKit entry point. Production never sees the fixture.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]]
mkdir -p .build-tools/Preview
stage=$(mktemp -d "$PWD/.build-tools/preview.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
cp -R Package.swift Sources Tests "$stage/"
cp scripts/Preview.swift "$stage/Sources/MacAppSplit/MacAppSplitApp.swift"
cp Tests/MacAppSplitAppTests/Examples.swift "$stage/Sources/MacAppSplit/"
swift build --package-path "$stage" --product MacAppSplit -Xswiftc -DSTANDALONE_PREVIEW
bin=$(swift build --package-path "$stage" --show-bin-path)
app="$stage/MacAppSplitPreview.app"
mkdir -p "$app/Contents/MacOS"
install -m 755 "$bin/MacAppSplit" "$app/Contents/MacOS/MacAppSplitPreview"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>MacAppSplitPreview</string>
  <key>CFBundleIdentifier</key><string>io.github.flyingfiish.MacAppSplit.preview</string>
  <key>CFBundleExecutable</key><string>MacAppSplitPreview</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
</dict></plist>
PLIST
codesign --force --sign - --timestamp=none "$app"
export MACAPPSPLIT_PREVIEW_DIR="$PWD/.build-tools/Preview"
"$app/Contents/MacOS/MacAppSplitPreview" -AppleLanguages '(ru)' &
preview=$!
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    # Show only this fixture's main thread if it stalls on a hosted machine.
    for ((attempt=0; attempt<12; ++attempt)); do
        if ! kill -0 "$preview" 2>/dev/null; then break; fi
        sleep 1
    done
    if kill -0 "$preview" 2>/dev/null; then
        /usr/bin/sample "$preview" 1 5 -file "$stage/preview.txt" || true
        if [[ -f "$stage/preview.txt" ]]; then
            awk '/^Call graph:/ {active=1} /Thread_[0-9]+/ && ++threads > 1 {exit}
                 active {sub(/^[ +!:|]+/,""); print substr($0,1,230)}' "$stage/preview.txt" | tail -90
        fi
    fi
fi
wait "$preview"
for state in light dark blocked; do
    test -s "$MACAPPSPLIT_PREVIEW_DIR/MacAppSplit-$state.png"
done

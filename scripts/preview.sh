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
export MACAPPSPLIT_PREVIEW_DIR="$PWD/.build-tools/Preview"
"$bin/MacAppSplit" -AppleLanguages '(ru)' &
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
            sed -n '/^Call graph:/,/^Total number/p' "$stage/preview.txt" | sed -n '1,90p'
        fi
    fi
fi
wait "$preview"
for state in light dark blocked; do
    test -s "$MACAPPSPLIT_PREVIEW_DIR/MacAppSplit-$state.png"
done

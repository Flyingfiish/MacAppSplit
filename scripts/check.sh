#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/deps.sh

python3 scripts/privacy.py
python3 scripts/bootstrap.py "$cache"
/bin/sh -n "$cache/bootstrap.sh"
python3 scripts/test-bootstrap.py "$cache"
cc -Wall -Wextra -Werror -I Sources/LocalChannel/include Sources/LocalChannel/Channel.c \
    scripts/test-channel.c -o "$cache/test-channel"
"$cache/test-channel"
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)  fetch_engine darwin-arm64 ;;
    Darwin-x86_64) fetch_engine darwin-amd64 ;;
    Linux-x86_64)  fetch_engine linux-amd64 ;;
    *) echo "No pinned engine for this test host" >&2; exit 1 ;;
esac
export SING_BOX="$engine"
"$SING_BOX" version
if [[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true &&
      "${RUNNER_ENVIRONMENT:-}" == github-hosted && "${MACAPPSPLIT_SMOKE_SESSION:-}" == 1 ]]; then
    swift build --product macappsplit-session
    export MACAPPSPLIT_HOST_HELPER="$(swift build --show-bin-path)/macappsplit-session"
    fetch_engine darwin-arm64
    export MACAPPSPLIT_ARM_ENGINE="$engine"
fi
swift test
if [[ "$(uname -s)" == Darwin ]]; then
    # Compile the exact authorization AppleScript without executing it or asking for privileges.
    /usr/bin/osacompile -o "$cache/prompt.scpt" "$cache/prompt.applescript"
fi

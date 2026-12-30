#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/deps.sh
mkdir -p "$cache"

python3 scripts/privacy.py
python3 scripts/bootstrap.py "$cache"
/bin/sh -n "$cache/bootstrap.sh"
python3 scripts/test-bootstrap.py "$cache"
cc -Wall -Wextra -Werror -I Sources/LocalChannel/include Sources/LocalChannel/Channel.c \
    scripts/test-channel.c -o "$cache/test-channel"
"$cache/test-channel"
cc -Wall -Wextra -Werror -I Sources/LocalChannel/include scripts/test-channel-sleep.c -o "$cache/test-channel-sleep"
"$cache/test-channel-sleep"
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)  prepare_engine darwin-arm64 ;;
    Darwin-x86_64) prepare_engine darwin-amd64 ;;
    Linux-x86_64)  prepare_engine linux-amd64 ;;
    *) echo "No pinned engine for this test host" >&2; exit 1 ;;
esac
export SING_BOX="$engine"
export MACAPPSPLIT_LOOPBACK_FIXTURE="$cache/loopback-policy.json"
"$SING_BOX" version
swift test --skip 'testDisposableSession'
cc -Wall -Wextra -Werror scripts/loopback-client.c -o "$cache/loopback-client"
if [[ "$(uname -s)" == Linux && ! -d /sys/module/inet_diag ]]; then
    python3 scripts/test-routing.py "$cache/loopback-client" "$MACAPPSPLIT_LOOPBACK_FIXTURE" --fallback-only
else
    python3 scripts/test-routing.py "$cache/loopback-client" "$MACAPPSPLIT_LOOPBACK_FIXTURE"
fi
if [[ "$(uname -s)" == Darwin ]]; then
    # Compile the exact authorization AppleScript without executing it or asking for privileges.
    /usr/bin/osacompile -o "$cache/prompt.scpt" "$cache/prompt.applescript"
fi

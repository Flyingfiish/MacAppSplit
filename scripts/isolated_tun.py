"""Manual, disposable macOS CI only. No default, external, tailnet or DNS routes."""
from contextlib import contextmanager
import hashlib
import json
import os
import re
import subprocess
import sys
import time

# The pipe only controls lifetime. Closing it unwinds the test even if the Python client exits.
RUN = r"""
umask 077
cd /private/var/run
work=$(/usr/bin/mktemp -d /private/var/run/MacAppSplitTest.XXXXXXXX)
child=
cleanup() {
    if [ -n "$child" ]; then
        /bin/kill -TERM "$child" 2>/dev/null || true
        wait "$child" || true
    fi
    /bin/rm -f "$work/engine" "$work/config.json"
    /bin/rmdir "$work"
}
trap cleanup EXIT
/bin/cp -X "$1" "$work/engine"
/bin/cp -X "$2" "$work/config.json"
test "$(/usr/bin/shasum -a 256 "$work/engine" | /usr/bin/cut -d ' ' -f 1)" = "$3"
test "$(/usr/bin/shasum -a 256 "$work/config.json" | /usr/bin/cut -d ' ' -f 1)" = "$4"
/bin/chmod 700 "$work/engine"
"$work/engine" run -D "$work" -c "$work/config.json" </dev/null &
child=$!
read -r end || true
"""


def route(address):
    text = subprocess.check_output(["/sbin/route", "-n", "get", address], text=True, timeout=4)
    return dict(re.findall(r"^\s*(destination|interface):\s+(\S+)", text, re.M))


@contextmanager
def isolated_tunnel(data, directory, after_wake):
    required = {
        "GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted",
        "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_REF": "refs/heads/main",
        "MACAPPSPLIT_SMOKE_TUN": "1",
    }
    if sys.platform != "darwin" or any(os.getenv(k) != v for k, v in required.items()):
        raise RuntimeError("The isolated tunnel test is limited to a manually requested hosted macOS job")
    before = route("default")
    local, peer = (("198.18.221.5", "198.18.221.6") if after_wake
                   else ("198.18.221.1", "198.18.221.2"))
    original = route(peer)
    if original.get("destination") != "default" or "interface" not in before:
        raise RuntimeError("The benchmark subnet is already in use")
    # Only the point-to-point /30 itself. Darwin's address setup creates its connected route.
    data["inbounds"] = [dict(type="tun", tag="tun-in", stack="gvisor", address=[local + "/30"],
                             mtu=1400, dns_mode="disabled", auto_route=False, strict_route=False)]
    for output in data["outbounds"]:
        if output != {"type": "direct", "tag": output["tag"], "bind_interface": "lo0"}:
            raise RuntimeError("A test destination is not bound to loopback")
    for rule in data["route"]["rules"]:
        if rule.get("action") == "route" and rule.get("override_address") != "127.0.0.1":
            raise RuntimeError("Test rule is not local")
    config = directory / "tun.json"
    config.write_text(json.dumps(data))
    engine = os.environ["SING_BOX"]
    digest = os.environ["MACAPPSPLIT_TEST_ENGINE_SHA"]
    subprocess.run([engine, "check", "-c", str(config)], check=True, timeout=8)
    command = ["/usr/bin/sudo", "-n", "/usr/bin/env", "-i", "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
               "/bin/sh", "-eu", "-c", RUN, "MacAppSplit-CI", engine, str(config), digest,
               hashlib.sha256(config.read_bytes()).hexdigest()]
    host = subprocess.Popen(command, stdin=subprocess.PIPE)
    try:
        for _ in range(60):
            if host.poll() is not None:
                raise RuntimeError("Isolated test helper exited")
            interface = route(peer).get("interface", "")
            if re.fullmatch(r"utun[0-9]+", interface):
                info = subprocess.check_output(["/sbin/ifconfig", interface], text=True, timeout=4)
                if f"inet {local} " in info:
                    break
            time.sleep(0.1)
        else:
            raise RuntimeError("Missing isolated test interface")
        if route("default") != before:
            raise RuntimeError("Unexpected change to default route")
        yield interface
    finally:
        host.stdin.close()
        if host.wait(timeout=12) != 0:
            raise RuntimeError("Isolated test host failed")
    if route("default") != before or route(peer) != original:
        raise RuntimeError("Routes did not return to their initial state")
    print("Isolated tunnel removed and default interface unchanged")

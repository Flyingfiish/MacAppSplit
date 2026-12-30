"""Run the built policy through the pinned engine with two loopback-only test destinations."""
import contextlib
import json
import os
from pathlib import Path
import re
import shutil
import socket
import socketserver
import subprocess
import sys
import tempfile
import threading
import time

HOST = "127.0.0.1"
APP = "Browse (Test)+.app"


class Reply(socketserver.BaseRequestHandler):
    def handle(self):
        if isinstance(self.request, tuple):
            body, sock = self.request
            if body == b"route":
                sock.sendto(self.server.reply, self.client_address)
        else:
            if self.request.recv(5) == b"route":
                self.request.sendall(self.server.reply)


def destination(stack, name):
    tcp = stack.enter_context(socketserver.TCPServer((HOST, 0), Reply))
    udp = stack.enter_context(socketserver.UDPServer(tcp.server_address, Reply))
    for server in (tcp, udp):
        server.reply = name.encode()
        threading.Thread(target=server.serve_forever, args=(0.05,), daemon=True).start()
        stack.callback(server.shutdown)
    return tcp.server_address[1]


def fixture(config, folder, direct, exit_node, port):
    # Keep the actual process, UID, IPv4/IPv6, action and priority matchers.
    # Only the synthetic bundle's parent directory and the two network transports change.
    route = config["route"]
    if route["final"] != "exit":
        raise RuntimeError("Unexpected default route")
    for rule in route["rules"]:
        if rule.get("outbound") == "physical":
            rule.update(override_address=HOST, override_port=direct)
        if "user_id" in rule:
            rule["process_path_regex"] = [
                p.replace("^/Applications/", "^" + re.escape(str(folder)) + "/")
                for p in rule["process_path_regex"]
            ]
    route["rules"].append(dict(inbound=["tun-in"], action="route", outbound=route["final"],
                               override_address=HOST, override_port=exit_node))
    config["inbounds"] = [dict(type="direct", tag="tun-in", listen=HOST, listen_port=port)]
    for outbound in config["outbounds"]:
        outbound["bind_interface"] = "lo0" if sys.platform == "darwin" else "lo"
    if set(config) != {"log", "inbounds", "outbounds", "route"}:
        raise RuntimeError("Unexpected policy fields")
    return config


def check_clients(work, client, listen, other_user, *interfaces):
    transport = "TUN" if interfaces else "Loopback"
    direct = "exit" if other_user else "physical"
    for bundle, expected in [(APP, direct), (APP + "/Contents/Helpers/Renderer.app", direct),
                             (APP + ".old", "exit"), ("Other.app", "exit")]:
        path = work / bundle / "Contents" / "MacOS" / "TestClient"
        path.parent.mkdir(parents=True, exist_ok=True)
        if not path.exists():
            shutil.copy(client, path)
        for protocol in ("tcp", "udp"):
            actual = subprocess.run([str(path), protocol, str(listen), *interfaces], capture_output=True,
                                    text=True, timeout=6)
            if actual.returncode != 0 or actual.stdout.strip() != expected:
                raise RuntimeError(f"{bundle} {protocol}: expected {expected}, got "
                                   f"{actual.stdout.strip()!r} (status {actual.returncode})")
            print(f"{transport} {protocol}: {bundle} -> {expected}")


def run_test(work, client, policy, other_user, tun):
    with contextlib.ExitStack() as stack:
        physical = destination(stack, "physical")
        tunnel = destination(stack, "exit")
        with socket.socket() as reserve:
            reserve.bind((HOST, 0))
            listen = reserve.getsockname()[1]
        data = fixture(json.loads(policy.read_text()), work, physical, tunnel, listen)
        if tun:
            from isolated_tun import isolated_tunnel
            # Simulate the worker and TUN replacement while keeping the clients and
            # destination servers alive. No power events or global routes on the runner.
            for phase in ("initial", "rebuilt"):
                print(f"Testing {phase} worker and isolated tunnel", flush=True)
                with isolated_tunnel(data, work, phase == "rebuilt") as interface:
                    check_clients(work, client, listen, other_user, interface, phase)
            return
        if other_user:
            for rule in data["route"]["rules"]:
                if "user_id" in rule:
                    rule["user_id"] = [os.getuid() + 1]
        config = work / "loopback.json"
        config.write_text(json.dumps(data))
        command = [os.environ["SING_BOX"], "run", "-c", str(config)]
        engine = subprocess.Popen(command, cwd=work, stdin=subprocess.DEVNULL)
        try:
            for _ in range(80):
                if engine.poll() is not None:
                    raise RuntimeError("Loopback engine did not start")
                with socket.socket() as ready:
                    if ready.connect_ex((HOST, listen)) == 0:
                        break
                time.sleep(0.05)
            else:
                raise RuntimeError("No loopback listener")
            check_clients(work, client, listen, other_user)
        finally:
            engine.terminate()
            try:
                engine.wait(timeout=5)
            except subprocess.TimeoutExpired:
                engine.kill()
                engine.wait()


# Some Linux development containers lack socket diagnostics entirely. The macOS target always
# exercises positive app attribution, including nested helpers. Every host checks the UID fallback.
tun = "--isolated-tun" in sys.argv[3:]
modes = [False] if tun else [False, True]
if sys.platform == "linux" and "--fallback-only" in sys.argv[3:]:
    print("Linux without inet_diag: testing fallback only. Positive attribution runs on macOS.")
    modes = [True]
for other_user in modes:
    print("Checking different UID" if other_user else "Checking session UID", flush=True)
    with tempfile.TemporaryDirectory(prefix="MacAppSplit-") as root:
        run_test(Path(root).resolve(), Path(sys.argv[1]).resolve(), Path(sys.argv[2]), other_user, tun)

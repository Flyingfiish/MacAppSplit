"""Exercise the actual bootstrap with an inert fixture in a private, unprivileged directory."""
from pathlib import Path
import hashlib
import os
import subprocess
import sys
import tempfile
import time

if os.geteuid() == 0:
    raise SystemExit("Run this smoke test as a regular user")
script = (Path(sys.argv[1]) / "bootstrap.sh").read_text()
if script.count("/private/var/run") != 2:
    raise SystemExit("Review the session directory checks")
with tempfile.TemporaryDirectory(prefix="MacAppSplit-") as directory:
    work = Path(directory).resolve()
    # Do not let any part of the test execute against system directories.
    fixture = script.replace("/private/var/run", str(work))
    source = work / "Example 'app' $1"
    result = work / "ok"
    source.write_text("""#!/bin/sh
set -eu
test "$#" -eq 4
test "$1" = --session
test "$3" = 501
test "$4" = 777
test "$(id -u)" != 0
test "$(umask)" = 0077 || test "$(umask)" = 077
printf '%s' "$2" > ok
""")
    digest = hashlib.sha256(source.read_bytes()).hexdigest()

    def launch(expected):
        return subprocess.run(
            ["/bin/sh", "-eu", "-c", fixture, "MacAppSplit", str(source), expected,
             "test path with spaces", "501", "777"],
            check=False, timeout=5,
        )

    if launch("0" * 64).returncode == 0 or result.exists() or list(work.glob("MacAppSplit.*")):
        raise SystemExit("Invalid helper was accepted or not cleaned up")
    launch(digest).check_returncode()
    for _ in range(100):
        if result.exists() and result.read_text() == "test path with spaces":
            break
        time.sleep(0.02)
    else:
        raise SystemExit("The inert helper did not receive intact arguments")
    children = list(work.glob("MacAppSplit.*/session"))
    if len(children) != 1 or children[0].stat().st_mode & 0o777 != 0o700:
        raise SystemExit("Incorrect helper permissions")
    if children[0].parent.stat().st_mode & 0o777 != 0o700:
        raise SystemExit("Incorrect directory permissions")
print("Session copy, digest rejection, permissions and arguments passed")

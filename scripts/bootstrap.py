"""Extract the two fixed source literals for syntax validation. No privileged execution."""
from pathlib import Path
import re
import sys
import textwrap

source = Path("Sources/MacAppSplit/SessionClient.swift").read_text()
for symbol, filename in [("appleScript", "prompt.applescript"), ("bootstrap", "bootstrap.sh")]:
    match = re.search(r'static let ' + symbol + r' = #?"""\n(.*?)\n    """#?', source, re.S)
    if not match:
        raise SystemExit("Missing authorization source " + symbol)
    (Path(sys.argv[1]) / filename).write_text(textwrap.dedent(match.group(1)) + "\n")

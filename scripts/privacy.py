"""Regression guard for features intentionally left out of the fork. Also inspect policy tests."""
from pathlib import Path
import re
import sys

forbidden = {
    "outbound service URL": r"(?:https?|wss?|ftp)://",
    "HTTP or browser client": r"\b(?:URLSession|URLRequest|NSURLConnection|WKWebView|NWConnection|CFHTTPMessage)\b",
    "external resolver or control API": r'"(?:dns|experimental|clash_api|external_controller|urltest|rule_set|endpoints|ntp)"\s*:',
    "persistent privileged service": r"(?:/etc/sudoers|/Library/LaunchDaemons|SMJobBless|SMAppService|launchctl)",
    "background updater or telemetry": r"\b(?:SentrySDK|Sparkle|SUUpdater|AppCenter|TelemetryDeck|appcast\.json)\b",
    "traffic history": r"(?:core\.log|stats\.json|journal/|\.jsonl|\.pcap)",
    "IP control socket": r"\bsocket\s*\(\s*(?:PF|AF)_INET6?",
    "synchronous Icon Services request": r"\bNSWorkspace\.shared\.icon\(",
}
errors = []
for path in sorted(Path("Sources").rglob("*")):
    if path.suffix not in (".swift", ".c", ".h"):
        continue
    for number, line in enumerate(path.read_text().splitlines(), 1):
        for name, rule in forbidden.items():
            if re.search(rule, line, re.I):
                errors.append(f"{path}:{number} unexpected {name}")
policy = Path("Sources/MacAppSplitCore/ConfigBuilder.swift").read_text()
for required in ['"dns_mode": "disabled"', '"log": ["disabled": true]', '"find_process": true',
                 '"bind_interface"', '"process_path_regex"', '"user_id"', '"action": "reject"']:
    if required not in policy:
        errors.append("Missing policy guard " + required)
if errors:
    sys.exit("\n".join(errors))
print("Source privacy checks passed")

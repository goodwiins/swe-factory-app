"""PostToolUse check: after an edit to Sources/probe.py, compile it with the
system Python that remote Macs run. A syntax error exits 2 so Claude sees it."""
import json
import sys

try:
    path = (json.load(sys.stdin).get("tool_input") or {}).get("file_path") or ""
except ValueError:
    sys.exit(0)
if not path.endswith("Sources/probe.py"):
    sys.exit(0)
try:
    with open(path, encoding="utf-8") as source:
        compile(source.read(), path, "exec")
except SyntaxError as error:
    print(f"probe.py does not compile with {sys.executable} "
          f"(Python {sys.version.split()[0]}): {error}", file=sys.stderr)
    sys.exit(2)

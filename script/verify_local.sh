#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d "${TMPDIR:-/tmp}/aspectary-verify.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
if [[ "${1:-}" == "--installed" ]]; then
  shift
  app="$HOME/Applications/Aspectary.app"
else
  ./script/build_and_run.sh --build-only
  app="$PWD/dist/Aspectary.app"
fi
codesign --verify --strict "$app"
ASPECTARY_FIXTURE_PATH="$stage/TV_21x9_Test.png" swift test
python3 - "$app" "$stage/TV_21x9_Test.png" "$@" <<'PY'
import json
import subprocess
import sys
from pathlib import Path

app = Path(sys.argv[1])
fixture = Path(sys.argv[2])
photos = [Path(path) for path in sys.argv[3:]]
binary = app / "Contents/MacOS/Aspectary"
calls = [
    {"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-11-25"}},
    {"method": "notifications/initialized"},
    {"id": 2, "method": "tools/list"},
    {"id": 3, "method": "tools/call", "params": {"name": "aspectary_status"}},
]
for identifier, path in enumerate([fixture] + photos, 4):
    width, height = (1920, 823) if identifier == 4 else (3840, 2160)
    calls.append({
        "id": identifier, "method": "tools/call",
        "params": {"name": "aspectary_measure_photo", "arguments": {
            "path": str(path.resolve()), "width": width, "height": height,
            "allow_straight_on_estimate": True,
        }},
    })
payload = "".join(json.dumps(dict(jsonrpc="2.0", **call)) + "\n" for call in calls)
response = subprocess.run(
    ["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)",
     str(binary), "--mcp"],
    input=payload, capture_output=True, text=True, check=True, timeout=45,
)
replies = {row["id"]: row["result"] for row in map(json.loads, response.stdout.splitlines())}
assert {item["name"] for item in replies[2]["tools"]} == {"aspectary_status", "aspectary_measure_photo"}
status = replies[3]["structuredContent"]
assert status["offline"] is True and status["screen_capture"] is False
reference = replies[4]["structuredContent"]
assert abs(reference["measurement"]["stretch"] - 1.25) < 0.018
assert abs(reference["measurement"]["left"] - 0.08) < 0.012
assert abs(reference["measurement"]["top"] - 0.05) < 0.012
print("Signed bundle and network-denied MCP passed.")
print("Known 21:9 fixture:", json.dumps(reference, sort_keys=True))
for index in range(len(photos)):
    result = replies[5+index]["structuredContent"]
    print(f"Photo {index+1}:", json.dumps(result, sort_keys=True))
PY

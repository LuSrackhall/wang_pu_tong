#!/usr/bin/env bash
# 按 edge 号口径校验五条版本解析路径与全部构件物版本号的一致性。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$root" <<'PY'
import pathlib
import re
import subprocess
import sys

root = pathlib.Path(sys.argv[1])
failed = False


def fail(message):
    global failed
    failed = True
    print("FAIL: " + message, file=sys.stderr)


def ok(message):
    print("OK: " + message)


helper = root / "tools/release/edge-version.sh"
if not helper.is_file():
    fail("tools/release/edge-version.sh is missing")
else:
    head = subprocess.check_output(["git", "-C", str(root), "rev-parse", "HEAD"], text=True).strip()
    value = subprocess.check_output(["bash", str(helper), head], text=True).strip()
    if re.fullmatch(r"edge-[0-9]{8}-[0-9]{4}-" + re.escape(head[:7]), value):
        ok("edge-version.sh: %s -> %s" % (head[:7], value))
    else:
        fail("edge-version.sh returned unexpected value %r" % value)

workflows = ["edge.yml", "build-apple.yml", "build-harmony.yml", "build-windows.yml", "ci.yml"]
for name in workflows:
    text = (root / ".github/workflows" / name).read_text(encoding="utf-8")
    if "tools/release/edge-version.sh" not in text:
        fail("%s does not call tools/release/edge-version.sh" % name)
        continue
    if "(?:\\+[0-9]+)?" in text or "^version:\\s*([0-9]+\\.[0-9]+\\.[0-9]+)" in text:
        fail("%s still contains the old pubspec version regex" % name)
        continue
    ok("%s uses the edge version helper" % name)

artifact_checks = [
    (".github/workflows/build-windows.yml", "wangputong-windows-x64-portable-$version.zip"),
    (".github/workflows/build-windows.yml", "wangputong-setup-$version-x64.exe"),
    (".github/workflows/build-windows.yml", "BUILD-INFO-windows.txt"),
    (".github/workflows/edge.yml", "BUILD-INFO.txt"),
]
for rel, needle in artifact_checks:
    text = (root / rel).read_text(encoding="utf-8")
    if needle not in text:
        fail("%s is missing %s" % (rel, needle))
    else:
        ok("%s contains %s" % (rel, needle))

if failed:
    raise SystemExit(1)

print("OK: app version parse checks passed")
PY

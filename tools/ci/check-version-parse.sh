#!/usr/bin/env bash
# 静态断言五条版本解析路径都能解析带 +N 构建号的完整版本串。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$root" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
targets = [
    (".github/workflows/edge.yml", "python"),
    (".github/workflows/build-apple.yml", "python"),
    (".github/workflows/build-harmony.yml", "python"),
    (".github/workflows/build-windows.yml", "powershell"),
    (".github/workflows/ci.yml", "powershell"),
]
full_sample = "name: sample\nversion: 0.1.0+1\n"
plain_sample = "name: sample\nversion: 1.2.3\n"
failed = False


def fail(message):
    global failed
    failed = True
    print("FAIL: " + message, file=sys.stderr)


def extract_patterns(text, kind):
    if kind == "python":
        patterns = re.findall(r're\.search\(r"([^"]+)"', text)
    else:
        patterns = re.findall(r"-Pattern '([^']+)'", text)
    return [p for p in patterns if "version" in p and "[0-9]" in p]


def first_group(pattern, text):
    match = re.search(pattern, text, re.MULTILINE)
    return match.group(1) if match else None


patterns = []
for rel, kind in targets:
    path = root / rel
    if not path.is_file():
        fail("%s not found" % rel)
        continue
    candidates = extract_patterns(path.read_text(encoding="utf-8"), kind)
    if len(candidates) != 1:
        fail("%s: expected 1 version-parse regex, got %d" % (rel, len(candidates)))
        continue
    pattern = candidates[0]
    patterns.append(pattern)

    result = first_group(pattern, full_sample)
    if result == "0.1.0+1":
        print("OK: %s version: 0.1.0+1 -> %s" % (rel, result))
    else:
        fail("%s: version: 0.1.0+1 parsed as %r" % (rel, result))

    plain = first_group(pattern, plain_sample)
    if plain == "1.2.3":
        print("OK: %s version: 1.2.3 -> %s" % (rel, plain))
    else:
        fail("%s: version: 1.2.3 parsed as %r" % (rel, plain))

    old_pattern = pattern.replace("(?:\\+[0-9]+)?", "")
    old_result = first_group(old_pattern, full_sample)
    if old_result is not None and old_result != "0.1.0+1":
        print("OK: %s old-regex counterexample -> %s != 0.1.0+1" % (rel, old_result))
    else:
        fail("%s: old-regex counterexample did not fail: %r" % (rel, old_result))

if len(set(patterns)) > 1:
    fail("version parse regex differs across workflows: %r" % (sorted(set(patterns)),))

if failed:
    raise SystemExit(1)

print("OK: app version parse checks passed")
PY

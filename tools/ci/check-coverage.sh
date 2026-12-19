#!/usr/bin/env bash
# 校验 ledger_core 覆盖率报告达到 implementation-plan §Testing 的覆盖率门槛：
#   - packages/ledger_core 行覆盖率 ≥85%
#   - 核心同步/投影模块（lib/src/sync、lib/src/projections）分支覆盖率 ≥75%
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 <ledger_core.lcov>" >&2
  exit 2
fi

python3 - "$1" <<'PY'
import pathlib
import sys

LINE_THRESHOLD = 85
BRANCH_THRESHOLD = 75

report = pathlib.Path(sys.argv[1])
if not report.is_file():
    print("FAIL: 覆盖率报告不存在：%s" % report, file=sys.stderr)
    raise SystemExit(1)


def norm(path):
    return "/" + path.replace("\\", "/").lstrip("/")


files = {}
current = None
for raw in report.read_text(encoding="utf-8").splitlines():
    line = raw.strip()
    if line.startswith("SF:"):
        current = norm(line[3:])
        files.setdefault(current, {"line_total": 0, "line_hit": 0, "branch_total": 0, "branch_hit": 0})
    elif line.startswith("DA:") and current is not None:
        fields = line[3:].split(",")
        files[current]["line_total"] += 1
        if int(fields[1]) > 0:
            files[current]["line_hit"] += 1
    elif line.startswith("BRDA:") and current is not None:
        fields = line[5:].split(",")
        files[current]["branch_total"] += 1
        taken = fields[3] if len(fields) > 3 else "-"
        if taken not in ("-", "") and int(taken) > 0:
            files[current]["branch_hit"] += 1

ledger = {k: v for k, v in files.items() if "/packages/ledger_core/lib/" in k}
core = {k: v for k, v in ledger.items() if "/lib/src/sync/" in k or "/lib/src/projections/" in k}

line_total = sum(v["line_total"] for v in ledger.values())
line_hit = sum(v["line_hit"] for v in ledger.values())
branch_total = sum(v["branch_total"] for v in core.values())
branch_hit = sum(v["branch_hit"] for v in core.values())

if line_total == 0:
    print("FAIL: 覆盖率报告中找不到 packages/ledger_core/lib 的源码记录", file=sys.stderr)
    raise SystemExit(1)
if branch_total == 0:
    print("FAIL: 覆盖率报告中找不到核心同步/投影模块的分支记录", file=sys.stderr)
    raise SystemExit(1)

line_pct = 100.0 * line_hit / line_total
branch_pct = 100.0 * branch_hit / branch_total
line_ok = line_hit * 100 >= LINE_THRESHOLD * line_total
branch_ok = branch_hit * 100 >= BRANCH_THRESHOLD * branch_total

print("ledger_core 行覆盖率: %d/%d = %.2f%% (门槛 ≥%d%%) %s" % (line_hit, line_total, line_pct, LINE_THRESHOLD, "PASS" if line_ok else "FAIL"))
print("核心同步/投影模块分支覆盖率: %d/%d = %.2f%% (门槛 ≥%d%%) %s" % (branch_hit, branch_total, branch_pct, BRANCH_THRESHOLD, "PASS" if branch_ok else "FAIL"))

if not (line_ok and branch_ok):
    raise SystemExit(1)
PY

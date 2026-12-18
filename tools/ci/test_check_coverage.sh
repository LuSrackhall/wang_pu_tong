#!/usr/bin/env bash
# 用固定 LCOV 夹具断言 tools/ci/check-coverage.sh 的阈值判定与文件过滤。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
script="$root/tools/ci/check-coverage.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

cat > "$tmp/pass.lcov" <<'LCOV'
SF:packages/ledger_core/lib/src/sync/sync_client.dart
DA:1,1
DA:2,1
DA:3,1
DA:4,1
DA:5,1
BRDA:1,0,0,1
BRDA:1,0,1,1
BRDA:2,0,0,1
BRDA:2,0,1,1
end_of_record
SF:packages/ledger_core/lib/src/projections/sales_projection.dart
DA:1,1
DA:2,1
DA:3,1
DA:4,1
DA:5,1
BRDA:1,0,0,1
BRDA:1,0,1,0
end_of_record
LCOV

if ! bash "$script" "$tmp/pass.lcov" > "$tmp/out" 2>&1; then
  cat "$tmp/out"
  fail "expected passing fixture to pass"
fi
grep -q 'PASS' "$tmp/out" || fail "passing fixture should report PASS"

cat > "$tmp/line-fail.lcov" <<'LCOV'
SF:packages/ledger_core/lib/src/sync/sync_client.dart
DA:1,1
DA:2,1
DA:3,1
DA:4,1
DA:5,1
BRDA:1,0,0,1
BRDA:1,0,1,1
BRDA:2,0,0,1
BRDA:2,0,1,1
end_of_record
LCOV

# 追加 90 条未覆盖行，把该文件行覆盖率压到 5/95 ≈ 5.26%。
{
  echo 'SF:packages/ledger_core/lib/src/projections/sales_projection.dart'
  for i in $(seq 1 90); do echo "DA:$i,0"; done
  echo 'end_of_record'
} >> "$tmp/line-fail.lcov"

if bash "$script" "$tmp/line-fail.lcov" > "$tmp/out" 2>&1; then
  cat "$tmp/out"
  fail "expected line coverage below 85% to fail"
fi
grep -q 'FAIL' "$tmp/out" || fail "line-fail fixture should report FAIL"

cat > "$tmp/branch-fail.lcov" <<'LCOV'
SF:packages/ledger_core/lib/src/sync/sync_client.dart
DA:1,1
DA:2,1
DA:3,1
DA:4,1
DA:5,1
BRDA:1,0,0,1
BRDA:1,0,1,0
BRDA:2,0,0,0
BRDA:2,0,1,0
end_of_record
LCOV

if bash "$script" "$tmp/branch-fail.lcov" > "$tmp/out" 2>&1; then
  cat "$tmp/out"
  fail "expected core branch coverage below 75% to fail"
fi
grep -q 'FAIL' "$tmp/out" || fail "branch-fail fixture should report FAIL"

# 阈值是闭区间：行 85%（17/20）与分支 75%（3/4）应通过。
{
  echo 'SF:packages/ledger_core/lib/src/projections/sales_projection.dart'
  for i in $(seq 1 17); do echo "DA:$i,1"; done
  for i in $(seq 18 20); do echo "DA:$i,0"; done
  echo 'BRDA:1,0,0,1'
  echo 'BRDA:1,0,1,1'
  echo 'BRDA:1,0,2,1'
  echo 'BRDA:1,0,3,0'
  echo 'end_of_record'
} > "$tmp/boundary.lcov"

if ! bash "$script" "$tmp/boundary.lcov" > "$tmp/out" 2>&1; then
  cat "$tmp/out"
  fail "boundary fixture at exactly 85%/75% should pass"
fi

# ledger_core 之外的文件不参与统计。
cat >> "$tmp/boundary.lcov" <<'LCOV'
SF:apps/pos_app/lib/main.dart
DA:1,0
DA:2,0
end_of_record
LCOV

if ! bash "$script" "$tmp/boundary.lcov" > "$tmp/out" 2>&1; then
  cat "$tmp/out"
  fail "files outside ledger_core must be ignored"
fi

if bash "$script" "$tmp/does-not-exist.lcov" > "$tmp/out" 2>&1; then
  fail "missing report should fail"
fi

echo "OK: check-coverage.sh threshold checks passed"

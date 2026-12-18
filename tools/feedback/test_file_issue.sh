#!/usr/bin/env bash
# 使用固定夹具断言 file_issue.sh 的标题、标签与联系方式脱敏行为。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
script="$root/tools/feedback/file_issue.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

cat > "$tmp/feedback.md" <<'FIXTURE'
---
feedback_id: WPT-FB-20261213-ABC123
feedback_kind: issue
created_at: 2026-12-13T09:00:00Z
app_version: 1.2.3
platform: windows
---

# 旺铺通意见反馈

## 反馈内容

- 反馈编号：WPT-FB-20261213-ABC123
- 类型：问题
- 描述：结账打印无响应，请尽快修复
- 联系方式：13800001111（微信同号）

## 图片附件

（无附件）

## 诊断信息

未包含诊断信息。
FIXTURE

output="$(bash "$script" --dry-run --repo example-org/wang_pu_tong "$tmp/feedback.md")"

grep -qx 'REPO: example-org/wang_pu_tong' <<<"$output" || fail "repo override missing"
grep -qx 'TITLE: \[反馈\] WPT-FB-20261213-ABC123 结账打印无响应，请尽快修复' <<<"$output" || fail "title mismatch"
grep -qx 'LABELS: source:user-feedback｜用户反馈来源,needs-triage｜待分诊' <<<"$output" || fail "labels mismatch"
grep -q '^BODY:$' <<<"$output" || fail "body header missing"
grep -q '反馈编号：WPT-FB-20261213-ABC123' <<<"$output" || fail "body missing feedback id"

if grep -q '联系方式' <<<"$output"; then
  fail "dry-run output still contains contact label"
fi
if grep -q '13800001111' <<<"$output"; then
  fail "dry-run output still contains contact value"
fi

cat > "$tmp/invalid.md" <<'FIXTURE'
---
feedback_kind: issue
---

# 旺铺通意见反馈
FIXTURE

if bash "$script" --dry-run "$tmp/invalid.md" >/dev/null 2>&1; then
  fail "missing feedback_id should fail"
fi

echo "OK: file_issue.sh dry-run checks passed"

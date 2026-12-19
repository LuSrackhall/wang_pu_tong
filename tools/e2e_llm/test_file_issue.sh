#!/usr/bin/env bash
# 用固定夹具断言 tools/e2e_llm/file_issue.dart 的 --dry-run 输出。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
script="$root/tools/e2e_llm/file_issue.dart"
run_e2e="$root/tools/e2e_llm/run_e2e.dart"
dart_bin="${DART:-dart}"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

cat > "$tmp/report.json" <<'FIXTURE'
{
  "schema": "e2e.llm-report.v1",
  "goal": "新店开张：从首次启动到第一笔收银",
  "outcome": "agent_finished",
  "steps_used": 12,
  "model": "test-model",
  "started_at": "2026-01-01T00:00:00Z",
  "ended_at": "2026-01-01T00:10:00Z",
  "summary": "走通主流程",
  "suggested_paths": [
    {
      "title": "补一条关班后购物车为空的断言",
      "why": "关班不清购物车",
      "steps": "开班→加购→关班",
      "repro": "shift_bar.dart:117"
    },
    {
      "title": "",
      "why": "空标题兜底",
      "steps": "空标题步骤",
      "repro": "空标题复现"
    }
  ],
  "obsolete_cases": [
    {
      "title": "过期应删的旧用例",
      "why": "旧流程已删",
      "steps": "旧步骤",
      "repro": "旧复现"
    }
  ],
  "gaps": [
    {
      "title": "组播信标 SocketException",
      "why": "日志噪音",
      "steps": "启动应用",
      "repro": "mdns_peer_discovery_service.dart:117"
    },
    {
      "title": "结账页缺少折扣标签",
      "why": "看不到折扣",
      "steps": "商品→结账",
      "repro": "checkout_page.dart:1"
    }
  ],
  "unverified": ["摄像头真扫码不作为 E2E 的验收项"]
}
FIXTURE

cat > "$tmp/run-meta.json" <<'FIXTURE'
{
  "run_id": "123456",
  "sha": "abcdef1234567890",
  "model": "test-model",
  "agent_cli": "claude",
  "goal": "新店开张：从首次启动到第一笔收银",
  "started_at": "2026-01-01T00:00:00Z",
  "ended_at": "2026-01-01T00:10:00Z",
  "steps_used": 12,
  "outcome": "agent_finished",
  "device": "Windows"
}
FIXTURE

# run_e2e.dart 的 3 处 writeRunMeta 都写入归一后的 device 字段。
[ "$(grep -cF "'device': config.device == 'windows' ? 'Windows' : 'Android'," "$run_e2e" || true)" = "3" ] \
  || fail "run_e2e writeRunMeta device field count != 3"

out="$(cd "$root" && "$dart_bin" run "$script" "$tmp/report.json" --dry-run --run-url https://github.com/example-org/wang_pu_tong/actions/runs/123456 --repo example-org/wang_pu_tong)"

# 条数 = 三数组条目数之和（2 + 1 + 2 = 5）。
[ "$(grep -c '^=== ISSUE ' <<<"$out" || true)" = "5" ] || fail "issue block count != 5"
[ "$(grep -c '^TITLE: ' <<<"$out" || true)" = "5" ] || fail "title count != 5"
[ "$(grep -c '^LABELS: ' <<<"$out" || true)" = "5" ] || fail "labels count != 5"

# 每个标题都以 [LLM 用户视角] 开头。
if grep '^TITLE: ' <<<"$out" | grep -v '^TITLE: \[LLM 用户视角\] ' >/dev/null; then
  fail "title prefix mismatch"
fi
grep -qF 'TITLE: [LLM 用户视角] 未命名条目' <<<"$out" || fail "empty title fallback missing"

# 两个标签全名。
[ "$(grep -c '^LABELS: source:llm-user-perspective｜LLM 用户视角来源,needs-triage｜待分诊$' <<<"$out" || true)" = "5" ] \
  || fail "labels mismatch"

# 六要素齐全：发现类型 / run 链接 / 场景卡/平台 / 现象 / 步骤 / 复现 / 证据。
[ "$(grep -c '^- 发现类型：' <<<"$out" || true)" = "5" ] || fail "发现类型 missing"
[ "$(grep -c '^## 现象$' <<<"$out" || true)" = "5" ] || fail "现象 missing"
[ "$(grep -c '^## 步骤$' <<<"$out" || true)" = "5" ] || fail "步骤 missing"
[ "$(grep -c '^## 复现$' <<<"$out" || true)" = "5" ] || fail "复现 missing"
[ "$(grep -c '^## 证据$' <<<"$out" || true)" = "5" ] || fail "证据 missing"
[ "$(grep -c '^- run 链接：' <<<"$out" || true)" -ge 5 ] || fail "run 链接 missing"
[ "$(grep -c '^- 场景卡/平台：' <<<"$out" || true)" = "5" ] || fail "场景卡/平台 missing"
grep -qF -- '- 场景卡/平台：新店开张：从首次启动到第一笔收银 / Windows' <<<"$out" \
  || fail "默认场景卡/平台 mismatch"
grep -q '^- 发现类型：建议固化的路径$' <<<"$out" || fail "建议固化的路径 type missing"
grep -q '^- 发现类型：过期应删的用例$' <<<"$out" || fail "过期应删的用例 type missing"
grep -q '^- 发现类型：应修的缺口$' <<<"$out" || fail "应修的缺口 type missing"

# 隐藏去重标记。
[ "$(grep -c '^<!-- llm-user-perspective-finding: 123456:' <<<"$out" || true)" = "5" ] \
  || fail "dedupe marker count != 5"
grep -qF '<!-- llm-user-perspective-finding: 123456:suggested_paths:1 -->' <<<"$out" \
  || fail "suggested_paths marker missing"
grep -qF '<!-- llm-user-perspective-finding: 123456:gaps:2 -->' <<<"$out" \
  || fail "gaps marker missing"

# --platform / --scenario-card 手工覆盖。
override="$(cd "$root" && "$dart_bin" run "$script" "$tmp/report.json" --dry-run --run-url https://github.com/example-org/wang_pu_tong/actions/runs/123456 --platform Android --scenario-card new-store-first-sale)"
grep -qF -- '- 场景卡/平台：new-store-first-sale / Android' <<<"$override" \
  || fail "manual platform/scenario-card override mismatch"

# --run-url 缺省按 GITHUB_SERVER_URL / GITHUB_REPOSITORY / 123456 拼。
env_out="$(cd "$root" && GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=example-org/wang_pu_tong GITHUB_RUN_ID=123456 "$dart_bin" run "$script" "$tmp/report.json" --dry-run)"
grep -qF -- '- run 链接：https://github.com/example-org/wang_pu_tong/actions/runs/123456' <<<"$env_out" \
  || fail "default run-url composition missing"

# 拼不出 run 链接时要求补 --run-url。
if env -u GITHUB_SERVER_URL -u GITHUB_REPOSITORY -u GITHUB_RUN_ID "$dart_bin" run "$script" "$tmp/report.json" --dry-run >/dev/null 2>"$tmp/nourl.err"; then
  fail "missing run-url should fail"
fi
grep -q -- '--run-url' "$tmp/nourl.err" || fail "missing run-url error message missing"

# --help 可用；非法 --platform 报错。
"$dart_bin" run "$script" --help >/dev/null || fail "--help exit non-zero"
if "$dart_bin" run "$script" "$tmp/report.json" --dry-run --run-url https://x.example/run --platform macOS >/dev/null 2>&1; then
  fail "invalid --platform should fail"
fi

echo "OK: file_issue.dart dry-run checks passed"

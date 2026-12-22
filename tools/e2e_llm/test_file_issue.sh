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
  "design_questions": [
    {
      "title": "登记商品流程太绕",
      "why": "步骤过多不直观",
      "steps": "商品→新建→保存",
      "repro": "product_editor_page.dart:1"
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

# 条数 = 四数组条目数之和（2 + 1 + 2 + 1 = 6）。
[ "$(grep -c '^=== ISSUE ' <<<"$out" || true)" = "6" ] || fail "issue block count != 6"
[ "$(grep -c '^TITLE: ' <<<"$out" || true)" = "6" ] || fail "title count != 6"
[ "$(grep -c '^LABELS: ' <<<"$out" || true)" = "6" ] || fail "labels count != 6"

# 每个标题都以 [LLM 用户视角] 开头。
if grep '^TITLE: ' <<<"$out" | grep -v '^TITLE: \[LLM 用户视角\] ' >/dev/null; then
  fail "title prefix mismatch"
fi
grep -qF 'TITLE: [LLM 用户视角] 未命名条目' <<<"$out" || fail "empty title fallback missing"

# 两个标签全名。
[ "$(grep -c '^LABELS: source:llm-user-perspective｜LLM 用户视角来源,needs-triage｜待分诊$' <<<"$out" || true)" = "6" ] \
  || fail "labels mismatch"

# 六要素齐全：发现类型 / run 链接 / 场景卡/平台 / 现象 / 步骤 / 复现 / 证据。
[ "$(grep -c '^- 发现类型：' <<<"$out" || true)" = "6" ] || fail "发现类型 missing"
[ "$(grep -c '^## 现象$' <<<"$out" || true)" = "6" ] || fail "现象 missing"
[ "$(grep -c '^## 步骤$' <<<"$out" || true)" = "6" ] || fail "步骤 missing"
[ "$(grep -c '^## 复现$' <<<"$out" || true)" = "6" ] || fail "复现 missing"
[ "$(grep -c '^## 证据$' <<<"$out" || true)" = "6" ] || fail "证据 missing"
[ "$(grep -c '^- run 链接：' <<<"$out" || true)" -ge 6 ] || fail "run 链接 missing"
[ "$(grep -c '^- 场景卡/平台：' <<<"$out" || true)" = "6" ] || fail "场景卡/平台 missing"
grep -qF -- '- 场景卡/平台：新店开张：从首次启动到第一笔收银 / Windows' <<<"$out" \
  || fail "默认场景卡/平台 mismatch"
grep -q '^- 发现类型：建议固化的路径$' <<<"$out" || fail "建议固化的路径 type missing"
grep -q '^- 发现类型：过期应删的用例$' <<<"$out" || fail "过期应删的用例 type missing"
grep -q '^- 发现类型：应修的缺口$' <<<"$out" || fail "应修的缺口 type missing"
grep -q '^- 发现类型：设计/体验质疑$' <<<"$out" || fail "设计/体验质疑 type missing"

# 隐藏去重标记带 platform。
[ "$(grep -c '^<!-- llm-user-perspective-finding: 123456:Windows:' <<<"$out" || true)" = "6" ] \
  || fail "dedupe marker count != 6"
grep -qF '<!-- llm-user-perspective-finding: 123456:Windows:suggested_paths:1 -->' <<<"$out" \
  || fail "suggested_paths marker missing"
grep -qF '<!-- llm-user-perspective-finding: 123456:Windows:gaps:2 -->' <<<"$out" \
  || fail "gaps marker missing"
grep -qF '<!-- llm-user-perspective-finding: 123456:Windows:design_questions:1 -->' <<<"$out" \
  || fail "design_questions marker missing"
if grep -qF '<!-- llm-user-perspective-finding: 123456:suggested_paths:1 -->' <<<"$out"; then
  fail "legacy marker without platform should not be emitted"
fi

# --platform / --scenario-card 手工覆盖。
override="$(cd "$root" && "$dart_bin" run "$script" "$tmp/report.json" --dry-run --run-url https://github.com/example-org/wang_pu_tong/actions/runs/123456 --platform Android --scenario-card new-store-first-sale)"
grep -qF -- '- 场景卡/平台：new-store-first-sale / Android' <<<"$override" \
  || fail "manual platform/scenario-card override mismatch"
grep -qF '<!-- llm-user-perspective-finding: 123456:Android:suggested_paths:1 -->' <<<"$override" \
  || fail "manual platform override marker missing"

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

# —— 去重行为：用假 gh 模拟 GitHub Issue 状态（不依赖网络） ——
fakebin="$tmp/fakebin"
mkdir -p "$fakebin"
cat > "$fakebin/gh" <<'FAKE_GH'
#!/usr/bin/env python3
import json
import os
import sys

state = os.environ["FAKE_GH_STATE"]
args = sys.argv[1:]


def load():
    if not os.path.exists(state):
        return []
    with open(state, encoding="utf-8") as fh:
        return [json.loads(line) for line in fh if line.strip()]


def save(items):
    with open(state, "w", encoding="utf-8") as fh:
        for item in items:
            fh.write(json.dumps(item, ensure_ascii=False) + "\n")


if args[:2] == ["issue", "list"]:
    query = ""
    for i, arg in enumerate(args):
        if arg == "--search" and i + 1 < len(args):
            query = args[i + 1].strip('"')
    items = [
        {"number": item["number"], "title": item["title"], "body": item["body"]}
        for item in load()
        if query in item.get("body", "")
    ]
    print(json.dumps(items, ensure_ascii=False))
elif args[:2] == ["issue", "create"]:
    title = ""
    body_file = ""
    for i, arg in enumerate(args):
        if arg == "--title" and i + 1 < len(args):
            title = args[i + 1]
        if arg == "--body-file" and i + 1 < len(args):
            body_file = args[i + 1]
    with open(body_file, encoding="utf-8") as fh:
        body = fh.read()
    items = load()
    number = 1000 + len(items) + 1
    items.append({"number": number, "title": title, "body": body})
    save(items)
    print(f"https://github.com/example-org/wang_pu_tong/issues/{number}")
else:
    sys.stderr.write("fake gh: unsupported args: " + " ".join(args) + "\n")
    sys.exit(1)
FAKE_GH
chmod +x "$fakebin/gh"

run_file_issue() {
  local report="$1"
  shift
  (cd "$root" && PATH="$fakebin:$PATH" FAKE_GH_STATE="$tmp/issues.jsonl" \
    "$dart_bin" run "$script" "$report" --run-url https://github.com/example-org/wang_pu_tong/actions/runs/123456 --repo example-org/wang_pu_tong "$@")
}

: > "$tmp/issues.jsonl"
# 同一 run 的 Windows / Android 报告各自全部创建，互不误判。
dedupe_out="$(run_file_issue "$tmp/report.json")"
grep -qF '已创建 6 条，跳过 0 条' <<<"$dedupe_out" || fail "windows first run should create 6: $dedupe_out"
[ "$(wc -l < "$tmp/issues.jsonl" | tr -d ' ')" = "6" ] || fail "windows first run issue count != 6"
grep -qF '<!-- llm-user-perspective-finding: 123456:Windows:suggested_paths:1 -->' "$tmp/issues.jsonl" \
  || fail "windows marker missing in created body"

dedupe_out="$(run_file_issue "$tmp/report.json")"
grep -qF '已创建 0 条，跳过 6 条' <<<"$dedupe_out" || fail "windows rerun should skip 6: $dedupe_out"

dedupe_out="$(run_file_issue "$tmp/report.json" --platform Android)"
grep -qF '已创建 6 条，跳过 0 条' <<<"$dedupe_out" || fail "android run should create 6 (not blocked by windows markers): $dedupe_out"
[ "$(wc -l < "$tmp/issues.jsonl" | tr -d ' ')" = "12" ] || fail "android run issue count != 12"

dedupe_out="$(run_file_issue "$tmp/report.json" --platform Android)"
grep -qF '已创建 0 条，跳过 6 条' <<<"$dedupe_out" || fail "android rerun should skip 6: $dedupe_out"

# 旧标记（不含 platform）兼容：同平台的旧 Android Issue 仍算已存在，不重发；
# 但同 run 的旧 Android Issue 不能把 Windows 的发现误判为已存在。
: > "$tmp/issues.jsonl"
python3 - "$tmp/issues.jsonl" <<'PY'
import json, sys
body = "<!-- llm-user-perspective-finding: 123456:suggested_paths:1 -->\n- 场景卡/平台：新店开张：从首次启动到第一笔收银 / Android\n"
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    fh.write(json.dumps({"number": 1, "title": "[LLM 用户视角] 旧 Android 发现", "body": body}, ensure_ascii=False) + "\n")
PY

dedupe_out="$(run_file_issue "$tmp/report.json")"
grep -qF '已创建 6 条，跳过 0 条' <<<"$dedupe_out" || fail "legacy android issue must not block windows: $dedupe_out"

dedupe_out="$(run_file_issue "$tmp/report.json" --platform Android)"
grep -qF '已创建 5 条，跳过 1 条' <<<"$dedupe_out" || fail "legacy android marker should still dedupe android: $dedupe_out"

echo "OK: file_issue.dart dry-run checks passed"

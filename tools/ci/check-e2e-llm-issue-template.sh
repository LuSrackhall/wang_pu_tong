#!/usr/bin/env bash
# 静态断言 LLM 用户视角 E2E Issue 模板、分诊规则与 docs/e2e.md 入口口径。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
template="$root/.github/ISSUE_TEMPLATE/llm_user_perspective.yml"
rubric="$root/docs/e2e/llm-issue-triage-rubric.md"
e2e_doc="$root/docs/e2e.md"

failed=0

fail() {
  echo "FAIL: $*" >&2
  failed=1
}

if [ ! -f "$template" ]; then
  echo "FAIL: $template not found" >&2
  exit 1
fi

for field in name description; do
  if ! awk -v key="$field" '
    $0 ~ "^"key":([[:space:]]|$)" {
      sub("^"key":[[:space:]]*", "")
      if (length($0) > 0) found = 1
    }
    END { exit(found ? 0 : 1) }
  ' "$template"; then
    fail "missing non-empty top-level $field"
  fi
done

if ! grep -qF 'title: "[LLM 用户视角] "' "$template"; then
  fail 'title must be "[LLM 用户视角] "'
fi

labels="$(awk '
  /^labels:[[:space:]]*$/ { in_labels = 1; next }
  in_labels && /^[^[:space:]#-]/ { exit }
  in_labels && /^[[:space:]]+-[[:space:]]*/ {
    sub(/^[[:space:]]+-[[:space:]]*/, "")
    sub(/[[:space:]]+$/, "")
    print
  }
' "$template")"

if ! grep -qx 'source:llm-user-perspective｜LLM 用户视角来源' <<<"$labels"; then
  fail "labels missing source:llm-user-perspective｜LLM 用户视角来源"
fi

if ! grep -qx 'needs-triage｜待分诊' <<<"$labels"; then
  fail "labels missing needs-triage｜待分诊"
fi

for id in finding-type run-url scenario-platform symptom steps repro evidence privacy-confirm; do
  if ! awk -v id="$id" '
    BEGIN { RS = ""; FS = "\n" }
    {
      has_id = 0
      has_required = 0
      for (i = 1; i <= NF; i++) {
        if ($i ~ "^[[:space:]]*id:[[:space:]]*" id "[[:space:]]*$") has_id = 1
        if ($i ~ "^[[:space:]]*required:[[:space:]]*true[[:space:]]*$") has_required = 1
      }
      if (has_id && has_required) found = 1
    }
    END { exit(found ? 0 : 1) }
  ' "$template"; then
    fail "required field missing or not required: $id"
  fi
done

finding_options="$(awk '
  /^    id: finding-type[[:space:]]*$/ { in_finding = 1; next }
  in_finding && /^      options:[[:space:]]*$/ { in_options = 1; next }
  in_options && /^        - / { sub(/^        - /, ""); print; next }
  in_options { exit }
' "$template")"

if ! grep -qx '设计/体验质疑' <<<"$finding_options"; then
  fail "finding-type dropdown missing option: 设计/体验质疑"
fi

finding_option_count="$(printf '%s\n' "$finding_options" | sed '/^$/d' | wc -l | tr -d ' ')"
if [ "$finding_option_count" -ne 4 ]; then
  fail "finding-type dropdown must have 4 options (got $finding_option_count)"
fi

if [ "$(printf '%s\n' "$finding_options" | sed -n '4p')" != "设计/体验质疑" ]; then
  fail "finding-type dropdown 第 4 个 option must be 设计/体验质疑"
fi

if grep -Eq '^[[:space:]]+id:[[:space:]]*contact[[:space:]]*$' "$template"; then
  fail "template must not contain contact input"
fi

if [ ! -f "$rubric" ]; then
  fail "missing docs/e2e/llm-issue-triage-rubric.md"
else
  for verdict in reproduced not_reproduced needs_info not_a_bug duplicate security_sensitive; do
    if ! grep -q "\`$verdict\`" "$rubric"; then
      fail "triage rubric missing verdict: $verdict"
    fi
  done
  for action in fix test_hardening close ask_reporter defer security_process; do
    if ! grep -q "\`$action\`" "$rubric"; then
      fail "triage rubric missing action: $action"
    fi
  done
  if ! grep -q 'main' "$rubric"; then
    fail "triage rubric missing main"
  fi
fi

if [ ! -f "$e2e_doc" ]; then
  fail "missing docs/e2e.md"
else
  if ! grep -q 'GitHub Issue 入口' "$e2e_doc"; then
    fail "docs/e2e.md missing GitHub Issue 入口"
  fi
  if ! grep -qF '「设计/体验质疑」的固定定义' "$e2e_doc"; then
    fail "docs/e2e.md missing 设计/体验质疑 固定定义"
  fi
  if ! grep -qF 'report → file_issue → triage → loop-records' "$e2e_doc"; then
    fail "docs/e2e.md missing 设计/体验质疑 全链路说明"
  fi
  if ! grep -qF 'design_questions' "$e2e_doc" || ! grep -qF 'design_conclusion' "$e2e_doc"; then
    fail "docs/e2e.md missing design_questions / design_conclusion 说明"
  fi
  if grep -qF '三节固定' "$e2e_doc"; then
    fail "docs/e2e.md still contains 三节固定"
  fi
fi

if [ "$failed" -ne 0 ]; then
  exit 1
fi

echo "OK: LLM 用户视角 E2E issue template and triage rubric checks passed"

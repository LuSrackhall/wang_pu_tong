#!/usr/bin/env bash
# 静态断言用户反馈 Issue 模板的结构与标签符合实施计划。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
template="$root/.github/ISSUE_TEMPLATE/user_feedback.yml"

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

if ! grep -Eq '^body:[[:space:]]*$' "$template"; then
  fail "missing top-level body"
fi

labels="$(awk '
  /^labels:[[:space:]]*$/ { in_labels = 1; next }
  in_labels && /^[^[:space:]#-]/ { exit }
  in_labels && /^[[:space:]]+-[[:space:]]*/ {
    sub(/^[[:space:]]+-[[:space:]]*/, "")
    gsub(/[[:space:]"'"'"']/, "")
    print
  }
' "$template")"

if ! grep -qx 'source:user-feedback｜用户反馈来源' <<<"$labels"; then
  fail "labels missing source:user-feedback｜用户反馈来源"
fi

if ! grep -qx 'needs-triage｜待分诊' <<<"$labels"; then
  fail "labels missing needs-triage｜待分诊"
fi

if grep -qx 'feedback' <<<"$labels"; then
  fail "labels must not contain bare feedback"
fi

type_count="$(grep -c '^[[:space:]]*-[[:space:]]*type:[[:space:]]*[^[:space:]]' "$template" || true)"
if [ "$type_count" -lt 1 ]; then
  fail "body has no '- type:' entries"
fi

ids="$(grep -E '^[[:space:]]+id:[[:space:]]*[^[:space:]]' "$template" | sed -E 's/^[[:space:]]+id:[[:space:]]*//; s/[[:space:]]+$//')"
duplicates="$(printf '%s\n' "$ids" | sort | uniq -d)"
if [ -n "$duplicates" ]; then
  fail "duplicate body ids: $duplicates"
fi

if ! grep -qx 'feedback-id' <<<"$ids"; then
  fail "template missing feedback-id input"
fi

if grep -qx 'contact' <<<"$ids"; then
  fail "template must not contain contact input"
fi

rubric="$root/docs/feedback/triage-rubric.md"
if [ ! -f "$rubric" ]; then
  fail "missing docs/feedback/triage-rubric.md"
else
  for verdict in reproduced not_reproduced needs_info not_a_bug duplicate security_sensitive; do
    if ! grep -q "\`$verdict\`" "$rubric"; then
      fail "triage-rubric missing Gas City verdict: $verdict"
    fi
  done
  for action in fix test_hardening close ask_reporter defer security_process; do
    if ! grep -q "\`$action\`" "$rubric"; then
      fail "triage-rubric missing Gas City action: $action"
    fi
  done
fi

feedback_doc="$root/docs/feedback.md"
if [ ! -f "$feedback_doc" ]; then
  fail "missing docs/feedback.md"
elif ! grep -q '修复版本：' "$feedback_doc"; then
  fail "docs/feedback.md missing 修复版本 convention"
fi

if [ -f "$rubric" ] && ! grep -q '修复版本：' "$rubric"; then
  fail "triage-rubric missing 修复版本 convention"
fi

if [ "$failed" -ne 0 ]; then
  exit 1
fi

echo "OK: feedback issue template and triage rubric checks passed (含修复版本回写约定)"

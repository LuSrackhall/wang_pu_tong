#!/usr/bin/env bash
# 有界轮询等待指定 short SHA 的 edge Pre-release 出现。
# 用法: wait-for-edge-release.sh <short_sha> [max_attempts] [sleep_seconds]
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "用法: $0 <short_sha> [max_attempts] [sleep_seconds]" >&2
  exit 2
fi

short="$1"
max_attempts="${2:-20}"
sleep_seconds="${3:-30}"

if [ -z "${GITHUB_REPOSITORY:-}" ]; then
  echo "::error::缺少 GITHUB_REPOSITORY 环境变量" >&2
  exit 2
fi

for attempt in $(seq 1 "$max_attempts"); do
  echo "等待 edge Pre-release（commit ${short}）：第 ${attempt}/${max_attempts} 次" >&2
  tag="$(gh api --paginate "repos/${GITHUB_REPOSITORY}/releases?per_page=100" --jq '.[].tag_name' 2>/dev/null | grep -- "-${short}$" | head -n1 || true)"
  if [ -n "$tag" ] && gh release view "$tag" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
    printf '%s\n' "$tag"
    exit 0
  fi
  if [ "$attempt" -lt "$max_attempts" ]; then
    sleep "$sleep_seconds"
  fi
done

echo "::error::未在等待窗口内找到 commit ${short} 的 edge Pre-release（尝试 ${max_attempts} 次，每次间隔 ${sleep_seconds}s）" >&2
exit 1

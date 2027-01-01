#!/usr/bin/env bash
# 打印 commit 对应的单调递增 Android versionCode：git rev-list --count <sha>。
# 同一 commit 结果恒定，随 main 提交历史单调递增；需完整 git 历史（fetch-depth: 0）。
set -euo pipefail

if [ $# -lt 1 ] || [ -z "${1:-}" ]; then
  echo "usage: $0 <commit-sha>" >&2
  exit 2
fi

full_sha="$(git rev-parse --verify --quiet "${1}^{commit}")" || {
  echo "edge-build-number: 不是有效的 commit: $1" >&2
  exit 1
}

count="$(git rev-list --count "$full_sha")"
if ! [[ "$count" =~ ^[0-9]+$ ]] || [ "$count" -lt 1 ]; then
  echo "edge-build-number: 无效的提交计数: $count" >&2
  exit 1
fi

printf '%s\n' "$count"

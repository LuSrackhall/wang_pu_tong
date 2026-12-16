#!/usr/bin/env bash
# 打印 commit 对应的 edge 版本号：edge-<YYYYMMDD-HHMM>-<short sha>。
# 时间戳取该 commit 的 UTC 提交时间，保证同一 commit 在不同 workflow 得到同一个值。
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "usage: $0 <commit-sha>" >&2
  exit 2
fi

full_sha="$(git rev-parse --verify "${1}^{commit}")"
short_sha="${full_sha:0:7}"
commit_epoch="$(git show -s --format=%ct "$full_sha")"
stamp="$(python3 -c 'import datetime, sys; print(datetime.datetime.fromtimestamp(int(sys.argv[1]), datetime.timezone.utc).strftime("%Y%m%d-%H%M"))' "$commit_epoch")"
printf 'edge-%s-%s\n' "$stamp" "$short_sha"

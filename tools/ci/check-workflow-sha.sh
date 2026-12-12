#!/usr/bin/env bash
# 静态断言 edge 与 Windows 构建必须统一使用触发 CI 的 head_sha。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
edge="$root/.github/workflows/edge.yml"
build="$root/.github/workflows/build-windows.yml"

failed=0

if grep -n 'GITHUB_SHA' "$edge"; then
  echo "FAIL: $edge 不得出现 GITHUB_SHA" >&2
  failed=1
fi

if ! grep -nF 'source_sha: ${{ github.event.workflow_run.head_sha || github.sha }}' "$edge" >/dev/null; then
  echo "FAIL: $edge 的 windows job 缺少 source_sha: \${{ github.event.workflow_run.head_sha || github.sha }}" >&2
  failed=1
fi

count="$(grep -cF 'inputs.source_sha || github.sha' "$build" || true)"
if [ "$count" -lt 2 ]; then
  echo "FAIL: $build 中 inputs.source_sha || github.sha 出现 $count 次，至少需要 2 次（checkout 与 GC_BUILD_COMMIT）" >&2
  failed=1
fi

if [ "$failed" -ne 0 ]; then
  exit 1
fi

echo "OK: workflow source_sha checks passed"

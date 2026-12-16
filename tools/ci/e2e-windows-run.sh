#!/usr/bin/env bash
# 固定 E2E 的 Windows 桌面执行脚本。
#
# flutter/flutter#135673：`flutter test integration_test -d windows` 一次跑多个
# 测试文件时，第一个文件之后的 app 起不来（Unable to start the app on the
# device / Error waiting for a debug connection）。桌面端逐文件单独起
# `flutter test` 调用绕开；遇到第一个失败即停。
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

cd "$repo_root/apps/pos_app" || exit 1

shopt -s nullglob
files=(integration_test/*_test.dart)
if [ "${#files[@]}" -eq 0 ]; then
  echo "e2e-windows-run.sh: no integration test files found" >&2
  exit 1
fi

status=0
for file in "${files[@]}"; do
  echo "=== E2E / Windows: $file ==="
  flutter test "$file" -d windows --reporter expanded || {
    status=$?
    break
  }
done
exit "$status"

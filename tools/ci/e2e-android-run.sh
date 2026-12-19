#!/usr/bin/env bash
# 固定 E2E 的 Android 模拟器执行脚本（reactivecircus/android-emulator-runner 的 script 入口）。
#
# 该 action 的 script 每行都在独立的 `sh -c` 里执行，`cd`、`set`、变量都不会跨行
# 保留：上一版把 `cd apps/pos_app` 单独拆行后，flutter test 在仓库根目录跑成
# “No supported devices connected” 仍然 exit 0（假绿）。整段逻辑统一放在这里。
#
# `flutter test integration_test` 一次跑完整个目录时所有测试文件共用一个 Dart
# 进程，跨文件的 binding/路由/定时器状态会累积：新增 j10/j11/j12 后多次在某个
# 用例「应用启动」后无输出被 watchdog 300s 杀掉（J12、J03 都中过）。与 Windows/
# Apple 桌面端（flutter/flutter#135673）同样改为逐文件单独起 `flutter test`
# 进程隔离；遇到第一个失败即停。
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
workspace="${GITHUB_WORKSPACE:-$repo_root}"
artifact_dir="$workspace/${E2E_ARTIFACT_DIR:-e2e-artifacts}"
mkdir -p "$artifact_dir"

cd "$repo_root/apps/pos_app" || exit 1

run_suite() {
  shopt -s nullglob
  local files=(integration_test/*_test.dart)
  if [ "${#files[@]}" -eq 0 ]; then
    echo 'e2e-android-run.sh: no integration test files found' >&2
    return 1
  fi
  local file
  for file in "${files[@]}"; do
    echo "=== E2E / Android: $file ==="
    flutter test "$file" --reporter expanded || return $?
  done
  return 0
}
export -f run_suite

bash "$repo_root/tools/ci/e2e-watchdog.sh" "$artifact_dir/android-e2e.log" 900 300 -- bash -c run_suite
test_exit=$?
cat "$artifact_dir/android-e2e.log" || true

# 设备端截图写在应用文件目录（设备内可写），拉回宿主 artifact 目录。
adb exec-out run-as dev.wangputong.pos_app tar -cf - -C /data/user/0/dev.wangputong.pos_app/files e2e-artifacts/screenshots 2>/dev/null | tar -xf - -C "$workspace" || true
exit "$test_exit"

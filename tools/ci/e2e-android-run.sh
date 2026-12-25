#!/usr/bin/env bash
# 固定 E2E 的 Android 模拟器执行脚本（reactivecircus/android-emulator-runner 的 script 入口）。
#
# 该 action 的 script 每行都在独立的 `sh -c` 里执行，`cd`、`set`、变量都不会跨行
# 保留：上一版把 `cd apps/pos_app` 单独拆行后，flutter test 在仓库根目录跑成
# “No supported devices connected” 仍然 exit 0（假绿）。整段逻辑统一放在这里。
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
workspace="${GITHUB_WORKSPACE:-$repo_root}"
artifact_dir="$workspace/${E2E_ARTIFACT_DIR:-e2e-artifacts}"
mkdir -p "$artifact_dir"

cd "$repo_root/apps/pos_app" || exit 1
bash "$repo_root/tools/ci/e2e-watchdog.sh" "$artifact_dir/android-e2e.log" 2700 300 -- flutter test integration_test --reporter expanded
test_exit=$?
cat "$artifact_dir/android-e2e.log" || true

# 设备端截图写在应用文件目录（设备内可写），拉回宿主 artifact 目录。
adb exec-out run-as dev.wangputong.pos_app tar -cf - -C /data/user/0/dev.wangputong.pos_app/files e2e-artifacts/screenshots 2>/dev/null | tar -xf - -C "$workspace" || true
exit "$test_exit"

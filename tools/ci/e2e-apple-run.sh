#!/usr/bin/env bash
# 固定 E2E 的 Apple（macOS/iOS）执行脚本。
#
# macOS 桌面与 Windows 同类（flutter/flutter#135673）：`flutter test integration_test
# -d macos` 一次跑多个测试文件时，第一个文件之后的 app 起不来（Unable to start
# the app on the device / Error waiting for a debug connection）——逐文件单独起
# `flutter test` 调用绕开；遇到第一个失败即停。
#
# 截图：macOS 的 App 开了 App Sandbox（com.apple.security.app-sandbox），写不了
# E2E_ARTIFACT_DIR（Operation not permitted），journey_driver 改写到
# getApplicationSupportDirectory() 的应用容器里，这里在跑完后把容器内的
# screenshots 拷回 $E2E_ARTIFACT_DIR/screenshots。iOS 模拟器从 simctl 的
# app 数据容器里拷。
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
workspace="${GITHUB_WORKSPACE:-$repo_root}"
artifact_dir="${E2E_ARTIFACT_DIR:-$workspace/e2e-artifacts}"
case "$artifact_dir" in
  /*) ;;
  *) artifact_dir="$workspace/$artifact_dir" ;;
esac
device="${E2E_DEVICE:-macos}"

cd "$repo_root/apps/pos_app" || exit 1

shopt -s nullglob
files=(integration_test/*_test.dart)
if [ "${#files[@]}" -eq 0 ]; then
  echo "e2e-apple-run.sh: no integration test files found" >&2
  exit 1
fi

status=0
for file in "${files[@]}"; do
  echo "=== E2E / Apple ($device): $file ==="
  flutter test "$file" -d "$device" --reporter expanded || {
    status=$?
    break
  }
done

collect_screenshots() {
  local source="$1"
  if [ -d "$source" ]; then
    mkdir -p "$artifact_dir/screenshots"
    cp -R "$source/." "$artifact_dir/screenshots/" || true
  fi
}

if [ "$device" = "macos" ]; then
  collect_screenshots "$HOME/Library/Containers/dev.wangputong.posApp/Data/Library/Application Support/dev.wangputong.posApp/e2e-artifacts/screenshots"
else
  data_container="$(xcrun simctl get_app_container "$device" dev.wangputong.posApp data 2>/dev/null || true)"
  if [ -n "$data_container" ]; then
    collect_screenshots "$data_container/Library/Application Support/e2e-artifacts/screenshots"
  fi
fi

exit "$status"

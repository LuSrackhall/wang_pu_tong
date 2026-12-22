#!/usr/bin/env bash
# Android edge 安装启动冒烟（Edge / Android 安装启动冒烟 job 的 script 入口）。
#
# 覆盖两段：
#   1) 全新安装：装 x86_64 APK → 启动 → 等首屏「扫码或输入条码」出现。
#   2) 覆盖旧库：把 v4 旧库（v4 时代 projection_stock_movements 无 stock_unit_id）
#      放进应用数据目录后再启动 → 仍能到首屏（v5 迁移自动重置旧库）。
#
# 2026-12-22 P0 复盘：Edge / Android 之前只有 build 没有安装启动冒烟，
# E2E 全是全新模拟器 fresh install，旧机覆盖安装的 v4→v5 无迁移被漏过。
set -euo pipefail

DIST_DIR="${1:-${GITHUB_WORKSPACE:-.}/dist}"
APP_ID="dev.wangputong.pos_app"
ACTIVITY="${APP_ID}/${APP_ID}.MainActivity"
WAIT_ATTEMPTS="${ANDROID_EDGE_SMOKE_WAIT_ATTEMPTS:-60}"

apk="$(find "$DIST_DIR" -maxdepth 1 -type f -name '*.apk' | grep -E 'x86_64' | head -n 1 || true)"
if [ -z "$apk" ]; then
  echo "::error::Android edge 安装启动冒烟：$DIST_DIR 下找不到 x86_64 APK" >&2
  ls -la "$DIST_DIR" >&2 || true
  exit 1
fi
echo "[android-edge-smoke] APK: $apk"

dump_diagnostics() {
  echo "--- adb logcat（最近 200 行） ---" >&2
  adb logcat -d -t 200 2>/dev/null | tail -n 200 >&2 || true
  echo "--- 当前 UI dump ---" >&2
  adb shell cat /sdcard/window_dump.xml 2>/dev/null >&2 || true
}

wait_for_text() {
  local expected="$1"
  local attempt
  for attempt in $(seq 1 "$WAIT_ATTEMPTS"); do
    adb shell uiautomator dump /sdcard/window_dump.xml >/dev/null 2>&1 || true
    if adb shell cat /sdcard/window_dump.xml 2>/dev/null | grep -q "$expected"; then
      return 0
    fi
    sleep 2
  done
  return 1
}

assert_first_screen() {
  local phase="$1"
  if wait_for_text '扫码或输入条码'; then
    echo "[android-edge-smoke] PASS：$phase 首屏已加载"
  else
    echo "::error::Android edge 安装启动冒烟：$phase 首屏未加载（未见「扫码或输入条码」）" >&2
    dump_diagnostics
    exit 1
  fi
  if adb logcat -d 2>/dev/null | grep -q 'FATAL EXCEPTION'; then
    echo "::error::Android edge 安装启动冒烟：$phase 出现 FATAL EXCEPTION" >&2
    dump_diagnostics
    exit 1
  fi
}

adb wait-for-device
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true

echo "[android-edge-smoke] 第 1 段：全新安装启动"
adb install -r "$apk"
adb logcat -c || true
adb shell am start -W -n "$ACTIVITY"
assert_first_screen '全新安装'

echo "[android-edge-smoke] 第 2 段：v4 旧库覆盖安装启动"
adb shell am force-stop "$APP_ID"

legacy_db="$(mktemp /tmp/wangputong-ledger-v4-XXXXXX.db)"
trap 'rm -f "$legacy_db"' EXIT
python3 - "$legacy_db" <<'PY'
import sqlite3
import sys

db = sqlite3.connect(sys.argv[1])
# v4 时代 projection_stock_movements 结构（只有 product_id，没有 stock_unit_id）。
db.executescript("""
CREATE TABLE projection_stock_movements (
  event_id TEXT NOT NULL PRIMARY KEY,
  movement_id TEXT NOT NULL,
  product_id TEXT NOT NULL,
  direction TEXT NOT NULL,
  qty REAL NOT NULL,
  delta REAL NOT NULL,
  reason TEXT NOT NULL,
  reference TEXT NOT NULL,
  form_id TEXT,
  form_name_snapshot TEXT,
  form_path_snapshot_json TEXT,
  leaf_qty_snapshot INTEGER,
  leaf_qty REAL,
  occurred_at_ms INTEGER NOT NULL,
  hlc_physical INTEGER NOT NULL,
  hlc_logical INTEGER NOT NULL,
  hlc_device_id TEXT NOT NULL
) WITHOUT ROWID;
CREATE INDEX idx_projection_stock_movements_product
  ON projection_stock_movements (product_id, hlc_physical, hlc_logical, hlc_device_id);
""")
db.execute("PRAGMA user_version = 4")
db.commit()
db.close()
PY

adb root >/dev/null 2>&1 || true
adb wait-for-device
data_dir="/data/user/0/${APP_ID}/files"
adb shell mkdir -p "$data_dir"
adb push "$legacy_db" /data/local/tmp/wangputong-ledger-v4.db >/dev/null
adb shell "cp /data/local/tmp/wangputong-ledger-v4.db ${data_dir}/wang_pu_tong_ledger.db"
adb shell "rm -f ${data_dir}/wang_pu_tong_ledger.db-wal ${data_dir}/wang_pu_tong_ledger.db-shm"
uid="$(adb shell stat -c %u "$data_dir" | tr -d '\r')"
if [ -n "$uid" ]; then
  adb shell "chown ${uid}:${uid} ${data_dir}/wang_pu_tong_ledger.db"
  adb shell "chmod 600 ${data_dir}/wang_pu_tong_ledger.db"
fi

adb logcat -c || true
adb shell am start -W -n "$ACTIVITY"
assert_first_screen 'v4 旧库覆盖安装'

adb shell am force-stop "$APP_ID" || true
echo "[android-edge-smoke] PASS：Android edge 安装启动冒烟通过（全新安装 + v4 旧库覆盖安装）"

#!/usr/bin/env bash
# 本地回滚演练：不访问网络，模拟 stable 发布后的回滚操作序列并验证产物一致性。
set -euo pipefail

if command -v sha256sum >/dev/null 2>&1; then
  sha256() { sha256sum "$@"; }
  check_sums() { sha256sum -c --quiet "$@"; }
else
  sha256() { shasum -a 256 "$@"; }
  check_sums() { shasum -a 256 -c "$@" >/dev/null; }
fi

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

PREV="$ROOT/releases/v0.1.0"
BAD="$ROOT/releases/v0.2.0"
mkdir -p "$PREV" "$BAD"

printf 'wangputong android 0.1.0\n' > "$PREV/wangputong-0.1.0.apk"
printf 'wangputong windows 0.1.0\n' > "$PREV/wangputong-0.1.0-windows.zip"
(cd "$PREV" && sha256 * > SHA256SUMS)

printf 'wangputong android 0.2.0 (broken)\n' > "$BAD/wangputong-0.2.0.apk"
printf 'wangputong windows 0.2.0 (broken)\n' > "$BAD/wangputong-0.2.0-windows.zip"
(cd "$BAD" && sha256 * > SHA256SUMS)

echo "1) 冻结故障版本：模拟商店后台暂停 v0.2.0 staged rollout"
if (cd "$BAD" && check_sums SHA256SUMS); then
  echo "   故障版本自身校验和有效（回滚原因应为运行期缺陷而非资产损坏）"
else
  echo "FAIL: 故障版本 checksum 无效"
  exit 1
fi

echo "2) 下载上一版 stable 资产（模拟 gh release download v0.1.0）"
mkdir -p "$ROOT/rollback-assets"
cp -a "$PREV/." "$ROOT/rollback-assets/"

echo "3) 校验上一版资产 SHA256"
(cd "$ROOT/rollback-assets" && check_sums SHA256SUMS)

echo "4) 删除故障资产并回填上一版（模拟 gh release delete-asset + upload --clobber）"
rm -f "$BAD"/wangputong-0.2.0.apk "$BAD"/wangputong-0.2.0-windows.zip "$BAD/SHA256SUMS"
cp -a "$ROOT/rollback-assets/." "$BAD/"

echo "5) 校验回滚后的发布资产：必须与 v0.1.0 完全一致"
(cd "$BAD" && check_sums SHA256SUMS)
prev_hashes="$(cd "$PREV" && sha256 * | sort)"
rollback_hashes="$(cd "$BAD" && sha256 * | sort)"
if [ "$prev_hashes" != "$rollback_hashes" ]; then
  echo "FAIL: 回滚资产与上一版不一致"
  exit 1
fi

echo "6) 负向校验：篡改资产必须被 SHA256 校验拒绝"
printf 'tampered\n' >> "$BAD/wangputong-0.1.0.apk"
if (cd "$BAD" && check_sums SHA256SUMS >/dev/null 2>&1); then
  echo "FAIL: 篡改后的资产通过了校验"
  exit 1
fi

echo "rollback drill: PASS（回滚资产与上一版一致，篡改检测有效）"

#!/usr/bin/env bash
# 校验 stable 提升资产完整性并严格校验 SHA256；缺失任何期望资产即失败。
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "用法: $0 <dist-dir>" >&2
  exit 2
fi

dist="$1"
failed=0

if [ ! -d "$dist" ]; then
  echo "::error::提升目录不存在：$dist" >&2
  exit 1
fi

if [ ! -f "$dist/SHA256SUMS" ]; then
  echo "::error::提升产物缺少 SHA256SUMS" >&2
  failed=1
fi

shopt -s nullglob
setup=("$dist"/wangputong-setup-*-x64.exe)
portable=("$dist"/wangputong-windows-x64-portable-*.zip)
shopt -u nullglob

if [ "${#setup[@]}" -eq 0 ]; then
  echo "::error::提升产物缺少 Windows 安装包 wangputong-setup-*-x64.exe" >&2
  failed=1
fi
if [ "${#portable[@]}" -eq 0 ]; then
  echo "::error::提升产物缺少 Windows 便携包 wangputong-windows-x64-portable-*.zip" >&2
  failed=1
fi
if [ ! -f "$dist/BUILD-INFO.txt" ]; then
  echo "::error::提升产物缺少 BUILD-INFO.txt（Android 构建信息）" >&2
  failed=1
fi
if [ ! -f "$dist/BUILD-INFO-windows.txt" ]; then
  echo "::error::提升产物缺少 BUILD-INFO-windows.txt（Windows 构建信息）" >&2
  failed=1
fi

if [ "$failed" -ne 0 ]; then
  exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
  ( cd "$dist" && sha256sum -c SHA256SUMS )
else
  ( cd "$dist" && shasum -a 256 -c SHA256SUMS )
fi

echo "OK: promotion assets verified"

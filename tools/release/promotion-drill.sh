#!/usr/bin/env bash
# 本地发布演练：模拟 edge 产物等待与 stable 提升资产业务校验，不访问网络。
set -euo pipefail

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

FAKEBIN="$ROOT/fakebin"
mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/gh" <<'FAKE_GH'
#!/usr/bin/env bash
set -euo pipefail
state_file="${FAKE_GH_STATE:?}"
count=0
if [ -f "$state_file" ]; then
  count="$(cat "$state_file")"
fi
count=$((count + 1))
printf '%s' "$count" > "$state_file"
if [ "${1:-}" = "api" ]; then
  if [ "$count" -ge "${FAKE_GH_SUCCESS_ATTEMPT:-999}" ]; then
    echo "edge-20261213-0300-abcdef0"
  fi
  exit 0
fi
if [ "${1:-}" = "release" ] && [ "${2:-}" = "view" ]; then
  exit 0
fi
exit 0
FAKE_GH
chmod +x "$FAKEBIN/gh"

echo "1) 轮询场景 A：前两次为空、第三次返回 edge tag，应成功"
state_a="$ROOT/state-a"
output_a="$(PATH="$FAKEBIN:$PATH" FAKE_GH_STATE="$state_a" FAKE_GH_SUCCESS_ATTEMPT=3 \
  GITHUB_REPOSITORY=test/repo bash tools/release/wait-for-edge-release.sh abcdef0 5 0)"
if [ "$output_a" != "edge-20261213-0300-abcdef0" ]; then
  echo "FAIL: 场景 A 输出不符：$output_a" >&2
  exit 1
fi

echo "2) 轮询场景 B：始终为空，应在耗尽后失败并包含 short sha"
state_b="$ROOT/state-b"
if PATH="$FAKEBIN:$PATH" FAKE_GH_STATE="$state_b" FAKE_GH_SUCCESS_ATTEMPT=999 \
  GITHUB_REPOSITORY=test/repo bash tools/release/wait-for-edge-release.sh abcdef0 3 0 >"$ROOT/out-b" 2>"$ROOT/err-b"; then
  echo "FAIL: 场景 B 应在等待耗尽后失败" >&2
  exit 1
fi
if ! grep -q 'abcdef0' "$ROOT/err-b"; then
  echo "FAIL: 场景 B 错误信息缺少 short sha" >&2
  cat "$ROOT/err-b" >&2
  exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
  sha256() { sha256sum "$@"; }
else
  sha256() { shasum -a 256 "$@"; }
fi

DIST="$ROOT/dist-fixture"
mkdir -p "$DIST"
printf 'setup binary\n' > "$DIST/wangputong-setup-0.2.0-x64.exe"
printf 'portable build\n' > "$DIST/wangputong-windows-x64-portable-0.2.0.zip"
printf 'android build info\n' > "$DIST/BUILD-INFO.txt"
printf 'windows build info\n' > "$DIST/BUILD-INFO-windows.txt"
(cd "$DIST" && sha256 * > SHA256SUMS)

echo "3) 资产校验场景 A：完整资产应通过"
if ! bash tools/release/verify-promotion-assets.sh "$DIST" >"$ROOT/out-c" 2>&1; then
  echo "FAIL: 场景 A 完整资产未通过校验" >&2
  cat "$ROOT/out-c" >&2
  exit 1
fi
grep -q 'OK: promotion assets verified' "$ROOT/out-c"

echo "4) 资产校验场景 B：缺失 setup exe 应失败并提示 wangputong-setup"
rm -f "$DIST/wangputong-setup-0.2.0-x64.exe"
if bash tools/release/verify-promotion-assets.sh "$DIST" >"$ROOT/out-d" 2>&1; then
  echo "FAIL: 场景 B 缺失 setup exe 仍通过校验" >&2
  exit 1
fi
if ! grep -q 'wangputong-setup' "$ROOT/out-d"; then
  echo "FAIL: 场景 B 错误信息缺少 wangputong-setup" >&2
  cat "$ROOT/out-d" >&2
  exit 1
fi
printf 'setup binary\n' > "$DIST/wangputong-setup-0.2.0-x64.exe"

echo "5) 资产校验场景 C：篡改 portable zip 应被校验拒绝"
printf 'tampered\n' >> "$DIST/wangputong-windows-x64-portable-0.2.0.zip"
if bash tools/release/verify-promotion-assets.sh "$DIST" >"$ROOT/out-e" 2>&1; then
  echo "FAIL: 场景 C 篡改资产仍通过校验" >&2
  exit 1
fi
if ! grep -Eq 'FAILED|校验失败' "$ROOT/out-e"; then
  echo "FAIL: 场景 C 错误信息未体现校验失败" >&2
  cat "$ROOT/out-e" >&2
  exit 1
fi

echo "promotion drill: PASS"

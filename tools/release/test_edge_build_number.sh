#!/usr/bin/env bash
# edge-build-number.sh 的 hermetic shell 测试（在临时 git 仓库构造提交历史，不依赖 checkout 深度）。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
script="$root/tools/release/edge-build-number.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

[ -f "$script" ] || fail "edge-build-number.sh 不存在"

# 参数与错误路径必须非零退出。
if bash "$script" >/dev/null 2>&1; then
  fail "缺少 sha 参数时应非零退出"
fi
if bash "$script" "" >/dev/null 2>&1; then
  fail "空 sha 参数时应非零退出"
fi

repo="$tmp_dir/repo"
mkdir -p "$repo"
git -C "$repo" init -q
git -C "$repo" config user.email "ci@example.com"
git -C "$repo" config user.name "CI"

git -C "$repo" commit -q --allow-empty -m "first"
sha1="$(git -C "$repo" rev-parse HEAD)"

if (cd "$repo" && bash "$script" not-a-sha) >/dev/null 2>&1; then
  fail "无效 sha 时应非零退出"
fi

c1_first="$(cd "$repo" && bash "$script" "$sha1")"
c1_second="$(cd "$repo" && bash "$script" "$sha1")"
[ "$c1_first" = "$c1_second" ] || fail "同一 sha 两次输出不一致: $c1_first vs $c1_second"
[[ "$c1_first" =~ ^[0-9]+$ ]] || fail "输出不是整数: $c1_first"

git -C "$repo" commit -q --allow-empty -m "second"
sha2="$(git -C "$repo" rev-parse HEAD)"
c2="$(cd "$repo" && bash "$script" "$sha2")"
[ "$c2" != "1" ] || fail "第二次提交 build number 不应为 1"
[ "$c2" -gt "$c1_first" ] || fail "build number 未随提交增加: $c1_first -> $c2"

git -C "$repo" commit -q --allow-empty -m "third"
sha3="$(git -C "$repo" rev-parse HEAD)"
c3="$(cd "$repo" && bash "$script" "$sha3")"
[ "$c3" -gt "$c2" ] || fail "build number 未继续单调递增: $c2 -> $c3"

# 分支祖先 sha 的计数不因新分支提交而变化（同 commit 恒定）。
c2_again="$(cd "$repo" && bash "$script" "$sha2")"
[ "$c2_again" = "$c2" ] || fail "历史 commit 计数发生变化: $c2 -> $c2_again"

echo "OK: edge-build-number.sh 输出恒定整数（$c1_first -> $c2 -> $c3）、非 1 且随提交递增，错误输入非零退出"

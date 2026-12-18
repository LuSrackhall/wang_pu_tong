#!/usr/bin/env bash
# 从应用导出的反馈包创建 GitHub Issue：解析 frontmatter、移除联系方式、自动打标签。
set -euo pipefail

DEFAULT_REPO="LuSrackhall/wang_pu_tong"

usage() {
  cat <<'USAGE'
用法: tools/feedback/file_issue.sh [--dry-run] [--repo <owner/repo>] <反馈包文件>

从应用「设置 → 意见反馈」导出的 Markdown 反馈包创建 GitHub Issue。
  --dry-run       只打印将创建的 Issue 内容，不调用 gh
  --repo <repo>   覆盖默认仓库（默认: LuSrackhall/wang_pu_tong）
  -h, --help      显示帮助
USAGE
}

dry_run=0
repo="$DEFAULT_REPO"
package=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run)
      dry_run=1
      ;;
    --repo)
      if [ "$#" -lt 2 ]; then
        echo "错误: --repo 需要参数" >&2
        exit 2
      fi
      repo="$2"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --*)
      echo "错误: 未知参数 $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [ -n "$package" ]; then
        echo "错误: 只能指定一个反馈包文件" >&2
        exit 2
      fi
      package="$1"
      ;;
  esac
  shift
done

if [ -z "$package" ]; then
  echo "错误: 缺少反馈包文件" >&2
  usage >&2
  exit 2
fi

if [ "$package" != "-" ] && [ ! -f "$package" ]; then
  echo "错误: 反馈包不存在: $package" >&2
  exit 2
fi

if ! printf '%s' "$repo" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'; then
  echo "错误: --repo 必须为 owner/repo 格式: $repo" >&2
  exit 2
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "错误: 需要 python3 处理多字节标题截断" >&2
  exit 1
fi

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT

if [ "$package" = "-" ]; then
  cat > "$workdir/feedback.md"
  package="$workdir/feedback.md"
fi

first_line="$(sed -n '1p' "$package" | tr -d '\r')"
if [ "$first_line" != "---" ]; then
  echo "错误: 反馈包缺少 YAML frontmatter" >&2
  exit 1
fi

feedback_id="$(awk '
  BEGIN { delimiters = 0 }
  /^---[[:space:]]*$/ {
    delimiters++
    if (delimiters == 2) exit
    next
  }
  delimiters == 1 && /^feedback_id:[[:space:]]*/ {
    sub(/^feedback_id:[[:space:]]*/, "")
    print
    exit
  }
' "$package" | tr -d '\r')"

if [ -z "$feedback_id" ]; then
  echo "错误: frontmatter 缺少 feedback_id" >&2
  exit 1
fi

body_raw="$workdir/body.raw.md"
body_file="$workdir/body.md"
awk '
  BEGIN { delimiters = 0 }
  /^---[[:space:]]*$/ && delimiters < 2 {
    delimiters++
    next
  }
  delimiters == 2 { print }
' "$package" | tr -d '\r' > "$body_raw"

# 公开 Issue 不得出现联系方式行；联系方式只保留在本地反馈包。
grep -vE '^[[:space:]]*(-[[:space:]]*)?联系方式[[:space:]]*[：:]' "$body_raw" > "$body_file" || true

if ! grep -q '[^[:space:]]' "$body_file"; then
  echo "错误: 反馈包正文为空" >&2
  exit 1
fi

summary="$(sed -n 's/^[[:space:]]*-[[:space:]]*描述[[:space:]]*[：:][[:space:]]*//p' "$body_file" | head -n1 | sed -E 's/[[:space:]]+$//')"
if [ -z "$summary" ]; then
  summary="未提供摘要"
fi
# 按字符（而非字节）截断，避免在多字节字符中间切断标题。
summary="$(SUMMARY="$summary" python3 - <<'PY'
import os

summary = os.environ.get("SUMMARY", "").strip()
limit = 60
print(summary if len(summary) <= limit else summary[:limit] + "…")
PY
)"

title="[反馈] $feedback_id $summary"
labels="source:user-feedback｜用户反馈来源,needs-triage｜待分诊"

if [ "$dry_run" -eq 1 ]; then
  printf 'REPO: %s\n' "$repo"
  printf 'TITLE: %s\n' "$title"
  printf 'LABELS: %s\n' "$labels"
  printf 'BODY:\n'
  cat "$body_file"
  exit 0
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "错误: 未找到 gh 命令，请安装 GitHub CLI 并登录" >&2
  exit 1
fi

gh issue create \
  --repo "$repo" \
  --title "$title" \
  --body-file "$body_file" \
  --label source:user-feedback｜用户反馈来源 \
  --label needs-triage｜待分诊

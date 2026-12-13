#!/usr/bin/env bash
# 部署旺铺通反馈中继 Worker 到 Cloudflare。
#
# 用法：
#   tools/feedback/deploy_relay.sh --dry-run            # 只打印将执行的步骤
#   tools/feedback/deploy_relay.sh --write-secrets      # 写入 GITHUB_TOKEN / APP_TOKEN 后部署
#   tools/feedback/deploy_relay.sh                      # 直接部署（不写 Secret）
#
# 依赖：wrangler（npx wrangler 或全局安装）、已登录 Cloudflare。
# GITHUB_TOKEN / APP_TOKEN 从环境变量读取，不落盘、不打印。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE_DIR="$(cd "$SCRIPT_DIR/../../services/feedback_relay" && pwd)"

DRY_RUN=0
WRITE_SECRETS=0

usage() {
  cat <<'EOF'
用法: deploy_relay.sh [--dry-run] [--write-secrets]

  --dry-run        只打印将执行的 wrangler 命令，不实际部署或写 Secret。
  --write-secrets  部署前通过 wrangler secret put 写入 GITHUB_TOKEN 与 APP_TOKEN。
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --write-secrets)
      WRITE_SECRETS=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

wrangler_cmd() {
  if command -v wrangler >/dev/null 2>&1; then
    echo "wrangler"
  else
    echo "npx --yes wrangler"
  fi
}

run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] $*"
  else
    echo "+ $*"
    "$@"
  fi
}

put_secret() {
  local name="$1"
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] wrangler secret put ${name}（从环境变量 ${name} 读取，不打印）"
    return
  fi
  if [ -z "${!name:-}" ]; then
    echo "缺少环境变量 ${name}，无法写入 Secret" >&2
    exit 1
  fi
  echo "+ wrangler secret put ${name}（从环境变量读取，不打印）"
  printf '%s' "${!name}" | $(wrangler_cmd) secret put "${name}" --cwd "$SERVICE_DIR"
}

WRANGLER="$(wrangler_cmd)"

echo "反馈中继部署：service=${SERVICE_DIR} wrangler=${WRANGLER} dry_run=${DRY_RUN} write_secrets=${WRITE_SECRETS}"

cd "$SERVICE_DIR"

if [ "$WRITE_SECRETS" -eq 1 ]; then
  # 先校验两个 Secret 都存在，避免只写入其中一个后失败留下半配置状态。
  if [ "$DRY_RUN" -eq 0 ]; then
    for name in GITHUB_TOKEN APP_TOKEN; do
      if [ -z "${!name:-}" ]; then
        echo "缺少环境变量 ${name}，未写入任何 Secret" >&2
        exit 1
      fi
    done
  fi
  put_secret GITHUB_TOKEN
  put_secret APP_TOKEN
fi

run $WRANGLER deploy --cwd "$SERVICE_DIR"

if [ "$DRY_RUN" -eq 1 ]; then
  echo "[dry-run] 完成：未执行任何实际部署或 Secret 写入。"
else
  echo "部署完成。请用 curl <worker-url>/health 验证健康检查。"
fi

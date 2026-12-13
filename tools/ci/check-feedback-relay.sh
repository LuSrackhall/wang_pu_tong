#!/usr/bin/env bash
# 静态断言反馈中继部署 workflow 与 Worker 配置符合实施计划（Phase 8）。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
workflow="$root/.github/workflows/deploy-feedback-relay.yml"
wrangler="$root/services/feedback_relay/wrangler.toml"
deploy_script="$root/tools/feedback/deploy_relay.sh"

failed=0

fail() {
  echo "FAIL: $*" >&2
  failed=1
}

if [ ! -f "$workflow" ]; then
  echo "FAIL: $workflow not found" >&2
  exit 1
fi

# 触发方式：手动 + services/feedback_relay 路径触发。
if ! grep -q 'workflow_dispatch:' "$workflow"; then
  fail "deploy workflow missing workflow_dispatch trigger"
fi
if ! grep -Eq '^\s*-\s*"services/feedback_relay/\*\*"' "$workflow"; then
  fail "deploy workflow missing services/feedback_relay path trigger"
fi

# 四个 GitHub Secrets 必须被引用。
for secret in CLOUDFLARE_API_TOKEN CLOUDFLARE_ACCOUNT_ID FEEDBACK_GITHUB_TOKEN FEEDBACK_APP_TOKEN; do
  if ! grep -q "secrets\.$secret" "$workflow"; then
    fail "deploy workflow missing secrets.$secret"
  fi
done

# 不得把 token 直接 echo/打印：检查没有把 secrets.* 写进 run 的 echo/printf 行。
if grep -nE '(echo|printf)[^#]*\$\{\{\s*secrets\.' "$workflow"; then
  fail "deploy workflow appears to echo a secret value"
fi

# 部署脚本需同时支持 --dry-run 与 --write-secrets。
if [ ! -f "$deploy_script" ]; then
  fail "missing tools/feedback/deploy_relay.sh"
else
  if ! grep -q -- '--dry-run' "$deploy_script"; then
    fail "deploy_relay.sh missing --dry-run"
  fi
  if ! grep -q -- '--write-secrets' "$deploy_script"; then
    fail "deploy_relay.sh missing --write-secrets"
  fi
fi

# Worker 配置需声明非敏感 GITHUB_REPO，且不把 token 写入 vars。
if [ ! -f "$wrangler" ]; then
  fail "missing services/feedback_relay/wrangler.toml"
else
  if ! grep -q '^GITHUB_REPO' "$wrangler"; then
    fail "wrangler.toml missing GITHUB_REPO var"
  fi
  if grep -vE '^\s*#' "$wrangler" | grep -qiE 'GITHUB_TOKEN|APP_TOKEN'; then
    fail "wrangler.toml must not contain token values (use wrangler secret put)"
  fi
fi

# 文档与 ADR 存在。
for doc in "$root/docs/feedback-relay.md" "$root/docs/decisions/ADR-0008-feedback-relay.md"; do
  if [ ! -f "$doc" ]; then
    fail "missing $doc"
  fi
done

# 令牌校验：文档/ADR/Worker 源码需声明鉴权。
if ! grep -q 'Authorization: Bearer' "$root/docs/feedback-relay.md"; then
  fail "docs/feedback-relay.md missing 'Authorization: Bearer'"
fi
if ! grep -q '401' "$root/docs/decisions/ADR-0008-feedback-relay.md"; then
  fail "ADR-0008 missing 401 token check description"
fi
worker_src="$root/services/feedback_relay/src/index.js"
if [ -f "$worker_src" ]; then
  if ! grep -q 'APP_TOKEN' "$worker_src"; then
    fail "worker src missing APP_TOKEN validation"
  fi
  if ! grep -q '401' "$worker_src"; then
    fail "worker src missing 401 unauthorized handling"
  fi
else
  fail "missing services/feedback_relay/src/index.js"
fi

if [ "$failed" -ne 0 ]; then
  exit 1
fi

echo "OK: feedback relay workflow, deploy script, worker config, token check and docs checks passed"

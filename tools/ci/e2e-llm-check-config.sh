#!/usr/bin/env bash
# E2E / LLM 用户视角 的模型配置预检（workflow 在起模拟器前调用）。
#
# LLM_E2E_API_KEY 只来自 GitHub Secrets；LLM_E2E_BASE_URL / LLM_E2E_MODEL 来自
# repository vars。缺配置时 fail-fast，明确指出缺哪一项；只报变量名，不打印值。
set -uo pipefail

missing=""
if [ -z "${LLM_E2E_API_KEY:-}" ]; then
  missing="${missing}LLM_E2E_API_KEY（GitHub Actions Secret）、"
fi
if [ -z "${LLM_E2E_BASE_URL:-}" ]; then
  missing="${missing}LLM_E2E_BASE_URL（Repository Variable）、"
fi
if [ -z "${LLM_E2E_MODEL:-}" ]; then
  missing="${missing}LLM_E2E_MODEL（Repository Variable）、"
fi

if [ -n "$missing" ]; then
  echo "::error title=LLM E2E 配置缺失::缺少配置：${missing%、}。请在仓库 Settings → Secrets and variables → Actions 配置后重跑。"
  exit 1
fi

echo "LLM E2E 配置检查通过：LLM_E2E_API_KEY / LLM_E2E_BASE_URL / LLM_E2E_MODEL 均已配置（不打印值）。"

#!/usr/bin/env bash
# E2E / LLM 用户视角 的 Windows 桌面执行脚本（workflow 的 bash 步骤入口）。
#
# 与 tools/ci/e2e-llm-run.sh 同骨架：Windows 的 bash 步骤直接以 bash 单行调用
# 本脚本，整段逻辑收在这里。
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
bash "$repo_root/tools/ci/e2e-llm-check-config.sh" || exit 1

workspace="${GITHUB_WORKSPACE:-$repo_root}"
artifact_dir="${E2E_ARTIFACT_DIR:-e2e-artifacts}"
case "$artifact_dir" in
  /*) ;;
  *) artifact_dir="$workspace/$artifact_dir" ;;
esac

OUT_DIR="$artifact_dir/llm/${GITHUB_RUN_ID:-local}"
mkdir -p "$OUT_DIR/logs"

cd "$repo_root" || exit 1
dart run tools/e2e_llm/run_e2e.dart \
  --goal "${E2E_GOAL:-新店开张：从首次启动到第一笔收银}" \
  --max-steps "${E2E_MAX_STEPS:-30}" \
  --max-minutes "${E2E_MAX_MINUTES:-20}" \
  --agent-cli "${LLM_E2E_AGENT_CLI:-claude}" \
  --output-dir "$OUT_DIR" \
  --device windows 2>&1 | tee "$OUT_DIR/logs/run.stdout.log"
exit "${PIPESTATUS[0]}"

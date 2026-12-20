---
schema: gc.build.implementation-summary.v1
workflow:
  id: wpt-p4vd0
  formula: do-work
methodology:
  pack: gascity
  name: build-basic
producer:
  formula: do-work
  stage: implement
  attempt: 1
status: approved
trace:
  upstream:
    - path: beads/wpt-19wtj
      hash: bead:wpt-19wtj
      ids: [REQ-001, REQ-002, REQ-003]
    - path: .github/workflows/build-windows.yml
      hash: sha256:dbe725640fa972a0f9dd3affea58e91404030e9cd05d4d440754fca87cc399fb
    - path: worktrees/wpt-19wtj
      hash: git:da4314f71bec52254f76d564b32d129430c21aed
  coverage:
    - id: REQ-001
      status: covered
    - id: REQ-002
      status: covered
    - id: REQ-003
      status: covered
---

# 实现总结：build-windows.yml 补 VC++ 运行库复制

| ID | Status |
| --- | --- |
| REQ-001 | covered |
| REQ-002 | covered |
| REQ-003 | covered |

## Summary

修复 Edge / Windows / Windows installer 复用 `.github/workflows/build-windows.yml` 时「Check release PE dependency closure」报 `VC++ runtime files missing from release: MSVCP140.dll, VCRUNTIME140.dll, VCRUNTIME140_1.dll` 的问题。在「Stage VC++ 2015-2022 x64 runtime」步骤的 `download-vc-redist.ps1` 之后，与 ci.yml 相同，把 `$env:RUNNER_TEMP/windows-redist/runtime/*` 复制到 `apps/pos_app/build/windows/x64/runner/Release/runtime`。实现提交 `da4314f`（基于 origin/main `0d293de`，1 文件 +2）。

## Intended Behavior

`build-windows.yml` 的「Stage VC++ 2015-2022 x64 runtime」步骤在下载 VC++ redistributable 后创建 `apps/pos_app/build/windows/x64/runner/Release/runtime` 并复制其中运行库文件；后续「Check release PE dependency closure」能找到 `MSVCP140.dll`、`VCRUNTIME140.dll`、`VCRUNTIME140_1.dll` 等 requiredRuntime 文件并通过，Smoke test 与 build-installer 可用，Edge / Windows / Windows installer 通过，Edge / Publish pre-release 不再 skipped。

## Changed Files

- `.github/workflows/build-windows.yml`：在「Stage VC++ 2015-2022 x64 runtime」步骤的 `run` 块中新增两行（+2）：
  - `New-Item -ItemType Directory -Force "apps/pos_app/build/windows/x64/runner/Release/runtime" | Out-Null`
  - `Copy-Item "$env:RUNNER_TEMP/windows-redist/runtime/*" "apps/pos_app/build/windows/x64/runner/Release/runtime" -Force`
- 实现提交：`da4314f71bec52254f76d564b32d129430c21aed`（基于 `origin/main` `0d293de99f0d4754f42c72e474da84bc30a4a354`）。

## Verification

- 首个验证命令：`PYTHONPATH=/Users/srackhalllu/Library/Python/3.9/lib/python/site-packages python3 -c "import yaml; yaml.safe_load(open('.github/workflows/build-windows.yml')); print('YAML OK')"` → PASS（YAML 解析成功，Stage 步骤包含两条 runtime 复制语句）。
- 首个验证命令：`bash tools/ci/check-version-parse.sh` → PASS（app version parse checks passed）；`bash tools/ci/check-workflow-sha.sh` → PASS（workflow source_sha checks passed）。
- 首个验证命令：`git diff --check` → PASS（无空白错误）。
- 最终证明命令：`GC_BEAD_ID=wpt-lk5m2 .gc/scripts/checks/build-artifact-valid.sh` → PASS（build artifact valid: schema=gc.build.implementation-summary.v1）。

## Remaining Risks

- 本地 macOS 环境无法实际执行 Windows GitHub Actions 工作流；需合入后由 Edge / Windows / Windows installer 跑通验证（验收要求 CI 四检全绿）。
- 若 `download-vc-redist.ps1` 未来更改 runtime 目录布局，本复制行需同步调整。

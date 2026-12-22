# tools/e2e_llm — LLM 用户视角 E2E（CLI 驱动）

`E2E / LLM 用户视角` workflow 的编排与底层工具：在 GitHub Actions 的 Android 模拟器上
启动真实 App，由 **Claude Code CLI（`claude -p`，首选）或 Codex CLI（`codex exec`）**
自己读界面语义树 + 截图，自主决定每一步点击/输入并走完整流程。
**不是固定脚本回放**：没有写死的步骤，只有「角色 + 目标」。也**不在 Dart 里自写 LLM 调度循环**：
CLI 是 agent，Dart 只提供它用 Bash 调用的底层工具。

只用 `dart:io`（WebSocket + HttpClient），无第三方依赖。

## 平台支持

- Android（移动端主平台）：`--device emulator-5554`，截图走 `adb -s <device> exec-out screencap -p`（原路径，`Platform.isAndroid` 守卫）。
- Windows（桌面端主平台）：`--device windows`；`e2e_tool.dart` 在 `Platform.isWindows` 时走 Flutter Widget Inspector 服务扩展截图（`ext.flutter.inspector.getRootWidget` 取根节点 valueId → `ext.flutter.inspector.screenshot` 取 PNG base64），不依赖宿主桌面句柄；`run_e2e.dart` 在 Windows 下以 `runInShell: true` 启动 `flutter` 与 agent CLI（.cmd shim），并给 `buildCliPrompt` 传 `platformLabel: 'Windows 电脑'`。
- Flutter 版本：e2e-llm workflow 两个 job 显式固定 3.49.0-0.1.pre（`ext.flutter.accessibility.*` 3.49.0-0.1.pre 起才有；`.fvmrc` 的 3.41.9 没有）。

## 文件

| 文件 | 作用 |
| --- | --- |
| `run_e2e.dart` | 编排入口：启动 `flutter run --machine` → VM Service → 写状态文件 → 调 agent CLI → 汇总 report.md/report.json/run-meta.json |
| `e2e_tool.dart` | 供 CLI 用 Bash 调用的底层工具：`observe`（截图+读语义树）、`act tap/input/scroll/back/wait/done`（注入动作 + 追加 trajectory） |
| `vm_service_client.dart` | 极简 VM Service JSON-RPC 客户端（WebSocket）与 evaluate 库查找 |
| `semantics.dart` | 语义树归一化：合成 transform 的绝对中心坐标 + 给 LLM 的文本摘要 |
| `prompt.dart` | CLI 提示词（角色 + 目标 + 工具用法 + 预算 + report.agent.json 约定） |
| `report_writer.dart` | report.md（四个固定小节）、report.json、run-meta.json |
| `file_issue.dart` | GitHub Issue 创建脚本：从 `report.json` 为每条发现创建 GitHub Issue（`--dry-run` 只打印不创建） |
| `followup.dart` | 城市 triage 工具：把 `report.json` 渲染成 `e2e-followup-<run_id>.md` triage 记录清单（只读，不开 PR） |
| `goals/*.md` | 12 个走查目标：new-store-first-sale / returns / stock-shift-report / blank-slate-explore / pairing-sync / feedback / barcode-sample / first-shift / backup-restore / offline-checkout / daily-store-life / first-use |

## 运行

```bash
dart run tools/e2e_llm/run_e2e.dart \
  --goal "新店开张：从首次启动到第一笔收银" \
  --max-steps 30 --max-minutes 20 \
  --agent-cli claude \
  --output-dir e2e-artifacts/llm/<run_id> \
  --device emulator-5554
```

- 需要 emulator 已启动、`adb` 在 PATH、且已安装 agent CLI（GitHub Actions 的
  `E2E / LLM 用户视角` 负责装固定版本的 `@anthropic-ai/claude-code` / `@openai/codex`）。
- Windows 桌面（`--device windows`）：由 `tools/ci/e2e-llm-windows-run.sh` 调用；截图走
  Flutter Widget Inspector 服务扩展（`getRootWidget` → `screenshot`，结果在 JSON-RPC 响应的 `result` 键），提示词平台描述为「Windows 电脑」，
  `run_e2e.dart` 在 Windows 下用 `runInShell: true` 启动 `flutter` 与 agent CLI。
  Claude CLI 的 `--allowedTools` 只传一次（`Bash(dart run tools/e2e_llm/e2e_tool.dart:*)` + `Read` + `Write`），
  Windows 下 prompt 走 stdin（runInShell 的 cmd 命令行带多行 prompt 会截断后续参数）。
- `E2E / LLM 用户视角` workflow 通过 `tools/ci/e2e-llm-run.sh` 调本脚本，并在起模拟器前用
  `tools/ci/e2e-llm-check-config.sh` 预检 `LLM_E2E_API_KEY` / `LLM_E2E_BASE_URL` / `LLM_E2E_MODEL`（缺项 fail-fast 指明缺项）。
- `run_e2e.dart` 自己 `flutter run --machine -d <device>`（在 `--app-dir`，默认 `apps/pos_app`），
  从 `app.debugPort` 事件取 `wsUri` 连 VM Service；也可用 `--vm-uri ws://...` 接已有实例。
- 环境变量：`LLM_E2E_API_KEY`（只来自 GitHub Secrets）、`LLM_E2E_BASE_URL`、`LLM_E2E_MODEL`
  （repository vars），`LLM_E2E_AGENT_CLI`（`claude`/`codex`）。`run_e2e.dart` 把它们映射成
  CLI 的 provider 环境变量（Claude：`ANTHROPIC_*`；Codex：`OPENAI_*`）。**日志不打印 key**
  （`AgentLogger.redact` 兜底）。
- `--goal` 可传自然语言文本，也可以传 `goals/*.md` 文件路径。

## CLI 与工具的契约

`run_e2e.dart` 把 VM Service 地址、isolate/library、输出目录与预算写到状态文件，并把路径
经 `E2E_LLM_STATE_FILE` 环境变量传给 CLI。CLI 的提示词要求它：

1. 先 `dart run tools/e2e_llm/e2e_tool.dart observe` 读语义树 + 截图（用 Read 看 PNG）。
2. 再 `dart run tools/e2e_llm/e2e_tool.dart act <tap|input|scroll|back|wait|done> ...` 执行单个动作；
   每 act 一次计 1 步，`e2e_tool.dart` 在超预算时提示并停。
3. 走查结束用 Write 写 `report.agent.json`（四固定小节 + summary，含 `design_questions` 数组与顶层 `design_conclusion` 结论对象）。
   `design_questions` 每项 title/why/steps/repro；`design_conclusion` 为 `{verdict, complexity, reason}`（判定口径见 `docs/e2e.md`「设计/体验结论判定口径」）。

`e2e_tool.dart` 复用 `vm_service_client.dart` + `semantics.dart` 读语义树、用
`WidgetsBinding.instance.handlePointerEvent` 注入点击/滚动、用 `flutter/textinput` 频道注入文本。

## 产物（`--output-dir`）

- `trajectory.jsonl` — 每一步的 thought / action / result / screenshot
- `screenshots/step-NNN.png` — 每一步的截图（仅截图成功时生成；失败时 observe 输出「截图：不可用」并给出原因与重试命令，不写 `last_screenshot` 路径）
- `observations/step-NNN.json|txt` — 每一步的语义树（原始节点 JSON + 摘要文本）
- `report.agent.json` — CLI 写下的最终报告（四数组 + summary + `design_conclusion`）
- `report.md` — 四固定小节：`## 建议固化的路径`、`## 过期应删的用例`、`## 应修的缺口`、`## 设计/体验质疑`（+ `## 未验证`）
- `report.json` — 同四数组（每项 title/why/steps/repro）+ summary + unverified + 顶层 `design_conclusion`（`{verdict, complexity, reason}`）
- `run-meta.json` — run_id、sha、model、agent_cli、goal、start/end、steps_used、outcome
- `logs/run.log` — 脱敏后的运行日志（无 key）

## 未验证

摄像头真扫码不作为 E2E 的验收项：用模拟条码数据代替（在扫描结果入口注入条码样本）；
蓝牙、打印机等实体硬件：未验证（模拟器无对应硬件）。报告固定列出「未验证」项。

## 城市 triage：GitHub Issue 入口

走查结束后，LLM 用户视角 E2E 只负责把问题说清楚：report.md / report.json 记录现象、步骤、证据、复现，报告交回城市（Gas City）后逐条建 GitHub Issue。用 `file_issue.dart` 从 `report.json` 为每条发现创建 GitHub Issue：

「设计/体验质疑」的固定定义：LLM 用户视角 E2E 报告对流程设计或体验的质疑，落在 `design_questions` 字段与 `## 设计/体验质疑` 固定小节；全链路：report → file_issue → triage → loop-records。

```bash
dart run tools/e2e_llm/file_issue.dart e2e-artifacts/llm/<run_id>/report.json \
  --run-url https://github.com/<owner>/<repo>/actions/runs/<run_id>
```

- 每条发现（`suggested_paths` / `obsolete_cases` / `gaps`）一条 Issue；标题 `[LLM 用户视角] ...`，正文六要素（run 链接、场景卡/平台、现象、步骤、复现、证据），标签 `source:llm-user-perspective｜LLM 用户视角来源` + `needs-triage｜待分诊`，带去重标记；`--dry-run` 只打印不创建。
- 也可用 `.github/ISSUE_TEMPLATE/llm_user_perspective.yml` 模板手工提交。
- 分诊：用 `github-issue-triage` + `docs/e2e/llm-issue-triage-rubric.md`，先按 report 的 steps 在 main 上独立复现（issue-triager）→ 按固定 verdict / priority / recommended_next_action 词表判定 → 按词表映射处理 → 关闭前必须评论解释（即使 not_a_bug）→ 判定与后续记 `docs/e2e/loop-records.md`。
- `followup.dart` 可把 `report.json` 渲染成 `e2e-followup-<run_id>.md` 记录清单：`dart run tools/e2e_llm/followup.dart <report.json> --run-url <url>`；输出默认与 `report.json` 同目录（`--out` 可改），只读 `report.json` 与同目录 `run-meta.json`，不改仓库、不开 PR；`--run-url` 缺省时按 `GITHUB_SERVER_URL` / `GITHUB_REPOSITORY` / `GITHUB_RUN_ID` 拼，拼不出就留空待人工补。
- 流程见 `docs/e2e.md` 的「LLM 用户视角 E2E 报告 → 城市 triage」。
- 离线自检：`dart run tools/e2e_llm/self_check.dart` 覆盖 report 渲染与 followup 生成。

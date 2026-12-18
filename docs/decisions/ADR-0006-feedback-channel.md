# ADR-0006: 用户反馈渠道（无服务端、本地导出、GitHub Issue 人工整理）

- **状态**: Accepted
- **日期**: 2026-12-13
- **决策人**: mayor（Phase 6「用户反馈渠道」计划，requirements 已批准）
- **相关**: `docs/feedback.md`、`docs/feedback/triage-rubric.md`、`.github/ISSUE_TEMPLATE/user_feedback.yml`

> 后续变更：Phase 9 已移除复制按钮，发送反馈与导出反馈包统一为 ZIP；图片在线提交见 [ADR-0009](./ADR-0009-feedback-images.md)。本 ADR 的 Phase 6 描述保留为历史记录，以当前 requirements 与 ADR-0009 为准。

## 背景

旺铺通面向小微商户，第一版没有云端多店、账号体系与后台服务。用户（老板/店员）遇到问题或想提建议时，需要一个上手成本低、离线可用的反馈渠道；工程侧则需要一个可执行、可追溯的问题队列。

账目与经营数据高度敏感：反馈材料不能包含顾客信息、账目明细、商品名称、密钥或完整店铺 ID。若为反馈单独建设服务端，既超出第一版范围，也带来数据合规与运维负担。

## 决定

1. **无服务端**：第一版不建设任何反馈收集服务端、账号体系或自动遥测通道；反馈内容只在设备本地生成与保存。
2. **本地导出**：应用内「设置 → 意见反馈」生成 Markdown 反馈包，支持「发送反馈」（系统分享）、「复制」与「导出反馈包」；反馈类型包含问题、建议、使用咨询与其他四类；可附加最多 3 张图片（相册/文件选择、预览与删除），系统分享与导出反馈包会携带图片附件，导出时在 Markdown 同目录写入附件副本；分享不可用时回退为复制或保存文件。
3. **诊断包脱敏与可预览**：诊断包只包含应用版本与构建提交、平台/系统版本、处理器数、设备型号（平台可获取时）、店铺身份短哈希（`store_id` / `device_id` 仅 SHA-256 前 12 位）、拓扑档位与设备角色、同步状态摘要、脱敏后的最近日志；不含顾客信息、账目明细、商品名称、密钥与完整 `store_id` / `device_id`；提供完整反馈包预览（含最近日志与附件清单），提交前可预览、可关闭。设备型号采集异步执行，避免设置页首开阻塞。
4. **GitHub Issues 为唯一可执行队列**：外部反馈由内部支持或实施人员按 `.github/ISSUE_TEMPLATE/user_feedback.yml` 整理为 Issue；问题类由 `github-issue-triage` 按 `docs/feedback/triage-rubric.md` 分诊（verdict / priority / needs_info），建议类打 `enhancement｜功能增强` 标签由产品评估。
5. **联系方式可选**：仅用于回访确认，不进入诊断包，不作为必填项。

## 理由

- 第一版坚持离线优先与最小交付；为反馈引入服务端会扩大范围、增加运维与隐私风险。
- 本地生成 + 用户主动导出，让用户完全掌控提供哪些信息，隐私边界最清晰。
- GitHub Issues 与代码同源，天然具备编号、标签、搜索、关联提交与关闭原因，无需额外系统。
- 统一的 Issue 表单与分诊 rubric 能保证外部反馈进入工程队列后的一致性，避免信息缺失与重复分诊。

## 后果与风险

- **无自动遥测**：问题发现依赖用户主动反馈与内部转交；需要保证反馈入口可达，并在门店培训中说明反馈方式。
- **人工整理成本**：外部反馈到 Issue 的转交与整理由支持/实施承担，需按 `docs/feedback.md` 执行；量大时可评估内部轮值。
- **信息可能混入敏感内容**：用户可能粘贴顾客信息或金额，整理与分诊时必须按隐私边界检查并脱敏。
- **图片附件需人工转交**：应用内图片最多 3 张，随分享/导出携带；转 Issue 时需按需上传，大图会增加转交与存储成本。
- **依赖 GitHub**：Issue 模板需位于默认分支才生效；仓库权限与外部反馈转交流程需维护者配置。
- **needs_info 往返**：信息不足的反馈需要向用户二次收集，处理周期可能变长。

## 验证方式

- `.github/ISSUE_TEMPLATE/user_feedback.yml` 通过 YAML 解析（`python3 -c "import yaml, pathlib; yaml.safe_load(pathlib.Path('.github/ISSUE_TEMPLATE/user_feedback.yml').read_text())"`），且包含类型、描述、复现步骤、诊断信息、联系方式字段与隐私确认。
- `docs/feedback.md` 覆盖用户侧流程、内部整理流程与隐私边界；`docs/feedback/triage-rubric.md` 覆盖 verdict/priority 映射与 needs_info 判定。
- 应用侧反馈页与诊断包由 Phase 6 其他任务实现并测试；首个真实反馈按本流程走通一次「反馈包 → Issue → 分诊」闭环，并复盘字段与 rubric 是否够用。

## 参考

- `plans/offline-pos/requirements.md` 第 10 节「用户反馈渠道（Phase 6）」
- `docs/feedback.md`
- `docs/feedback/triage-rubric.md`
- `.github/ISSUE_TEMPLATE/user_feedback.yml`

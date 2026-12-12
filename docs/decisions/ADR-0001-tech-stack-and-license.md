# ADR-0001: 技术栈与许可证

- **状态**: Accepted
- **日期**: 2026-12-12
- **决策人**: mayor（自行研究并决策，用户已确认路线）
- **相关**: `plans/offline-pos/requirements.md`、`plans/offline-pos/implementation-plan.md`

## 背景

旺铺通是面向零售小店的离线优先收银系统，第一版覆盖单机档、同店多机档、店主机档；平台为 Android + HarmonyOS NEXT 首发，Windows 后续，iOS/macOS 后续可选。团队规模小，必须优先保证长期稳定、少维护、少踩框架坑。核心复杂度在事件账本、SQLite 存储和局域网同步，不在 UI。

## 候选方案

| 方案 | 优势 | 劣势 |
|---|---|---|
| **Flutter + Dart** | 成熟度最高（10 年+、181k stars）；Android/iOS/Windows/macOS 官方支持；鸿蒙有 CPF-Flutter 官方解决方案（已适配 5 个版本、250+ 三方插件）；一套代码覆盖全平台；插件生态最全 | 包体积 20～50MB；鸿蒙适配版本比上游晚约 4～6 个月；鸿蒙端需真机验证 |
| KMP + Compose Multiplatform | JetBrains 官方，Android/iOS/桌面成熟；Kotlin 共享核心 | 鸿蒙 CPF-KMP-CMP 2026-09 才首版（仅 3 个月）；鸿蒙端 SQLite/相机/打印插件生态薄 |
| KMP + Kuikly | 腾讯量产验证，鸿蒙原生渲染，包体小 | 不支持 Windows；SQLite/相机/打印基本靠社区小仓库；生态规模小 |
| React Native | 生态较大 | Windows/鸿蒙适配碎片化，两端成熟度不足 |
| ArkUI-X | 华为官方 | 仅鸿蒙/Android/iOS，无 Windows；ArkTS 生态窄 |
| MyGo / CPUI / GPUI | 桌面端包体小、性能有趣 | 均为桌面框架，不支持鸿蒙；项目过新（MyGo 2026-09、CPUI 2026-11） |

## 决定

1. **技术栈：Flutter + Dart**。核心逻辑写成纯 Dart 包（`ledger_core`），不依赖 Flutter；Flutter 只做 UI 与平台适配层。
2. **许可证：Apache-2.0**。保留未来将新版本闭源销售的主动权；不选 AGPL。

## 理由

- 按长期稳定性、性能、可用性三项加权评估，Flutter 得分最高（4.85/5，KMP+CMP 3.9，KMP+Kuikly 3.35）。
- 鸿蒙：Flutter for OpenHarmony 是华为 CPF-Flutter 官方解决方案，已适配 3.7.12/3.22.0/3.27.4/3.35.7/3.41.9，并有配套插件库和 250+ 三方库适配，不是无来源的社区 fork。
- Windows：Flutter 官方桌面支持，后续不需要另写一套 UI。
- 性能：POS 属于简单 UI + 原生 SQLite + 相机扫码，不是 Flutter 的弱项场景；包体 20～50MB 对小店可接受。
- 许可证：AGPL 会限制未来闭源决定；Apache-2.0 允许版权方对后续版本采用商业许可，同时保留开源版本的传播价值。

## 后果与风险

- 鸿蒙 Flutter-OH 版本滞后上游 4～6 个月：固定使用一个经过验证的稳定版本，季度升级并回归测试。
- 鸿蒙插件（相机、SQLite、局域网）需真机 spike 验证；不通过则按备选顺序评估 KMP+CMP / Kuikly。
- 包体积大于 Kuikly，但业务上可接受；通过 ABI 拆分、AAB、资源瘦身控制。
- Windows 端硬件接入（USB 扫码枪、ESC/POS 打印、钱箱）需要平台适配层和 FFI/插件工作。
- iOS/macOS 保留 Flutter 编译能力，第一版不做签名与发布。

## 验证方式

Phase 0 鸿蒙真机 spike，通过标准：

- 扫码成功率 ≥98%，中位识别延迟 ≤300ms
- 单事件 SQLite 写入 ≤50ms；1 万条事件投影重建 ≤2s
- 双机 1000 条事件局域网同步 ≤5s
- Release 包 ≤40MB（Android arm64）/ ≤50MB（HAP）
- 中端机冷启动 ≤2s；列表 ≥58fps；内存峰值 ≤200MB
- 2 小时连续操作无崩溃/ANR

## 参考

- 华为跨平台框架官方文档（Flutter for OpenHarmony / KMP/CMP for OpenHarmony）
- CPF-Flutter 社区 2026 Q2 报告与 3.41.9-ohos 解读
- Kuikly 仓库与组件生态：https://github.com/Tencent-TDS/KuiklyUI
- Flutter 官方 App Size 工具：https://docs.flutter.dev/tools/devtools/app-size

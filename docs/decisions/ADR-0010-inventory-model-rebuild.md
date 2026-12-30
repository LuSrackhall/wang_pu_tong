# ADR-0010: 库存模型重构——不固定换算、实点拆箱、数量与成本分离（废弃 W1–W4 包装形态）

- **状态**: Accepted
- **日期**: 2026-12-22
- **决策人**: mayor（按 2026-12-22 用户最新口径，wpt-mq124 独立复核报告）
- **相关**: `docs/product-package-template.md`、`plans/offline-pos/build/packaging-hierarchy/design.md`、`packages/ledger_core/lib/src/event.dart`、`packages/ledger_core/lib/src/projections/product_projection.dart`、`apps/pos_app/lib/features/products/packaging_tree_page.dart`、`apps/pos_app/lib/features/product_package/domain/product_package_v2.dart`、`apps/pos_app/lib/features/reports/domain/report_models.dart`、`apps/pos_app/lib/features/reports/domain/report_exporter.dart`

## 背景

main 当前的库存模型是 W1–W4 包装形态：商品档案用包装树 + `form_qty` 把上下级形态固定换算（`docs/product-package-template.md:40-68`），库存按 `leaf_qty` 折算（`apps/pos_app/lib/features/stock/data/stock_repository.dart:193-236`）；W1–W3 = #140 30dce90，W4 = #141 c3b4240，另有 8 个 packaging/barcode 事件类型与 3 个 packaging record 类等配套。

2026-12-22 用户最新口径：应用在快速迭代期、没有用户，从底层完全重构——与已上线 W1–W4 包装形态模型的硬冲突只当重构范围/工作量，不做兼容、无数据迁移。库存模型采用「不固定换算、实点拆箱、数量与成本分离」的新口径。

wpt-mq124《产品评估：库存/进价/成本设计口径独立复核》结论：方向合理、值得做——把库存的不变量放在「现场实点」这一物理事实，而不是「1 箱 = N 瓶」的约定；报告同时点出必须补齐的定义与边界：库存单位 = 条码 + 单位、一货多码归属、拆箱配对、跨商品拆箱原子事件 + 授权留痕、退货回库存、负库存、多设备并发。

## 选项

| 选项 | 内容 | 评价 |
|---|---|---|
| A. 沿用 W1–W4 包装形态（包装树 + 固定换算） | 已上线 #140/#141：`form_qty` 把 1 个上级形态换算为 N 个下级形态，库存按 `leaf_qty` 折算 | 不采纳：把「1 箱 = N 瓶」写死在档案，包装规格或供应商批次一变就全链账实不符，且要维护包装树/换算表 |
| B. 行业常见 UoM 换算组 | Square、Lightspeed、NetSuite、SAP、银豹/美团/思迅等；拆零多为固定换算自动扣，也有手动拆零单（银豹组装拆包、Lightspeed OnSite Break Apart） | 有先例；但同样把可变事实固定死，按实点 N 少见但可行 |
| C. 不固定换算、实点拆箱、数量与成本分离 | 库存单位 = 条码 + 单位，按库存单位计数，不做任何固定换算；拆箱走独立「拆箱单」原子事件；数量与成本分离 | 采纳：真实、可审计、结构极简、无长期换算维护；代价是操作多一步、无单一总量 |

行业对标参考：入门级 POS 多按条码单一库存单位（Shopify/WooCommerce 原生无换算，Square stock conversion 属付费）；中高阶有 UoM 换算组；成本多为商品档案可选字段（Square unit cost、Shopify cost per item、Lightspeed average cost、银豹进货价）。方向有先例，但「只计数量/不录进价」非唯一主流，宜定成默认简、可选进阶。

## 决定

1. **库存单位 = 条码 + 单位**：库存按库存单位计数、不做任何固定换算——不存换算系数、不自动拆箱，箱记箱、瓶记瓶，每个库存单位独立记账、独立余额。
2. **拆箱走独立「拆箱单」原子事件**：源库存单位 → 目标库存单位、实点 N、operator_id、time、note。一条事件同时完成两端变动（源库存单位 −1、目标库存单位 + 实点 N）并进入库存流水。拆箱两端必须属于同一同款组（`groupId`）且存在 active 的可拆配对；不做跨商品拆箱。日常拆箱只记录操作人，不要求授权人、管理授权码（#158）。
3. **数量与成本分离**：进货单只记实付总额（可选），成本核算为可选模块，不设商品固定进价/每瓶成本。
4. **W1–W4 包装形态全部废弃**：
   - #140 30dce90：63 files，+9,084/−1,701；#141 c3b4240：25 files，+3,094/−60；合计 88 files / ~12,178 行（+12,178/−1,761）；
   - 8 个 packaging/barcode 事件类型：`packages/ledger_core/lib/src/event.dart:29-36`、schema:466-541（`event.dart:466-541` 的 payload schema）；
   - 3 个 packaging record 类：`packages/ledger_core/lib/src/projections/product_projection.dart:172`（PackagingFormRecord）、`:319`（PackagingEdgeRecord）、`:453`（BarcodeBindingRecord）；
   - 包装树页面（`apps/pos_app/lib/features/products/packaging_tree_page.dart`，717 行）、CSV v2（`apps/pos_app/lib/features/product_package/domain/product_package_v2.dart`，344 行）、包装形态销售与库存报表等（`report_models.dart:224`、`report_exporter.dart:28-30`）；
   - 无用户、无数据迁移：ledger_sqlite 的 packaging 表/迁移/projection_store 一并清，可整库重来。
5. **最小关联与同批补齐**：保留最小「条码→单位」「可拆配对」两关联（不引入固定换算/包装树/进价字段）；一货多码归属同一货品；退货回库存（commitReturn 写 stock.moved）、负库存规则、多设备并发原子校验同批补；无换算时报表按形态分列，不得造假汇总。
6. **实施顺序**：先回退/废弃 W1–W4 → 库存单位 + 拆箱单 → 进货单 + 可选成本 → 测试/E2E 重写。本 ADR 只定口径，不改代码；实施由后续 requirements / implementation plan 承接。

## 理由

- **不变量选对**：按条码实收实发（更准确是「条码 + 单位 = 库存单位」）、箱记箱、瓶记瓶，不依赖任何固定换算常量，不会因包装规格变动或供应商批次不同造成全链账实不符。
- **拆箱单是显式、可审计的物理事件**：箱 −1、现场实点瓶数 N、瓶 +N、留痕（operator_id / authorized_by / time / note）；实点与预期本身的差就是证据，不靠暗折算吞差。
- **数量与成本分离**：库存数量只服务现场；进货单只记实付总额（可选），不做商品固定进价/每瓶成本，精细成本核算后置为可选模块，避免平均成本口径反过来污染数量。
- **结构极简**：商品档案只有名称、条码、单位、售价，无需建包装树/换算表，上手与培训成本最低。
- **优于常见固定换算**：常见 POS 的固定换算省操作、有单一总量，但把可变事实固定死，长期产生账实差异；本方案真实、可审计、无长期换算维护。在「无用户、快速迭代」前提下值得采用，可作为默认抽象；行业主流没这么做不代表不该这么做。

## 后果与风险

- **可用性（最大风险）**：每拆一箱要手动开「拆箱单」，比自动换算多一步；无换算给不出「合计多少瓶」的单一总量；依赖现场纪律与实点 N 的录入准确性。缓解：拆箱单扫码带出、库存不足时提示「先拆箱」、报表按形态分别列。
- **无换算的边界**：箱/瓶不可相加、算不出单品平均成本，报表只能按形态分列，不得造假汇总；没有毛利/单品平均成本，只有进货单实付总额，需另立可选成本模块。
- **仍需定义的设计**：一货多码归属、可拆配对（同货同规格）、跨商品拆箱原子事件 + 授权留痕、退货回库存（commitReturn 写 stock.moved）、负库存规则、多设备并发原子校验；负库存只标红不拦截、多设备并发拆同一箱可负需单事件原子与校验。
- **落地成本**：W1–W4 共 88 files / ~12,178 行，约 40 个 Dart 文件引用 packaging（包装树页面 717 行、CSV v2 344 行、product_projection.dart 1902 行）；一次性重写约与 W1–W4 同体量，中高、可控。无用户 ⇒ 无数据迁移，ledger_sqlite 的 packaging 表/迁移/projection_store 可整库重来；分阶段：先回退/ADR → 库存单位 + 拆箱单 → 进货单 + 可选成本 → 测试/E2E。
- **不做兼容**：与 W1–W4 的硬冲突按重构范围处理，不保留兼容层，旧 W1–W4 数据不保留。

## 验证方式

- 本 ADR 只新增文档、不改代码；评审以本文件文本为准。
- 落地后的验收（在后续 requirements / implementation plan 中细化，验证一律走 GitHub Actions 公共 runner）：
  - 全量测试断言无固定换算：无换算系数、无自动拆箱，库存流水按库存单位增减；
  - 「拆箱单」一条原子事件：源库存单位 −1、目标库存单位 + 实点 N，含 operator_id、authorized_by、time、note，并在库存流水可查；
  - 8 个 packaging/barcode 事件类型、3 个 packaging record 类、包装树页面、CSV v2、包装形态销售与库存报表等 W1–W4 残留全部删除；
  - 商品档案无固定进价/每瓶成本字段，进货单只记实付总额（可选），成本核算为可选模块；
  - 全量 flutter test 与固定 E2E 重写为拆箱单场景后全绿。

## 参考链接

- wpt-mq124《产品评估：库存/进价/成本设计口径独立复核》报告（notes 全文）
- `docs/decisions/ADR-0009-feedback-images.md`（上一号 ADR）
- `docs/product-package-template.md:40-68`
- `plans/offline-pos/build/packaging-hierarchy/design.md`
- `packages/ledger_core/lib/src/event.dart:29-36`、`:466-541`
- `packages/ledger_core/lib/src/projections/product_projection.dart:172/319/453`
- `apps/pos_app/lib/features/stock/data/stock_repository.dart:193-236`
- `apps/pos_app/lib/features/checkout/application/checkout_controller.dart:30-33/108-121`
- `apps/pos_app/lib/features/reports/domain/report_models.dart:224`
- `apps/pos_app/lib/features/reports/domain/report_exporter.dart:28-30`
- PR #140：https://github.com/LuSrackhall/wang_pu_tong/pull/140
- PR #141：https://github.com/LuSrackhall/wang_pu_tong/pull/141
- 提交 30dce90：https://github.com/LuSrackhall/wang_pu_tong/commit/30dce90
- 提交 c3b4240：https://github.com/LuSrackhall/wang_pu_tong/commit/c3b4240

# 固定 E2E 套件（apps/pos_app/integration_test）

Flutter `integration_test` 驱动的固定 E2E：**真实 App + 真实 SQLite 账本**
（`getApplicationSupportDirectory()/wang_pu_tong_ledger.db`），不 override 任何
provider、不用内存 mock。

真正运行在 GitHub Actions 的 `E2E / Android`（ubuntu-latest + KVM + Android
模拟器）。本机没有 Android SDK/AVD 时无法执行。

## 本地单跑

先启动 Android 模拟器（`emulator-5554`），然后：

```bash
cd apps/pos_app && flutter test integration_test -d emulator-5554
```

只跑某一条旅程：

```bash
cd apps/pos_app && flutter test integration_test/j01_first_launch_store_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j02_product_catalog_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j03_checkout_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j04_returns_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j05_stock_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j06_shift_report_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j07_pairing_sync_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j08_feedback_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j09_barcode_sample_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j10_first_shift_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j11_settings_shift_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j12_reports_shift_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j13_host_recovery_picker_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j14_backup_host_recovery_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j15_owner_role_empty_ledger_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j15_offline_cash_sale_flow_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j16_unpaired_sync_discrepancy_empty_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j18_zero_stock_checkout_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j19_new_store_first_sale_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j20_packaging_cigarette_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j21_packaging_water_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j22_multi_unit_product_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j23_backup_export_share_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j24_backup_export_import_restore_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j25_backup_empty_state_entry_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j26_backup_range_export_audit_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j27_stock_unit_delete_test.dart -d emulator-5554
cd apps/pos_app && flutter test integration_test/j28_product_package_relations_test.dart -d emulator-5554
```

Windows 桌面端（`E2E / Windows`）不能一次跑多个 integration_test 文件（flutter/flutter#135673：第一个文件后 `Unable to start the app on the device`）——`tools/ci/e2e-windows-run.sh` 逐文件 `flutter test <file> -d windows --reporter expanded`。macOS 桌面端（`E2E / Apple`）同理，走 `tools/ci/e2e-apple-run.sh` 逐文件 `flutter test <file> -d macos --reporter expanded`；iOS 也走该脚本，由 `E2E_SHARD_INDEX`/`E2E_SHARD_COUNT` 按文件轮转分片（CI 分 2 片）。

## 目录

- `helpers/e2e_harness.dart` — `initE2EBinding()`（`IntegrationTestWidgetsFlutterBinding.ensureInitialized()`）、
  `resetLedger()`（每例前删 `wang_pu_tong_ledger.db` 及 `-wal`/`-shm`）、`launchApp(tester)`
  （调 `app.main()` + `pumpAndSettle()`）、`pumpUntilVisible(finder, timeout: 30s)`、
  `tapByText`、`enterText` 等稳定等待助手。
- `helpers/journey_driver.dart` — 跨旅程复用步骤（建店、建品、收银、断言金额）与
  编号截图：`JourneyDriver.step` 每步自动截（失败也留）。Android 用
  `IntegrationTestWidgetsFlutterBinding.instance.takeScreenshot('<journey>-<NN>')`
  写设备应用文件目录（workflow `adb pull` 回 `E2E_ARTIFACT_DIR/screenshots/<journey>/<NN>.png`）；
  Windows 等其它桌面端用 `captureImage()`（RepaintBoundary）直接写该目录；macOS 的 App
  Sandbox 写不了 `E2E_ARTIFACT_DIR`（Operation not permitted），也写应用容器
  `getApplicationSupportDirectory()/e2e-artifacts/screenshots/...`，由 `e2e-apple-run.sh` 拷回。
- `j01_first_launch_store_test.dart` — J1：首次启动 → 设置页创建店铺 → 店铺身份展示。
- `j02_product_catalog_test.dart` — J2：新建商品 → 商品详情 → 改价 → 停用/启用。
- `j03_checkout_test.dart` — J3：加购 → 改数量 → 改价 → 挂单 → 取单 → 结账 → 支付成功。
- `j04_returns_test.dart` — J4：结账 → 退货入口 → 选单 → 填写原因/授权人/PIN → 退款成功 → 退货记录。
- `j05_stock_test.dart` — J5：入库 → 出库 → 盘点 → 商品库存详情与流水。
- `j06_shift_report_test.dart` — J6：开班 → 现金销售 → 关班（应有/实收/差异）→ 日结/班结报表。
- `j07_pairing_sync_test.dart` — J7：设备配对页（身份/二维码/配对码校验/空列表）→ 同步状态空状态与跳转。
- `j08_feedback_test.dart` — J08：意见反馈 → 反馈历史；J8b 反馈草稿：填写文字与选图落盘（`FileSelectorPlatform.openFiles` 替身）→ 切走再回来恢复文字/图片/编号 → 挂起/新建/继续编辑互不覆盖 → 分享成功（`SharePlatform` 替身返回 `success`）默认不保留 → 草稿与附件缓存删除、「我的反馈」历史保留。
- `j09_barcode_sample_test.dart` — J9：模拟条码样本在扫描结果入口注入 → 条码加购 → 结账（摄像头真扫码不作为验收项）。
- `j10_first_shift_test.dart` — J10：首次开班（收银页入口）：无班次提示 → 开班弹窗 → 当前班次信息与关班。
- `j11_settings_shift_test.dart` — J11：设置 → 班次管理：当前班次卡片与历史班次列表。
- `j12_reports_shift_test.dart` — J12：报表 → 班结：进行中当前班次卡片完整字段（班次 UUID、操作员、开班现金、应有现金、实收现金、现金差异、申报差异、销售汇总、支付方式汇总）。
- `j13_host_recovery_picker_test.dart` — J13：设置 → 备份与恢复 → 换机到新设备：选择备份文件并恢复按钮 → 系统文件选择器入口 → 取消选择后停留本页、显示可恢复提示「已取消选择文件」、恢复按钮可点 → 再次点击才重新打开选择器。
- `j14_backup_host_recovery_test.dart` — J14：设置 → 备份与恢复 → 换机到新设备：新装空账本不出现 device_id 配置读取错误 → 非主收银机导出禁用提示 → 设为主收银机后导出可点。
- `j15_owner_role_empty_ledger_test.dart` — J15：设置 → 主收银机角色：新装空账本（无 device_id）角色 UI 正常渲染，不出现配置读取错误/重试态。
- `j15_offline_cash_sale_flow_test.dart` — J15：断网现金收银全流程：开班现金 0 → 建品 6901234567890/可乐/3.5 → 条码加购 → 现金结账 ¥3.50 → 日结 3.50/1 收/现金 3.50 → 班结应有现金 3.50。
- `j16_unpaired_sync_discrepancy_empty_test.dart` — J16：未配对设备离线收银 → 底部「报表」Tab → 「同步差异」Tab：断言「未发现同步差异」空状态、「待同步事件队列」卡片存在且无 seq 缺口条目。
- `j18_zero_stock_checkout_test.dart` — J18：新建商品不填初始库存 → 条码加购 → 收银行显示「库存不足：当前库存 0 件，本单 1 件，请先拆箱」→ 现金结账被拒绝 → 库存页仍 0 瓶、无负库存。
- `j19_new_store_first_sale_test.dart` — J19：新店首单主链路：首次启动提示未开班 → 开班现金 500 → 收银页空购物车点「新建商品」直销档 → 加购数量 2 → 现金结账 ¥7.00（收款流水号）→ 小票明细 → 库存 98 瓶 → 报表日结销售额/净销售 7.00、收银单 1、现金 7.00。
- `j20_packaging_cigarette_test.dart` — J20：拆箱单烟（中华（烟））：库存单位 条/盒/支、可拆配对 条→盒 / 盒→支 → 入库 10 条 → 拆箱单 条→盒 实点 10 → 9 条 / 10 盒 → 拆箱单 盒→支 实点 20 → 9 盒 / 20 支 → 拆箱单流水。
- `j21_packaging_water_test.dart` — J21：拆箱单水（娃哈哈（水））：库存单位 箱/瓶、可拆配对 箱→瓶（新增拆箱搭配门控：库存单位 <2 → =2）→ 入库 10 箱 → 拆箱单 箱→瓶 实点 24 → 9 箱 / 24 瓶 → 拆箱单 箱→瓶 实点 0 空箱全损 → 8 箱 / 24 瓶 → 拆箱单流水；补库存 Tab「拆箱单」入口当前库存与拆箱单必填项。
- `j22_multi_unit_product_test.dart` — J22：多单位商品：商品 Tab → 新建商品（条码 6900000000011、矿泉水、单位瓶、初始售价 2、初始库存 24）→ 商品详情 → 管理规格 → 添加规格（条码 6900000000028、单位箱、售价 48）→ 列表出现「条码 6900000000028 · 箱」及「售价 ¥48.00」。
- `j23_backup_export_share_test.dart` — J23：设置 → 备份与恢复 → 备份本机数据 →「设置备份密码」输入密码并确认 → 确定 → 断言 `backup-success-hint`「备份成功」、`backup-export-counts`「本次备份：商品 1 个 · 订单 0 笔 · 班次 0 个」与 `backup-export-result`「已备份 N 条记录 / 已保存在本机：…wptbak」→ 点 `backup-share`「分享/另存」→ share_plus 边界记录型替身收到该文件路径。
- `j24_backup_export_import_restore_test.dart` — J24：设置 → 备份与恢复 → 备份本机数据（设置密码并确认）→「设置备份密码」输入密码并确认 → 确定 → 断言 `backup-export-result` 与成功提示 →「从备份恢复」→ FileSelectorPlatform 边界记录型替身返回刚导出的 `.wptbak` → 输入同一密码 → 断言 `backup-import-report` →「最近导入批次」的 `backup-batch-<batchId>` 卡片出现导入记录。
- `j25_backup_empty_state_entry_test.dart` — J25：设置 → 备份与恢复 → 首次进入空态入口巡检：备份本机数据（标题 + 说明 + `backup-export-all`「备份本机数据」/`backup-export-range`「审计导出（不可恢复）」可点）→ 从备份恢复（标题 + 说明 + `backup-import`「从备份恢复」可点）→ `backup-host-recovery-entry`「换机到新设备」可点 →「最近导入批次」下显示「还没有导入过备份」与下一步提示。
- `j26_backup_range_export_audit_test.dart` — J26：设置 → 备份与恢复 → 审计导出（不可恢复）（仅审计，不可导入恢复）：点 `backup-export-range` → 日期范围选择器选区间 → 断言 `backup-export-result` 与「审计导出（不可恢复）仅用于审计与人工核对，不得作为恢复包导入。」→ 点 `backup-import` 尝试导入该文件 → 断言 `backup-error` 显示拒绝文案且账本不变。
- `j27_stock_unit_delete_test.dart` — J27：规格删除：误建条码商品 → 规格卡「删除」→ 二次确认 → 目录与商品目录不再出现、原条码可重新建档；有流水商品点删除 → 明确拒绝且仍可停用；删除后历史销售单/报表仍可查看、已删目标退货被拒绝。
- `j28_product_package_relations_test.dart` — J28：商品档案包 v2 关联往返：4 商品 → 两条同款组 + 一条拆箱搭配 → 导出 v2 → 清空账本导入 → 校验 groupId 一致、pair 存在、可执行拆箱；另设目标侧已手工建档部分同条码商品（默认 `existingAction=skip`）再导入 v2 仍完整重建组与配对、无半组、跳过拆箱搭配 warning 为 0；断言锚定 `product-package-export-result` 与 `product-package-result-report`；三平台文件往返替身矩阵（Android `wangputong/backup_saf` MethodChannel `content://` URI、Windows 应用内路径输入框、其它平台 `FileSelectorPlatform` 回退应用文档目录），并断言 `resetLedger()` 后导出文件仍存在、导入经 `pickImportFile`/`readFile` 读回。
- `helpers/barcode_samples.dart` — 模拟条码样本与 `injectBarcodeSample(tester, barcode)` 扫描结果入口注入入口。

## 约定

- 每例独立可单跑：`setUp` 调 `resetLedger()` 清空真实账本；无网络、无随机数据依赖。
- 截图目录由 `E2E_ARTIFACT_DIR` 环境变量指定（workflow 的 `env:` 定义，运行步骤里为绝对路径）；未设置时
  缺省为 `e2e-artifacts`。Android 设备端截图写应用文件目录，由 workflow 用 `adb pull` 拉回。
- 摄像头真扫码不作为 E2E 的验收项：用模拟条码数据代替（在扫描结果入口注入条码样本）；其它依赖实体硬件的能力（如蓝牙、打印机）如实标「未验证」，不得假装覆盖。

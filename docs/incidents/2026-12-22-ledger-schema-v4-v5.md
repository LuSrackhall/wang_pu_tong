# 2026-12-22 Edge c988776 Android 覆盖安装后界面加载不出来

- 等级：P0
- 现象：安装 Edge c988776 安卓版本后（旧机覆盖安装）界面加载不出来。
- 根因：c988776（#147）把 ledger schema 从 v4 升 v5 写成「无迁移、新库从零建」。
  旧机 `wang_pu_tong_ledger.db` 仍是 v4 表结构（`projection_stock_movements` 只有
  `product_id`、无 `stock_unit_id`，也没有 `projection_stock_units` /
  `projection_stock_unit_pairs` 等新表）。`SqliteProjectionStore._ensureSchema`
  的 `CREATE INDEX IF NOT EXISTS ... ON projection_stock_movements (stock_unit_id, ...)`
  报 `no such column: stock_unit_id` → 启动初始化失败。
- 门禁盲区：**无用户≠不用覆盖旧安装，用户本人就是旧版用户**。E2E / Android
  全是全新模拟器 fresh install，CI 全绿；Edge Android 也只有 build，没有安装
  启动冒烟（Windows 有）。
- 整改：`migrateLedgerDatabase` 检测到旧 `projection_stock_movements` 结构时整库
  重置为新基线（旧数据清空，ADR-0010 无数据迁移）；补 v4→v5 开库回归测试；
  `edge.yml` 新增 `android-smoke`（全新安装 + v4 旧库覆盖安装启动冒烟）。

# 商品档案包与包装形态 CSV 模板说明

本文说明旺铺通「商品档案包」导入/导出使用的 CSV 模板，以及商品包装形态（包装层级）在 CSV 中的表达方式。相关实现：

- v1 商品档案包（当前界面「下载商品档案包模板 / 导入商品档案包 / 导出商品档案包」使用）：`apps/pos_app/lib/features/product_package/domain/product_package_template.dart`、`product_package_spec.dart`、`product_package_exporter.dart`、`product_package_parser.dart`、`product_package_validator.dart`。
- v2 包装形态档案包（每形态一行，库级导出/导入/模板接口）：`apps/pos_app/lib/features/product_package/domain/product_package_v2.dart`。

## 1. 商品档案包 v1（6 列，当前界面模板）

文件：UTF-8 带 BOM 的 `.csv`（也支持 `.json` 信封），固定 6 列，一行一个商品：

```csv
SKU/条码(sku),商品名称(name),分类(category),单位(unit),初始售价(initial_price),状态(active)
00123,可乐,饮料,瓶,3.50,在售
00124,雪碧,饮料,瓶,3.50,在售
00125,矿泉水,饮料,瓶,2.00,在售
```

界面菜单「下载商品档案包模板」输出 `商品档案包模板.csv`，第一行固定表头，随后是示例行和「填写说明」（导入前删除示例行与填写说明）。

| 列（中文名(英文 key)） | 必填 | 规则 |
| --- | --- | --- |
| `SKU/条码(sku)` | 必填 | 1–64 个字符，保留前导 0（按文本处理） |
| `商品名称(name)` | 必填 | 1–100 个字符 |
| `分类(category)` | 选填 | 自由文本，留空默认「未分类」 |
| `单位(unit)` | 选填 | 留空默认「件」；包装形态商品以包装树为准，不再使用「单位」字段 |
| `初始售价(initial_price)` | 新增行必填 | ≥0 且最多两位小数（如 `3.50`）；已存在行更新时可留空 |
| `状态(active)` | 选填 | 只认「在售」/「停用」，留空默认「在售」 |

导入/导出规则：

- 表头列名接受 `中文名(英文 key)`、纯中文名、纯英文 key，忽略大小写、空白与全角/半角括号差异；未知列只警告不阻断。
- 文件上限 5 MB、数据行上限 10,000 行；只支持 `.csv` / `.json`。
- 预检（不写库）把每行判为 新增 / 已存在 / 重复 / 错误；已存在行默认跳过，可选「更新已有资料」（只更新 name/category/unit）。
- 确认导入按内容哈希（规范化商品行 JSON 的 sha256，`content_hash`）批次幂等，同一文件重复导入直接整批跳过；批次 ID 为 `product-import-<sha256 前 16 位>`。
- 导出文件名为 `商品档案包_<店铺短标识>_<yyyyMMdd-HHmmss>.csv`；`导出范围` 可选 全量（含停用，状态列标明）/ 当前筛选 / 选中。
- 预检有错误行时可下载错误明细 CSV（`商品档案包_错误明细.csv`，列：`行号`、`原因`）。
- JSON 信封字段：`format` = `wang_pu_tong.product_package`、`format_version` = `1`、`manifest`（`exported_at` / `app_version` / `count` / `content_hash`）、`products`（每项含 `sku` / `name` / `category` / `unit` / `initial_price` / `active`）。

## 2. 包装形态 CSV v2（8 列，每形态一行）

v1 的一行商品无法表达「一货多形态」（1 条 = 10 盒 = 20 支）。v2 把每个包装形态写成一行，同一商品的多行用相同「商品名称」归组：

```csv
商品名称(name),分类(category),状态(active),形态路径(form_path),形态名称(form_name),形态条码(form_barcode),形态售价(form_price),相对上级含量(form_qty)
中华（烟）,烟,在售,条,条,690001,700,
中华（烟）,烟,在售,条/盒,盒,690002,70,10
中华（烟）,烟,在售,条/盒/支,支,690003,3.5,20
```

`buildProductPackageV2Template()` 生成的空白模板文件名为 `商品档案包模板_v2.csv`（UTF-8 带 BOM，含上述示例与填写说明）。

| 列（中文名(英文 key)） | 必填 | 规则 |
| --- | --- | --- |
| `商品名称(name)` | 必填 | 同一商品的多行共用同一商品名称 |
| `分类(category)` | 选填 | 取该商品首行的分类 |
| `状态(active)` | 选填 | 「在售」/「停用」，留空默认「在售」；停用时建品后置为停用 |
| `形态路径(form_path)` | 必填 | 根 → 该形态的名称路径，用 `/` 分隔，如 `条/盒/支`；根形态就是自身名称（如 `条`） |
| `形态名称(form_name)` | 必填 | 该包装形态名称（如 条 / 盒 / 支） |
| `形态条码(form_barcode)` | 选填 | 该形态绑定的条码；多个条码用 `|` 分隔（如 `690001|690001-alt`） |
| `形态售价(form_price)` | 选填 | 该形态独立售价（元，两位小数）；空或无法解析按 0 |
| `相对上级含量(form_qty)` | 非根形态必填 | 1 个上级形态 = 多少个本形态，须为 ≥2 的整数（如 1 条 = 10 盒填 10）；根形态留空 |

往返与兼容规则：

- 导出（`buildProductPackageV2Export`）：按商品名称排序，商品内按包装树自顶向下（同层按形态名称）输出，每形态一行；`form_path` 为该形态根到自身的路径，`form_qty` 为相对上级含量（根形态留空）；同形态多个条码以 `|` 连接；导出结果为纯 CSV 文本（UTF-8 带 BOM、CRLF 行尾）；空白模板文件名 `商品档案包模板_v2.csv`（由 `buildProductPackageV2Template()` 生成，含示例与填写说明）。
- 导入（`importProductPackageV2Csv`）：要求 8 列齐全（缺任一列抛 `ProductPackageV2FormatException`「缺表头」）；按「商品名称」归组，先建形态再按 `form_path` 去掉最后一段得到上级路径、挂接 `PackagingEdge`；`form_qty` 缺失或 <2 报错；`form_path` 的上级不存在报错；导入后建立条码绑定（`|` 分隔逐个绑定）并保留每形态独立售价；返回 `createdCount` / `formCount` / `edgeCount` / `bindingCount`。
- 表头兼容 v1：v1 的 6 列商品档案包仍由现有 v1 导入/导出流程处理（每行按「单形态旧商品」建品，包装树为单形态，形态名取 `unit`，条码取 `sku`），不会被 v2 导入接口接受（v2 要求 8 列）。
- 说明：当前 App 界面菜单「下载商品档案包模板」仍输出 v1 6 列模板，导入/导出页走 v1 流程；v2 的导出/导入/模板生成以 `product_package_v2.dart` 库接口提供（含 `product_package_v2_test.dart` 的烟/水两套往返用例）。

## 3. 报表导出的包装形态 CSV

报表页「导出 CSV」除原有 `totals.csv` / `daily.csv` / `shifts.csv` / `devices.csv` / `payments.csv` / `discrepancies.csv` / `sync_discrepancies.csv` 外，新增三个包装形态文件（列定义见 `apps/pos_app/lib/features/reports/domain/report_exporter.dart`）：

- `packaging_sales.csv`：按包装形态销售明细，列为 `product_id, product_name, form_id, form_path, form_name, sale_qty, sale_leaf_qty, sale_amount, return_qty, return_leaf_qty, return_amount, void_qty, void_leaf_qty, void_amount, net_qty, net_leaf_qty, net_amount`；数量按形态件数与叶件数（`leaf_qty`）并列，金额为元。
- `packaging_sales_totals.csv`：`scope, sale_leaf_qty, sale_amount, return_leaf_qty, return_amount, void_leaf_qty, void_amount, net_leaf_qty, net_amount`；汇总只累加叶件数（不直接 sum 各形态 `qty`）。
- `inventory_summary.csv`：库存汇总，列为 `product_id, product_name, sku, leaf_qty, leaf_form_name, breakdown_text, is_negative`；`breakdown_text` 为按包装树自顶向下取整的混合展示（如「8 条 8 盒 19 支」），负库存显示为叶件数加叶形态名并标 `is_negative=true`。

报表页「包装形态」标签展示同一份数据：按形态明细（形态名/路径、销售/退货/冲正/净额）、叶件数汇总卡片（销售叶件数、净销售叶件数等）与库存汇总。

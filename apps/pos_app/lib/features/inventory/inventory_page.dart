// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../stock/stock_page.dart';

/// 库存管理页：具体实现在 `features/stock`，此处保持应用壳路由不变。
class InventoryPage extends StatelessWidget {
  const InventoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const StockPage();
  }
}

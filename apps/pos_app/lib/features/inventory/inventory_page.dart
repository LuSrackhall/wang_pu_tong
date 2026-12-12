// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 库存管理页占位页，库存功能在后续任务中实现。
class InventoryPage extends StatelessWidget {
  const InventoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('库存')),
      body: const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.warehouse_outlined, size: 64),
              SizedBox(height: 16),
              Text('库存功能将在后续任务中实现', style: TextStyle(fontSize: 18)),
            ],
          ),
        ),
      ),
    );
  }
}

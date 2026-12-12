// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 商品资料页占位页，商品管理在后续任务中实现。
class ProductsPage extends StatelessWidget {
  const ProductsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('商品')),
      body: const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.inventory_2_outlined, size: 64),
              SizedBox(height: 16),
              Text('商品资料功能将在后续任务中实现', style: TextStyle(fontSize: 18)),
            ],
          ),
        ),
      ),
    );
  }
}

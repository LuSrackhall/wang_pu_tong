// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 收银首页占位页，收银流程在后续任务中实现。
class CheckoutPage extends StatelessWidget {
  const CheckoutPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('收银')),
      body: const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.point_of_sale_outlined, size: 64),
              SizedBox(height: 16),
              Text('收银功能将在后续任务中实现', style: TextStyle(fontSize: 18)),
            ],
          ),
        ),
      ),
    );
  }
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 报表页占位页，报表功能在后续任务中实现。
class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('报表')),
      body: const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.bar_chart_outlined, size: 64),
              SizedBox(height: 16),
              Text('报表功能将在后续任务中实现', style: TextStyle(fontSize: 18)),
            ],
          ),
        ),
      ),
    );
  }
}

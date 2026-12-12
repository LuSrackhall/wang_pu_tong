// ignore: deprecated_member_use
import 'package:flutter/material.dart';

void main() {
  runApp(const WangPuTongApp());
}

class WangPuTongApp extends StatelessWidget {
  const WangPuTongApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '旺铺通',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('旺铺通')),
      body: const Center(child: Text('离线优先收银系统')),
    );
  }
}

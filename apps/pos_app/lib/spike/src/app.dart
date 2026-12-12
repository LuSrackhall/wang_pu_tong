// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';

import 'metrics/metrics_service.dart';
import 'pages/events_page.dart';
import 'pages/metrics_page.dart';
import 'pages/scan_page.dart';
import 'pages/sync_page.dart';
import 'sync/sync_controller.dart';

class SpikeApp extends StatelessWidget {
  const SpikeApp({
    super.key,
    required this.store,
    required this.deviceId,
    required this.metrics,
  });

  final SqliteEventStore store;
  final String deviceId;
  final MetricsService metrics;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '旺铺通 Phase 0 Spike',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1B5E20)),
        useMaterial3: true,
      ),
      home: SpikeHomePage(store: store, deviceId: deviceId, metrics: metrics),
    );
  }
}

class SpikeHomePage extends StatefulWidget {
  const SpikeHomePage({
    super.key,
    required this.store,
    required this.deviceId,
    required this.metrics,
  });

  final SqliteEventStore store;
  final String deviceId;
  final MetricsService metrics;

  @override
  State<SpikeHomePage> createState() => _SpikeHomePageState();
}

class _SpikeHomePageState extends State<SpikeHomePage> {
  late final SyncController _syncController = SyncController(
    store: widget.store,
  );
  int _selectedIndex = 0;

  @override
  void dispose() {
    _syncController.shutdown();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      ScanPage(
        store: widget.store,
        deviceId: widget.deviceId,
        metrics: widget.metrics,
      ),
      EventsPage(store: widget.store, syncController: _syncController),
      SyncPage(store: widget.store, syncController: _syncController),
      MetricsPage(
        store: widget.store,
        deviceId: widget.deviceId,
        metrics: widget.metrics,
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('旺铺通 Phase 0 Spike'),
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Center(
              child: Text(
                widget.deviceId.substring(0, 8),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ],
      ),
      body: IndexedStack(index: _selectedIndex, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) =>
            setState(() => _selectedIndex = index),
        destinations: const <NavigationDestination>[
          NavigationDestination(icon: Icon(Icons.qr_code_scanner), label: '扫码'),
          NavigationDestination(icon: Icon(Icons.receipt_long), label: '事件'),
          NavigationDestination(icon: Icon(Icons.sync_alt), label: '同步'),
          NavigationDestination(icon: Icon(Icons.speed), label: '指标'),
        ],
      ),
    );
  }
}

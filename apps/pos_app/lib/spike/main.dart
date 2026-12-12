import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';

import 'src/app.dart';
import 'src/metrics/metrics_service.dart';

Future<void> main() async {
  final processStart = DateTime.now();
  WidgetsFlutterBinding.ensureInitialized();

  final supportDirectory = await _resolveSupportDirectory();
  final databaseFile = File('${supportDirectory.path}/spike_ledger.db');
  final database = openLedgerDatabase(databaseFile.path);
  final store = SqliteEventStore(database);
  final deviceId = store.meta('device_id') ?? _createDeviceId(store);
  store.setMeta('store_id', store.meta('store_id') ?? 'spike-store');

  final metrics = MetricsService(processStart: processStart);
  runApp(SpikeApp(store: store, deviceId: deviceId, metrics: metrics));
}

Future<Directory> _resolveSupportDirectory() async {
  try {
    return await getApplicationSupportDirectory();
  } on Object {
    return Directory.systemTemp.createTempSync('wang_pu_tong_spike');
  }
}

String _createDeviceId(SqliteEventStore store) {
  final id = newEventId();
  store.setMeta('device_id', id);
  return id;
}

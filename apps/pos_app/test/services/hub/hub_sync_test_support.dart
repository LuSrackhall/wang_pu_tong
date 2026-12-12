import 'dart:io';

import 'package:ledger_core/ledger_core.dart';

/// 向同步账本追加一批合法事件。
void appendTestEvents(
  SyncLedger ledger, {
  required int count,
  String key = 'sync.test',
}) {
  final events = <LedgerEvent>[
    for (var index = 1; index <= count; index++)
      LedgerEvent.create(
        storeId: ledger.storeId,
        deviceId: ledger.deviceId,
        seq: index,
        type: 'store.settings_updated',
        payload: <String, Object?>{
          'key': key,
          'value': <String, Object?>{'index': index},
          'operator_id': 'test',
        },
        now: DateTime.utc(2026, 1, 1).add(Duration(milliseconds: index)),
      ),
  ];
  ledger.appendBatch(events);
}

/// 保留一个空闲的本地端口后立即释放，供断网/恢复测试使用。
Future<int> reserveFreePort() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final int port = server.port;
  await server.close();
  return port;
}

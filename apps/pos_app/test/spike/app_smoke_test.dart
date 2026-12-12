import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/spike/src/app.dart';
import 'package:pos_app/spike/src/metrics/metrics_service.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('spike app renders all four tabs', (tester) async {
    final store = SqliteEventStore(sqlite3.openInMemory());
    final metrics = MetricsService(processStart: DateTime.now());

    await tester.pumpWidget(
      SpikeApp(
        store: store,
        deviceId: 'test-device-0000-0000-0000-000000000000',
        metrics: metrics,
      ),
    );
    await tester.pump();

    expect(find.text('旺铺通 Phase 0 Spike'), findsOneWidget);
    expect(find.text('扫码'), findsOneWidget);
    expect(find.text('事件'), findsOneWidget);
    expect(find.text('同步'), findsOneWidget);
    expect(find.text('指标'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    metrics.dispose();
    store.close();
  });
}

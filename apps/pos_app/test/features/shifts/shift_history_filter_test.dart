// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/features/shifts/shift_page.dart';

void main() {
  late SqliteEventStore store;
  late ShiftRepository shiftRepository;

  setUp(() {
    store = SqliteEventStore(openInMemoryLedgerDatabase());
    shiftRepository = ShiftRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
      clock: () => DateTime.utc(2026, 2, 3, 10, 30),
    );
  });

  tearDown(() {
    store.database.dispose();
  });

  Future<void> pumpShiftPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shiftRepositoryProvider.overrideWith(
            (Ref ref) async => shiftRepository,
          ),
        ],
        child: const MaterialApp(home: ShiftPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('有进行中班次时历史班次不显示当前班次', (WidgetTester tester) async {
    final ShiftRecord shift = shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(200),
    );
    await pumpShiftPage(tester);

    expect(find.text('当前班次'), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('shift-history-${shift.shiftId}')),
      findsNothing,
    );
    expect(find.text('暂无班次记录'), findsOneWidget);
  });

  testWidgets('已关班班次仍显示在历史班次列表', (WidgetTester tester) async {
    final ShiftRecord closed = shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(200),
    );
    shiftRepository.closeShift(
      shiftId: closed.shiftId,
      closingCash: Money.fromYuan(200),
    );
    final ShiftRecord current = shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );

    await pumpShiftPage(tester);

    expect(
      find.byKey(ValueKey<String>('shift-history-${closed.shiftId}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey<String>('shift-history-${current.shiftId}')),
      findsNothing,
    );
  });
}

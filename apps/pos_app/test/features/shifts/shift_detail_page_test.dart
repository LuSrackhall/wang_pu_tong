// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/features/shifts/shift_detail_page.dart';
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

  testWidgets('班次管理页历史班次条目可点击进入班次详情', (WidgetTester tester) async {
    final ShiftRecord shift = shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );
    shiftRepository.closeShift(
      shiftId: shift.shiftId,
      closingCash: Money.fromYuan(90),
    );
    final SemanticsHandle semantics = tester.ensureSemantics();
    await pumpShiftPage(tester);

    final Finder item = find.byKey(
      ValueKey<String>('shift-history-${shift.shiftId}'),
    );
    expect(item, findsOneWidget);
    final ListTile tile = tester.widget<ListTile>(item);
    expect(tile.onTap, isNotNull);
    final SemanticsData data = tester.getSemantics(item).getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(item);
    await tester.pumpAndSettle();

    expect(find.byType(ShiftDetailPage), findsOneWidget);
    expect(find.text('班次详情'), findsOneWidget);
    expect(find.text('班次 ID'), findsOneWidget);
    expect(find.textContaining(shift.shiftId), findsWidgets);

    semantics.dispose();
  });

  testWidgets('班次详情页展示时间与金额明细', (WidgetTester tester) async {
    final ShiftRecord shift = shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );
    shiftRepository.closeShift(
      shiftId: shift.shiftId,
      closingCash: Money.fromYuan(90),
    );
    await pumpShiftPage(tester);

    await tester.tap(
      find.byKey(ValueKey<String>('shift-history-${shift.shiftId}')),
    );
    await tester.pumpAndSettle();

    expect(find.text('开班时间'), findsOneWidget);
    expect(find.text('关班时间'), findsOneWidget);
    expect(find.text('开班现金'), findsOneWidget);
    expect(find.text('应有现金'), findsOneWidget);
    expect(find.text('实收现金'), findsOneWidget);
    expect(find.text('现金差异'), findsOneWidget);
    expect(find.text('-10.00'), findsOneWidget);
  });

  testWidgets('当前班次卡片显示班次 ID 与开班时间', (WidgetTester tester) async {
    final ShiftRecord shift = shiftRepository.openShift(
      operatorId: '店员',
      openingCash: Money.fromYuan(100),
    );
    await pumpShiftPage(tester);

    final Finder currentCard = find
        .ancestor(of: find.text('当前班次'), matching: find.byType(Card))
        .first;
    expect(
      find.descendant(
        of: currentCard,
        matching: find.textContaining(shift.shiftId),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: currentCard, matching: find.textContaining('开班时间')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('shift-current-detail')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ShiftDetailPage), findsOneWidget);
  });
}

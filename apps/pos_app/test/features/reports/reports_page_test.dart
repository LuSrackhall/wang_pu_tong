// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/reports/data/report_export_service.dart';
import 'package:pos_app/features/reports/data/report_repository.dart';
import 'package:pos_app/features/reports/data/report_repository_provider.dart';
import 'package:pos_app/features/reports/domain/report_models.dart';
import 'package:pos_app/features/reports/reports_page.dart';
import 'package:pos_app/features/settings/domain/staff_role.dart';

import 'report_test_fixtures.dart';

class _FakeReportDataSource implements ReportDataSource {
  _FakeReportDataSource(this.bundle);

  final ReportBundle bundle;

  @override
  ReportBundle loadReports() => bundle;

  @override
  String exportJson() => '{"ok":true}';

  @override
  Map<String, String> exportCsvFiles() => <String, String>{
    'daily.csv': 'date\n',
  };
}

class _FakeReportExportService extends ReportExportService {
  @override
  Future<ReportExportResult> exportCsv(ReportBundle bundle) async {
    return const ReportExportResult(
      format: 'csv',
      files: <String>['/tmp/fake-reports/daily.csv'],
    );
  }

  @override
  Future<ReportExportResult> exportJson(ReportBundle bundle) async {
    return const ReportExportResult(
      format: 'json',
      files: <String>['/tmp/fake-reports/report.json'],
    );
  }
}

void main() {
  testWidgets('报表页展示日结、班结、差异并支持导出', (WidgetTester tester) async {
    final ReportBundle bundle = buildFixtureBundle();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ReportsPage(
            dataSource: _FakeReportDataSource(bundle),
            exportService: _FakeReportExportService(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('报表'), findsOneWidget);
    expect(find.text('净销售'), findsWidgets);
    expect(find.text('80.00'), findsWidgets);

    await tester.tap(find.text('班结'));
    await tester.pumpAndSettle();
    expect(find.text('应有现金'), findsWidgets);
    expect(find.text('现金差异'), findsWidgets);
    expect(find.text('-5.00'), findsWidgets);

    await tester.tap(find.text('差异'));
    await tester.pumpAndSettle();
    expect(find.textContaining('班结现金差异'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('reports-export-csv')));
    await tester.pumpAndSettle();
    expect(find.textContaining('已导出 CSV'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('reports-export-json')));
    await tester.pumpAndSettle();
    expect(find.textContaining('已导出 JSON'), findsOneWidget);
  });

  testWidgets('报表页同步差异标签展示 seq 缺口清单', (WidgetTester tester) async {
    final ReportBundle bundle = buildFixtureBundle(
      syncGaps: <String, List<SyncSeqGap>>{
        'device-a': <SyncSeqGap>[
          const SyncSeqGap(deviceId: 'device-a', startSeq: 2, endSeq: 4),
        ],
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ReportsPage(
            dataSource: _FakeReportDataSource(bundle),
            exportService: _FakeReportExportService(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('同步差异'));
    await tester.pumpAndSettle();
    expect(find.textContaining('同步差异 · device-a'), findsOneWidget);
    expect(find.textContaining('seq 2–4'), findsOneWidget);
    expect(find.text('缺失 3 条'), findsOneWidget);
    expect(find.text('待同步事件队列'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('sync-pending-count')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('sync-diff-goto-sync')),
      findsOneWidget,
    );
  });

  testWidgets('报表页同步差异标签在无 seq 缺口时显示空状态', (WidgetTester tester) async {
    final ReportBundle bundle = buildFixtureBundle();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ReportsPage(
            dataSource: _FakeReportDataSource(bundle),
            exportService: _FakeReportExportService(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('同步差异'));
    await tester.pumpAndSettle();
    expect(find.text('未发现同步差异'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('sync-pending-queue')),
      findsOneWidget,
    );
    expect(find.text('待同步事件队列'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('sync-pending-count')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('sync-diff-goto-sync')),
      findsOneWidget,
    );
    expect(find.textContaining('同步差异 ·'), findsNothing);
  });

  testWidgets('未注入 dataSource 时通过 reportDataSourceProvider 加载', (
    WidgetTester tester,
  ) async {
    final ReportBundle bundle = buildFixtureBundle();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          reportDataSourceProvider.overrideWith(
            (Ref ref) async => _FakeReportDataSource(bundle),
          ),
        ],
        child: const MaterialApp(home: ReportsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('报表'), findsOneWidget);
    expect(find.text('净销售'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('报表页包装形态标签展示按形态明细、叶件汇总与库存汇总', (
    WidgetTester tester,
  ) async {
    final ReportBundle base = buildFixtureBundle();
    final ReportBundle bundle = ReportBundle(
      generatedAt: base.generatedAt,
      utcOffsetMinutes: base.utcOffsetMinutes,
      eventCount: base.eventCount,
      totals: base.totals,
      dailyReports: base.dailyReports,
      shiftReports: base.shiftReports,
      deviceReports: base.deviceReports,
      discrepancies: base.discrepancies,
      syncDiscrepancies: base.syncDiscrepancies,
      packagingSales: const <PackagingSalesRow>[
        PackagingSalesRow(
          productId: 'product-carton',
          productName: '中华（烟）',
          formId: 'form-box',
          formName: '盒',
          formPath: <String>['条', '盒'],
          saleQty: 1,
          saleLeafQty: 20,
          saleAmount: Money.cents(7000),
          returnQty: 0,
          returnLeafQty: 0,
          returnAmount: Money.zero,
          voidQty: 0,
          voidLeafQty: 0,
          voidAmount: Money.zero,
        ),
        PackagingSalesRow(
          productId: 'product-carton',
          productName: '中华（烟）',
          formId: 'form-stick',
          formName: '支',
          formPath: <String>['条', '盒', '支'],
          saleQty: 1,
          saleLeafQty: 1,
          saleAmount: Money.cents(350),
          returnQty: 0,
          returnLeafQty: 0,
          returnAmount: Money.zero,
          voidQty: 0,
          voidLeafQty: 0,
          voidAmount: Money.zero,
        ),
      ],
      packagingSalesTotals: const PackagingSalesTotals(
        saleLeafQty: 21,
        saleAmount: Money.cents(7350),
        returnLeafQty: 0,
        returnAmount: Money.zero,
        voidLeafQty: 0,
        voidAmount: Money.zero,
      ),
      inventorySummary: const <PackagingInventoryRow>[
        PackagingInventoryRow(
          productId: 'product-carton',
          productName: '中华（烟）',
          sku: '6901',
          leafQty: 1979,
          leafFormName: '支',
          breakdown: <PackagingQtyBreakdown>[
            PackagingQtyBreakdown(
              formId: 'form-carton',
              name: '条',
              qty: 9,
            ),
            PackagingQtyBreakdown(formId: 'form-box', name: '盒', qty: 8),
            PackagingQtyBreakdown(formId: 'form-stick', name: '支', qty: 19),
          ],
        ),
        PackagingInventoryRow(
          productId: 'product-water',
          productName: '娃哈哈（水）',
          sku: '8801',
          leafQty: -1,
          leafFormName: '瓶',
          breakdown: <PackagingQtyBreakdown>[],
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ReportsPage(
            dataSource: _FakeReportDataSource(bundle),
            exportService: _FakeReportExportService(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('reports-packaging-tab')),
    );
    await tester.pumpAndSettle();

    expect(find.text('按包装形态销售汇总（数量按叶件汇总）'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('report-packaging-total-sale-leaf-qty')),
      findsOneWidget,
    );
    final Text saleLeafQtyText = tester.widget<Text>(
      find.descendant(
        of: find.byKey(
          const ValueKey<String>('report-packaging-total-sale-leaf-qty'),
        ),
        matching: find.text('21'),
      ),
    );
    expect(saleLeafQtyText.data, '21');
    expect(find.text('73.50'), findsWidgets);
    expect(find.text('7.35'), findsNothing);

    expect(find.text('中华（烟） · 盒 · 条/盒'), findsOneWidget);
    expect(find.text('中华（烟） · 支 · 条/盒/支'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('report-packaging-row-product-carton-form-stick')),
      findsOneWidget,
    );
    expect(find.textContaining('销售 1 件 / 20 叶件 · 70.00'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('report-inventory-row-product-water')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('库存汇总'), findsOneWidget);
    final Text cartonRow = tester.widget<Text>(
      find.byKey(const ValueKey<String>('report-inventory-row-product-carton')),
    );
    expect(cartonRow.data, '中华（烟）：1979 支（9 条 8 盒 19 支）');
    final Text waterRow = tester.widget<Text>(
      find.byKey(const ValueKey<String>('report-inventory-row-product-water')),
    );
    expect(waterRow.data, '娃哈哈（水）：-1 瓶 · 负库存');
    expect(waterRow.style?.color, isNotNull);
  });

  testWidgets('店员角色不可查看老板专属报表', (WidgetTester tester) async {
    final store = SqliteEventStore(openInMemoryLedgerDatabase());
    addTearDown(store.database.dispose);
    store.setMeta(
      CheckoutPermissions.staffRoleMetaKey,
      StaffRole.clerk.wireName,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [eventStoreProvider.overrideWith((Ref ref) async => store)],
        child: MaterialApp(
          home: ReportsPage(
            dataSource: _FakeReportDataSource(buildFixtureBundle()),
            exportService: _FakeReportExportService(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('reports-owner-only')),
      findsOneWidget,
    );
    expect(find.text('净销售'), findsNothing);
  });
}

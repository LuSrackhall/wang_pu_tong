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

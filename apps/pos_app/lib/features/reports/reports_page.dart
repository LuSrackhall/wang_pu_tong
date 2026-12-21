// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../backup/data/backup_file_service.dart';
import '../settings/application/staff_role_controller.dart';
import '../settings/domain/staff_role.dart';
import '../sync/sync_status_page.dart';
import 'data/report_export_service.dart';
import 'data/report_repository.dart';
import 'data/report_repository_provider.dart';
import 'domain/report_models.dart';

/// 报表页：日结、班结、设备维度、支付方式汇总与差异清单，支持导出 CSV/JSON。
class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key, this.dataSource, this.exportService});

  /// 报表数据源；为空时使用 [reportDataSourceProvider]（共享应用账本）。
  final ReportDataSource? dataSource;

  /// 导出服务；为空时写入应用文档目录。
  final ReportExportService? exportService;

  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends ConsumerState<ReportsPage> {
  Future<_ReportsViewData>? _reports;
  ReportDataSource? _boundDataSource;
  ReportExportService? _defaultExportService;
  ReportExportResult? _lastExport;
  bool _exporting = false;

  Future<void> _shareLastExport() async {
    final ReportExportResult? export = _lastExport;
    if (export == null || export.files.isEmpty) {
      return;
    }
    try {
      await ref.read(backupFileServiceProvider).shareFile(export.files.first);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('分享失败：$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final StaffRole staffRole =
        ref.watch(staffRoleProvider).value ?? StaffRole.owner;
    if (!staffRole.canViewReports) {
      return _scaffold(
        const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.lock_outline, size: 48),
              SizedBox(height: 12),
              Text('仅老板可查看报表', key: ValueKey<String>('reports-owner-only')),
              SizedBox(height: 4),
              Text('请先在设置页切换为老板角色'),
            ],
          ),
        ),
      );
    }
    final ReportDataSource? injected = widget.dataSource;
    if (injected != null) {
      if (!identical(_boundDataSource, injected)) {
        _boundDataSource = injected;
        _reports = Future<_ReportsViewData>.value(
          _ReportsViewData(bundle: injected.loadReports()),
        );
      }
      return _buildPage(_reports!);
    }
    final AsyncValue<ReportDataSource> source = ref.watch(
      reportDataSourceProvider,
    );
    return source.when(
      loading: () =>
          _scaffold(const Center(child: CircularProgressIndicator())),
      error: (Object error, StackTrace stackTrace) =>
          _scaffold(Center(child: Text('报表加载失败：$error'))),
      data: (ReportDataSource dataSource) {
        if (!identical(_boundDataSource, dataSource)) {
          _boundDataSource = dataSource;
          _reports = Future<_ReportsViewData>.value(
            _ReportsViewData(bundle: dataSource.loadReports()),
          );
        }
        return _buildPage(_reports!);
      },
    );
  }

  Widget _scaffold(Widget body) {
    return Scaffold(
      appBar: AppBar(title: const Text('报表')),
      body: body,
    );
  }

  ReportExportService get _exportService =>
      widget.exportService ?? (_defaultExportService ??= ReportExportService());

  Future<void> _export(_ReportsViewData data, {required bool csv}) async {
    if (_exporting) {
      return;
    }
    setState(() {
      _exporting = true;
    });
    try {
      final ReportExportResult result = csv
          ? await _exportService.exportCsv(data.bundle)
          : await _exportService.exportJson(data.bundle);
      if (!mounted) {
        return;
      }
      setState(() => _lastExport = result);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已导出 ${result.format.toUpperCase()}：${result.files.join('、')}',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('导出失败：$error')));
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
        });
      }
    }
  }

  Widget _buildPage(Future<_ReportsViewData> reports) {
    return Scaffold(
      appBar: AppBar(title: const Text('报表')),
      body: FutureBuilder<_ReportsViewData>(
        future: reports,
        builder:
            (BuildContext context, AsyncSnapshot<_ReportsViewData> snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('报表加载失败：${snapshot.error}'));
              }
              final _ReportsViewData data = snapshot.data!;
              return DefaultTabController(
                length: 7,
                child: Column(
                  children: <Widget>[
                    _ReportsHeader(
                      data: data,
                      exporting: _exporting,
                      shareFiles: _lastExport?.files ?? const <String>[],
                      onShare: _shareLastExport,
                      onExportCsv: () => _export(data, csv: true),
                      onExportJson: () => _export(data, csv: false),
                    ),
                    const TabBar(
                      isScrollable: true,
                      tabs: <Widget>[
                        Tab(text: '日结'),
                        Tab(text: '班结'),
                        Tab(text: '设备'),
                        Tab(text: '支付方式'),
                        Tab(key: ValueKey<String>('reports-packaging-tab'), text: '包装形态'),
                        Tab(text: '差异'),
                        Tab(text: '同步差异'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        children: <Widget>[
                          _DailyTab(reports: data.bundle.dailyReports),
                          _ShiftTab(reports: data.bundle.shiftReports),
                          _DeviceTab(reports: data.bundle.deviceReports),
                          _PaymentTab(bundle: data.bundle),
                          _PackagingTab(bundle: data.bundle),
                          _DiscrepancyTab(entries: data.bundle.discrepancies),
                          _SyncDiscrepancyTab(
                            entries: data.bundle.syncDiscrepancies,
                            eventCount: data.bundle.eventCount,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
      ),
    );
  }
}

class _ReportsViewData {
  const _ReportsViewData({required this.bundle});

  final ReportBundle bundle;
}

class _ReportsHeader extends StatelessWidget {
  const _ReportsHeader({
    required this.data,
    required this.exporting,
    required this.shareFiles,
    required this.onShare,
    required this.onExportCsv,
    required this.onExportJson,
  });

  final _ReportsViewData data;
  final bool exporting;
  final List<String> shareFiles;
  final VoidCallback onShare;
  final VoidCallback onExportCsv;
  final VoidCallback onExportJson;

  @override
  Widget build(BuildContext context) {
    final ReportBundle bundle = data.bundle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '数据生成时间：${_formatDateTime(bundle.generatedAt)}'
                  '（事件 ${bundle.eventCount} 条）',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey<String>('reports-export-json'),
                onPressed: exporting ? null : onExportJson,
                icon: const Icon(Icons.description_outlined),
                label: const Text('导出 JSON'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const ValueKey<String>('reports-export-csv'),
                onPressed: exporting ? null : onExportCsv,
                icon: const Icon(Icons.table_view_outlined),
                label: const Text('导出 CSV'),
              ),
              if (shareFiles.isNotEmpty) ...<Widget>[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const ValueKey<String>('reports-share'),
                  onPressed: exporting ? null : onShare,
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('分享'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _MetricTile(
                label: '销售额',
                value: _money(bundle.totals.grossSales),
              ),
              _MetricTile(
                label: '退货',
                value: _money(bundle.totals.returnsTotal),
              ),
              _MetricTile(label: '冲正', value: _money(bundle.totals.voidsTotal)),
              _MetricTile(label: '净销售', value: _money(bundle.totals.netSales)),
              _MetricTile(label: '收银单', value: '${bundle.totals.saleCount}'),
            ],
          ),
        ],
      ),
    );
  }
}

class _DailyTab extends StatelessWidget {
  const _DailyTab({required this.reports});

  final List<DailySalesReport> reports;

  @override
  Widget build(BuildContext context) {
    if (reports.isEmpty) {
      return const _EmptyState(text: '暂无日结数据');
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: reports.length,
      itemBuilder: (BuildContext context, int index) {
        final DailySalesReport report = reports[index];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '日期：${report.date}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    _MetricTile(
                      label: '销售额',
                      value: _money(report.totals.grossSales),
                    ),
                    _MetricTile(
                      label: '退货',
                      value: _money(report.totals.returnsTotal),
                    ),
                    _MetricTile(
                      label: '冲正',
                      value: _money(report.totals.voidsTotal),
                    ),
                    _MetricTile(
                      label: '净销售',
                      value: _money(report.totals.netSales),
                    ),
                    _MetricTile(
                      label: '笔数',
                      value:
                          '${report.totals.saleCount} 收 / '
                          '${report.totals.returnCount} 退 / '
                          '${report.totals.voidCount} 冲',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _PaymentSummary(totals: report.totals.paymentTotals),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ShiftTab extends StatelessWidget {
  const _ShiftTab({required this.reports});

  final List<ShiftCashReport> reports;

  @override
  Widget build(BuildContext context) {
    if (reports.isEmpty) {
      return const _EmptyState(text: '暂无班结数据');
    }
    final Color errorColor = Theme.of(context).colorScheme.error;
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: reports.length,
      itemBuilder: (BuildContext context, int index) {
        final ShiftCashReport report = reports[index];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '班次 ${report.shiftId} · 操作员 ${report.operatorId} · '
                  '${report.closed ? '已关班' : '进行中'}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    _MetricTile(
                      label: '开班现金',
                      value: _money(report.openingCash),
                    ),
                    _MetricTile(
                      label: '应有现金',
                      value: _money(report.expectedCash),
                    ),
                    _MetricTile(
                      label: '实收现金',
                      value: report.closingCash == null
                          ? '—'
                          : _money(report.closingCash!),
                    ),
                    _MetricTile(
                      label: '现金差异',
                      value: report.variance == null
                          ? '—'
                          : _money(report.variance!),
                      valueColor: report.hasCashDifference ? errorColor : null,
                    ),
                    _MetricTile(
                      label: '申报差异',
                      value: report.reportedVariance == null
                          ? '—'
                          : _money(report.reportedVariance!),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '销售：销售 ${_money(report.totals.grossSales)} / '
                  '退货 ${_money(report.totals.returnsTotal)} / '
                  '冲正 ${_money(report.totals.voidsTotal)} / '
                  '净销售 ${_money(report.totals.netSales)}',
                ),
                const SizedBox(height: 4),
                _PaymentSummary(totals: report.totals.paymentTotals),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DeviceTab extends StatelessWidget {
  const _DeviceTab({required this.reports});

  final List<DeviceSalesReport> reports;

  @override
  Widget build(BuildContext context) {
    if (reports.isEmpty) {
      return const _EmptyState(text: '暂无设备数据');
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: reports.length,
      itemBuilder: (BuildContext context, int index) {
        final DeviceSalesReport report = reports[index];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '设备：${report.deviceId}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    _MetricTile(
                      label: '销售额',
                      value: _money(report.totals.grossSales),
                    ),
                    _MetricTile(
                      label: '退货',
                      value: _money(report.totals.returnsTotal),
                    ),
                    _MetricTile(
                      label: '冲正',
                      value: _money(report.totals.voidsTotal),
                    ),
                    _MetricTile(
                      label: '净销售',
                      value: _money(report.totals.netSales),
                    ),
                    _MetricTile(
                      label: '笔数',
                      value:
                          '${report.totals.saleCount} 收 / '
                          '${report.totals.returnCount} 退 / '
                          '${report.totals.voidCount} 冲',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _PaymentSummary(totals: report.totals.paymentTotals),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PaymentTab extends StatelessWidget {
  const _PaymentTab({required this.bundle});

  final ReportBundle bundle;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _SectionCard(
          title: '总体支付方式',
          child: _PaymentLines(totals: bundle.totals.paymentTotals),
        ),
        _SectionCard(
          title: '日结支付方式',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (final DailySalesReport report in bundle.dailyReports)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text.rich(
                    TextSpan(
                      children: <InlineSpan>[
                        TextSpan(
                          text: '${report.date}：',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        TextSpan(
                          text: _paymentText(report.totals.paymentTotals),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        _SectionCard(
          title: '班结支付方式',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (final ShiftCashReport report in bundle.shiftReports)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text.rich(
                    TextSpan(
                      children: <InlineSpan>[
                        TextSpan(
                          text: '${report.shiftId}：',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        TextSpan(
                          text: _paymentText(report.totals.paymentTotals),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        _SectionCard(
          title: '设备支付方式',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (final DeviceSalesReport report in bundle.deviceReports)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text.rich(
                    TextSpan(
                      children: <InlineSpan>[
                        TextSpan(
                          text: '${report.deviceId}：',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        TextSpan(
                          text: _paymentText(report.totals.paymentTotals),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PackagingTab extends StatelessWidget {
  const _PackagingTab({required this.bundle});

  final ReportBundle bundle;

  @override
  Widget build(BuildContext context) {
    final PackagingSalesTotals totals = bundle.packagingSalesTotals;
    final Color errorColor = Theme.of(context).colorScheme.error;
    String qtyText(num value) =>
        value == value.roundToDouble() ? value.round().toString() : '$value';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _SectionCard(
          title: '按包装形态销售汇总（数量按叶件汇总）',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  _MetricTile(
                    key: const ValueKey<String>(
                      'report-packaging-total-sale-leaf-qty',
                    ),
                    label: '销售叶件数',
                    value: qtyText(totals.saleLeafQty),
                  ),
                  _MetricTile(
                    label: '销售额',
                    value: _money(totals.saleAmount),
                  ),
                  _MetricTile(
                    label: '退货叶件数',
                    value: qtyText(totals.returnLeafQty),
                  ),
                  _MetricTile(
                    label: '退货金额',
                    value: _money(totals.returnAmount),
                  ),
                  _MetricTile(
                    label: '冲正叶件数',
                    value: qtyText(totals.voidLeafQty),
                  ),
                  _MetricTile(
                    label: '冲正金额',
                    value: _money(totals.voidAmount),
                  ),
                  _MetricTile(
                    key: const ValueKey<String>(
                      'report-packaging-total-net-leaf-qty',
                    ),
                    label: '净销售叶件数',
                    value: qtyText(totals.netLeafQty),
                  ),
                  _MetricTile(
                    label: '净销售额',
                    value: _money(totals.netAmount),
                  ),
                ],
              ),
              if (bundle.packagingSales.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('暂无包装形态销售数据'),
                ),
            ],
          ),
        ),
        _SectionCard(
          title: '按包装形态销售明细',
          child: bundle.packagingSales.isEmpty
              ? const Text('暂无包装形态销售明细')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (final PackagingSalesRow row in bundle.packagingSales)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          key: ValueKey<String>(
                            'report-packaging-row-${row.productId}-${row.formId}',
                          ),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '${row.productName} · ${row.formName} · '
                              '${row.formPathText}',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            Text(
                              '销售 ${qtyText(row.saleQty)} 件 / '
                              '${qtyText(row.saleLeafQty)} 叶件 · '
                              '${_money(row.saleAmount)}；'
                              '退货 ${qtyText(row.returnQty)} 件 / '
                              '${qtyText(row.returnLeafQty)} 叶件 · '
                              '${_money(row.returnAmount)}；'
                              '冲正 ${qtyText(row.voidQty)} 件 / '
                              '${qtyText(row.voidLeafQty)} 叶件 · '
                              '${_money(row.voidAmount)}；'
                              '净销售 ${qtyText(row.netLeafQty)} 叶件 · '
                              '${_money(row.netAmount)}',
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        _SectionCard(
          title: '库存汇总',
          child: bundle.inventorySummary.isEmpty
              ? const Text('暂无库存数据')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (final PackagingInventoryRow row
                        in bundle.inventorySummary)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '${row.productName}：${qtyText(row.leafQty)} '
                          '${row.leafFormName}'
                          '${row.breakdownText == '${qtyText(row.leafQty)} ${row.leafFormName}' ? '' : '（${row.breakdownText}）'}'
                          '${row.isNegative ? ' · 负库存' : ''}',
                          key: ValueKey<String>(
                            'report-inventory-row-${row.productId}',
                          ),
                          style: row.isNegative
                              ? TextStyle(color: errorColor)
                              : null,
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _DiscrepancyTab extends StatelessWidget {
  const _DiscrepancyTab({required this.entries});

  final List<DiscrepancyEntry> entries;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return const _EmptyState(text: '未发现账目差异');
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: entries.length,
      itemBuilder: (BuildContext context, int index) {
        final DiscrepancyEntry entry = entries[index];
        final Color color = switch (entry.severity) {
          DiscrepancySeverity.error => Theme.of(context).colorScheme.error,
          DiscrepancySeverity.warning => Colors.orange,
          DiscrepancySeverity.info => Theme.of(context).colorScheme.primary,
        };
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(Icons.report_problem_outlined, color: color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${entry.severity.label} · ${entry.code}',
                        style: Theme.of(
                          context,
                        ).textTheme.titleSmall?.copyWith(color: color),
                      ),
                    ),
                    Text('参考：${entry.referenceId}'),
                  ],
                ),
                const SizedBox(height: 8),
                Text(entry.message),
                if (entry.expected != null ||
                    entry.actual != null ||
                    entry.delta != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '应有 ${_optionalMoney(entry.expected)} / '
                      '实际 ${_optionalMoney(entry.actual)} / '
                      '差异 ${_optionalMoney(entry.delta)}',
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SyncDiscrepancyTab extends ConsumerWidget {
  const _SyncDiscrepancyTab({required this.entries, required this.eventCount});

  final List<SyncDiscrepancyEntry> entries;
  final int eventCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Color color = Theme.of(context).colorScheme.error;
    final Widget header = Card(
      key: const ValueKey<String>('sync-pending-queue'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.sync_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '待同步事件队列',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  '本地账本 $eventCount 条',
                  key: const ValueKey<String>('sync-pending-count'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text('本地账本事件已保存在本机，断网也能正常收银；到「设置 → 同步状态」可查看各设备链路并手动同步。'),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const ValueKey<String>('sync-diff-goto-sync'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => const SyncStatusPage(),
                  ),
                ),
                icon: const Icon(Icons.sync),
                label: const Text('前往同步状态'),
              ),
            ),
          ],
        ),
      ),
    );
    if (entries.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          header,
          const _EmptyState(text: '未发现同步差异'),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        header,
        for (final SyncDiscrepancyEntry entry in entries)
          Card(
            key: ValueKey<String>(
              'sync-gap-${entry.deviceId}-${entry.startSeq}-${entry.endSeq}',
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(Icons.report_problem_outlined, color: color),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '同步差异 · ${entry.deviceId}',
                          style: Theme.of(
                            context,
                          ).textTheme.titleSmall?.copyWith(color: color),
                        ),
                      ),
                      Text('缺失 ${entry.missingCount} 条'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('事件序号缺口：seq ${entry.startSeq}–${entry.endSeq}'),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

class _PaymentSummary extends StatelessWidget {
  const _PaymentSummary({required this.totals});

  final Map<String, Money> totals;

  @override
  Widget build(BuildContext context) {
    return Text('支付方式：${_paymentText(totals)}');
  }
}

class _PaymentLines extends StatelessWidget {
  const _PaymentLines({required this.totals});

  final Map<String, Money> totals;

  @override
  Widget build(BuildContext context) {
    if (totals.isEmpty) {
      return const Text('无支付记录');
    }
    final List<String> methods = totals.keys.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final String method in methods)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('${_paymentLabel(method)}：${_money(totals[method]!)}'),
          ),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 148,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 2),
          Text(
            value,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: valueColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(text, style: Theme.of(context).textTheme.bodyLarge),
      ),
    );
  }
}

String _money(Money value) => value.toStringAsFixed(2);

String _optionalMoney(Money? value) => value == null ? '—' : _money(value);

String _paymentText(Map<String, Money> totals) {
  if (totals.isEmpty) {
    return '无';
  }
  final List<String> methods = totals.keys.toList()..sort();
  return methods
      .map(
        (String method) =>
            '${_paymentLabel(method)} ${_money(totals[method]!)}',
      )
      .join(' / ');
}

String _paymentLabel(String method) {
  return switch (method) {
    'cash' => '现金',
    'wechat' => '微信',
    'alipay' => '支付宝',
    'card' => '银行卡',
    _ => method,
  };
}

String _formatDateTime(DateTime value) {
  final DateTime local = value.toLocal();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

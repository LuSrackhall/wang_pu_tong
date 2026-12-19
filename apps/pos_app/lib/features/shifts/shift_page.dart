// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../checkout/data/checkout_repository_provider.dart';
import 'application/shift_controller.dart';
import 'data/shift_repository.dart';
import 'data/shift_repository_provider.dart';
import 'shift_detail_page.dart';
import 'widgets/shift_close_result_panel.dart';
import 'widgets/shift_dialogs.dart';

/// 班次管理页：查看当前班次与历史班次，执行开班/关班。
class ShiftPage extends ConsumerStatefulWidget {
  const ShiftPage({super.key});

  @override
  ConsumerState<ShiftPage> createState() => _ShiftPageState();
}

class _ShiftPageState extends ConsumerState<ShiftPage> {
  ShiftReport? _lastClosedReport;

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<ShiftRecord>> shifts = ref.watch(shiftsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('班次管理')),
      body: shifts.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, StackTrace stackTrace) =>
            Center(child: Text('班次加载失败：$error')),
        data: (List<ShiftRecord> list) {
          final ShiftRecord? current = list
              .where((ShiftRecord s) => !s.closed)
              .firstOrNull;
          final List<ShiftRecord> history = list
              .where((ShiftRecord s) => s.closed)
              .toList(growable: false);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        current == null ? '当前没有打开的班次' : '当前班次',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      if (current == null)
                        FilledButton(
                          key: const ValueKey<String>('shift-page-open'),
                          onPressed: () => _open(context),
                          child: const Text('开班'),
                        )
                      else ...<Widget>[
                        Text(
                          '操作员 ${current.operatorId} · 开班现金 '
                          '${current.openingCash.toStringAsFixed(2)}',
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '班次 ID ${current.shiftId}',
                          key: const ValueKey<String>('shift-current-id'),
                        ),
                        Text(
                          '开班时间 ${current.openedAt.toLocal()}',
                          key: const ValueKey<String>(
                            'shift-current-opened-at',
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: <Widget>[
                            FilledButton(
                              key: const ValueKey<String>('shift-page-close'),
                              onPressed: () => _close(context, current),
                              child: const Text('关班'),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                              key: const ValueKey<String>(
                                'shift-current-detail',
                              ),
                              onPressed: () => _openDetail(context, current),
                              child: const Text('查看详情'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (_lastClosedReport != null) ...<Widget>[
                const SizedBox(height: 8),
                ShiftCloseResultPanel(
                  report: _lastClosedReport!,
                  onDismiss: () => setState(() => _lastClosedReport = null),
                ),
              ],
              const SizedBox(height: 8),
              Text('历史班次', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (history.isEmpty)
                const Text('暂无班次记录')
              else
                for (final ShiftRecord shift in history)
                  Card(
                    child: ListTile(
                      key: ValueKey<String>('shift-history-${shift.shiftId}'),
                      onTap: () => _openDetail(context, shift),
                      leading: Icon(
                        shift.closed ? Icons.lock_outline : Icons.lock_open,
                      ),
                      title: Text(
                        '操作员 ${shift.operatorId} · '
                        '${shift.closed ? '已关班' : '进行中'}',
                      ),
                      subtitle: Text(
                        '班次 ${shift.shiftId}\n'
                        '开班 ${shift.openedAt.toLocal()}'
                        '${shift.closed ? '\n关班 ${shift.closedAt!.toLocal()}'
                                  ' · 实收 ${shift.closingCash?.toStringAsFixed(2)}'
                                  ' · 差异 ${shift.reportedVariance?.toStringAsFixed(2)}' : ''}',
                      ),
                      isThreeLine: shift.closed,
                      trailing: const Icon(Icons.chevron_right),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }

  void _openDetail(BuildContext context, ShiftRecord shift) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ShiftDetailPage(shiftId: shift.shiftId),
      ),
    );
  }

  Future<void> _open(BuildContext context) async {
    final OpenShiftRequest? request = await showOpenShiftDialog(context);
    if (request == null) {
      return;
    }
    try {
      await ref
          .read(shiftsProvider.notifier)
          .openShift(
            operatorId: request.operatorId,
            openingCash: request.openingCash,
          );
      if (mounted) {
        setState(() => _lastClosedReport = null);
      }
    } on ShiftException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  Future<void> _close(BuildContext context, ShiftRecord shift) async {
    final checkoutRepository = await ref.read(
      checkoutRepositoryProvider.future,
    );
    if (checkoutRepository.hasPendingCart()) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('购物车还有未结商品，请先挂单或清空后再关班')));
      }
      return;
    }
    final ShiftRepository repository = await ref.read(
      shiftRepositoryProvider.future,
    );
    final Money expectedCash =
        repository.expectedCashFor(shift.shiftId) ?? shift.openingCash;
    if (!context.mounted) {
      return;
    }
    final CloseShiftRequest? request = await showCloseShiftDialog(
      context,
      shiftId: shift.shiftId,
      expectedCash: expectedCash,
    );
    if (request == null) {
      return;
    }
    try {
      final ShiftRecord closed = await ref
          .read(shiftsProvider.notifier)
          .closeShift(
            shiftId: shift.shiftId,
            closingCash: request.closingCash,
            varianceReason: request.varianceReason,
          );
      if (mounted) {
        setState(
          () => _lastClosedReport = repository.shiftReportFor(closed.shiftId),
        );
      }
    } on ShiftException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }
}

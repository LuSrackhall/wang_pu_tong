import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ledger_core/ledger_core.dart';

import '../../checkout/application/checkout_controller.dart';
import '../application/shift_controller.dart';
import '../data/shift_repository.dart';
import '../data/shift_repository_provider.dart';
import '../shift_page.dart';
import 'shift_close_result_panel.dart';
import 'shift_dialogs.dart';

/// 收银页顶部班次条：显示当前班次并提供开班/关班与班次管理入口。
class CheckoutShiftBar extends ConsumerStatefulWidget {
  const CheckoutShiftBar({super.key});

  @override
  ConsumerState<CheckoutShiftBar> createState() => _CheckoutShiftBarState();
}

class _CheckoutShiftBarState extends ConsumerState<CheckoutShiftBar> {
  ShiftReport? _lastClosedReport;

  @override
  Widget build(BuildContext context) {
    final AsyncValue<ShiftRecord?> current = ref.watch(currentShiftProvider);
    final Widget bar = current.when(
      loading: () => const SizedBox.shrink(),
      error: (Object error, StackTrace stackTrace) => const SizedBox.shrink(),
      data: (ShiftRecord? shift) {
        if (shift == null) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: Theme.of(context).colorScheme.errorContainer,
            child: Row(
              children: <Widget>[
                const Icon(Icons.warning_amber_outlined, size: 18),
                const SizedBox(width: 8),
                const Expanded(child: Text('当前没有打开的班次，请先开班才能结账')),
                TextButton(
                  key: const ValueKey<String>('shift-open-button'),
                  onPressed: () => _open(context),
                  child: const Text('开班'),
                ),
              ],
            ),
          );
        }
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Row(
            children: <Widget>[
              const Icon(Icons.badge_outlined, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Material(
                  type: MaterialType.transparency,
                  child: Semantics(
                    button: true,
                    child: InkWell(
                      key: const ValueKey<String>('shift-current-entry'),
                      borderRadius: BorderRadius.circular(4),
                      onTap: () => _openShiftManagement(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                '班次 ${_shortId(shift.shiftId)} · 操作员 ${shift.operatorId}'
                                ' · 开班 ${_formatTime(shift.openedAt)}',
                                key: const ValueKey<String>(
                                  'shift-current-label',
                                ),
                              ),
                            ),
                            const Icon(Icons.chevron_right, size: 18),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              TextButton(
                key: const ValueKey<String>('shift-close-button'),
                onPressed: () => _close(context, shift),
                child: const Text('关班'),
              ),
            ],
          ),
        );
      },
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        bar,
        if (_lastClosedReport != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: ShiftCloseResultPanel(
              report: _lastClosedReport!,
              onDismiss: () => setState(() => _lastClosedReport = null),
            ),
          ),
      ],
    );
  }

  void _openShiftManagement(BuildContext context) {
    final GoRouter? router = GoRouter.maybeOf(context);
    if (router != null) {
      router.go('/settings/shifts');
      return;
    }
    unawaited(
      Navigator.of(
        context,
      ).push<void>(MaterialPageRoute<void>(builder: (_) => const ShiftPage())),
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
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已开班')));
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
    final CheckoutState? checkout = ref.read(checkoutControllerProvider).value;
    if (checkout != null && checkout.cart.lines.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('购物车还有 ${checkout.cart.totalQty} 件未结商品，请先挂单或清空后再关班'),
        ),
      );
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
      final ShiftReport? report = repository.shiftReportFor(closed.shiftId);
      if (context.mounted) {
        setState(() => _lastClosedReport = report);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已关班')));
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

String _shortId(String id) => id.length <= 8 ? id : id.substring(0, 8);

String _formatTime(DateTime value) {
  final DateTime local = value.toLocal();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}';
}

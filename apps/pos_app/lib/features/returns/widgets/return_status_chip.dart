// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../domain/return_models.dart';

/// 收银单退货状态标签。
class ReturnStatusChip extends StatelessWidget {
  const ReturnStatusChip({super.key, required this.status});

  final SaleReturnStatus status;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final (Color background, Color foreground) = switch (status) {
      SaleReturnStatus.returnable => (
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      SaleReturnStatus.partiallyReturned => (
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      SaleReturnStatus.fullyReturned => (
        colors.secondaryContainer,
        colors.onSecondaryContainer,
      ),
      SaleReturnStatus.voided => (
        colors.errorContainer,
        colors.onErrorContainer,
      ),
    };
    return Container(
      key: ValueKey<String>('return-status-${status.name}'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        status.label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

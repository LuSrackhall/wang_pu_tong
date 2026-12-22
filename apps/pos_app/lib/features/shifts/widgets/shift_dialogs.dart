// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:ledger_core/ledger_core.dart';

/// 开班对话框提交内容。
class OpenShiftRequest {
  const OpenShiftRequest({required this.operatorId, required this.openingCash});

  final String operatorId;
  final Money openingCash;
}

/// 关班对话框提交内容。
class CloseShiftRequest {
  const CloseShiftRequest({required this.closingCash, this.varianceReason});

  final Money closingCash;

  /// 现金差异原因；实收现金与应有现金一致时为 null。
  final String? varianceReason;
}

/// 弹出开班对话框；取消时返回 null。
Future<OpenShiftRequest?> showOpenShiftDialog(BuildContext context) {
  return showDialog<OpenShiftRequest>(
    context: context,
    builder: (BuildContext context) => const _OpenShiftDialog(),
  );
}

/// 弹出关班对话框；[expectedCash] 用于展示应有现金与差异预览。
Future<CloseShiftRequest?> showCloseShiftDialog(
  BuildContext context, {
  required String shiftId,
  required Money expectedCash,
}) {
  return showDialog<CloseShiftRequest>(
    context: context,
    builder: (BuildContext context) =>
        _CloseShiftDialog(shiftId: shiftId, expectedCash: expectedCash),
  );
}

class _OpenShiftDialog extends StatefulWidget {
  const _OpenShiftDialog();

  @override
  State<_OpenShiftDialog> createState() => _OpenShiftDialogState();
}

class _OpenShiftDialogState extends State<_OpenShiftDialog> {
  final TextEditingController _operatorController = TextEditingController(
    text: '店员',
  );
  final TextEditingController _cashController = TextEditingController(
    text: '0',
  );
  String? _errorText;

  @override
  void dispose() {
    _operatorController.dispose();
    _cashController.dispose();
    super.dispose();
  }

  void _submit() {
    final String operator = _operatorController.text.trim();
    final Money? cash = Money.tryParseYuan(_cashController.text.trim());
    if (operator.isEmpty) {
      setState(() => _errorText = '操作人不能为空');
      return;
    }
    if (cash == null || cash.isNegative) {
      setState(() => _errorText = '开班现金不能为负数');
      return;
    }
    Navigator.of(
      context,
    ).pop(OpenShiftRequest(operatorId: operator, openingCash: cash));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('开班'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('shift-open-operator'),
            controller: _operatorController,
            decoration: const InputDecoration(
              labelText: '操作人',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey<String>('shift-open-cash'),
            controller: _cashController,
            decoration: const InputDecoration(
              labelText: '开班现金',
              border: OutlineInputBorder(),
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
          if (_errorText != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              _errorText!,
              key: const ValueKey<String>('shift-open-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('shift-open-submit'),
          onPressed: _submit,
          child: const Text('开班'),
        ),
      ],
    );
  }
}

class _CloseShiftDialog extends StatefulWidget {
  const _CloseShiftDialog({required this.shiftId, required this.expectedCash});

  final String shiftId;
  final Money expectedCash;

  @override
  State<_CloseShiftDialog> createState() => _CloseShiftDialogState();
}

class _CloseShiftDialogState extends State<_CloseShiftDialog> {
  final TextEditingController _cashController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _cashController.dispose();
    super.dispose();
  }

  Money? get _enteredCash => Money.tryParseYuan(_cashController.text.trim());

  Money? get _variance {
    final Money? cash = _enteredCash;
    return cash == null ? null : cash - widget.expectedCash;
  }

  Future<void> _submit() async {
    final Money? cash = _enteredCash;
    if (cash == null || cash.isNegative) {
      setState(() => _errorText = '实收现金不能为负数');
      return;
    }
    final Money variance = cash - widget.expectedCash;
    if (variance.isZero) {
      Navigator.of(context).pop(CloseShiftRequest(closingCash: cash));
      return;
    }
    final String? reason = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => _CloseShiftVarianceDialog(
        closingCash: cash,
        expectedCash: widget.expectedCash,
        variance: variance,
      ),
    );
    if (reason == null || !mounted) {
      return;
    }
    Navigator.of(
      context,
    ).pop(CloseShiftRequest(closingCash: cash, varianceReason: reason));
  }

  @override
  Widget build(BuildContext context) {
    final Money? variance = _variance;
    return AlertDialog(
      title: const Text('关班'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '班次 ${widget.shiftId.length <= 8 ? widget.shiftId : widget.shiftId.substring(0, 8)}'
            ' · 应有现金 ${widget.expectedCash.toStringAsFixed(2)}',
            key: const ValueKey<String>('shift-close-expected'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey<String>('shift-close-cash'),
            controller: _cashController,
            decoration: const InputDecoration(
              labelText: '实收现金',
              border: OutlineInputBorder(),
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
          ),
          if (variance != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              '差异预览：${variance.toStringAsFixed(2)}',
              key: const ValueKey<String>('shift-close-variance'),
            ),
          ],
          if (_errorText != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              _errorText!,
              key: const ValueKey<String>('shift-close-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('shift-close-submit'),
          onPressed: _submit,
          child: const Text('关班'),
        ),
      ],
    );
  }
}

/// 关班现金差异二次确认：必须填写差异原因后才能确认关班。
class _CloseShiftVarianceDialog extends StatefulWidget {
  const _CloseShiftVarianceDialog({
    required this.closingCash,
    required this.expectedCash,
    required this.variance,
  });

  final Money closingCash;
  final Money expectedCash;
  final Money variance;

  @override
  State<_CloseShiftVarianceDialog> createState() =>
      _CloseShiftVarianceDialogState();
}

class _CloseShiftVarianceDialogState extends State<_CloseShiftVarianceDialog> {
  final TextEditingController _reasonController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  void _confirm() {
    final String reason = _reasonController.text.trim();
    if (reason.isEmpty) {
      setState(() => _errorText = '请填写差异原因');
      return;
    }
    Navigator.of(context).pop(reason);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('现金差异确认'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '实收现金 ${widget.closingCash.toStringAsFixed(2)}，'
            '应有现金 ${widget.expectedCash.toStringAsFixed(2)}，'
            '差异 ${widget.variance.toStringAsFixed(2)}',
            key: const ValueKey<String>('shift-close-variance-summary'),
          ),
          const SizedBox(height: 8),
          const Text('实收现金与应有现金不一致，请填写差异原因后确认关班。'),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey<String>('shift-close-variance-reason'),
            controller: _reasonController,
            decoration: const InputDecoration(
              labelText: '差异原因',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_errorText != null) {
                setState(() => _errorText = null);
              }
            },
          ),
          if (_errorText != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              _errorText!,
              key: const ValueKey<String>('shift-close-variance-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('shift-close-variance-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('返回修改'),
        ),
        FilledButton(
          key: const ValueKey<String>('shift-close-variance-confirm'),
          onPressed: _confirm,
          child: const Text('确认关班'),
        ),
      ],
    );
  }
}

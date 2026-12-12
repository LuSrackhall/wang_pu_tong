// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 开班对话框提交内容。
class OpenShiftRequest {
  const OpenShiftRequest({required this.operatorId, required this.openingCash});

  final String operatorId;
  final num openingCash;
}

/// 关班对话框提交内容。
class CloseShiftRequest {
  const CloseShiftRequest({required this.closingCash});

  final num closingCash;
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
  required num expectedCash,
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
    final num? cash = num.tryParse(_cashController.text.trim());
    if (operator.isEmpty) {
      setState(() => _errorText = '操作人不能为空');
      return;
    }
    if (cash == null || cash < 0) {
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
  final num expectedCash;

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

  num? get _enteredCash => num.tryParse(_cashController.text.trim());

  num? get _variance {
    final num? cash = _enteredCash;
    return cash == null ? null : cash - widget.expectedCash;
  }

  void _submit() {
    final num? cash = _enteredCash;
    if (cash == null || cash < 0) {
      setState(() => _errorText = '实收现金不能为负数');
      return;
    }
    Navigator.of(context).pop(CloseShiftRequest(closingCash: cash));
  }

  @override
  Widget build(BuildContext context) {
    final num? variance = _variance;
    return AlertDialog(
      title: const Text('关班'),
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

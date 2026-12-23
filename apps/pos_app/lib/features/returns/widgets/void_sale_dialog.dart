// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 作废收银单表单内容。
class VoidSaleRequest {
  const VoidSaleRequest({
    required this.reason,
    required this.operatorId,
    required this.authorizedBy,
    required this.authorizationCode,
  });

  final String reason;
  final String operatorId;
  final String authorizedBy;
  final String authorizationCode;
}

/// 弹出作废收银单对话框；取消时返回 null。
Future<VoidSaleRequest?> showVoidSaleDialog(BuildContext context) {
  return showDialog<VoidSaleRequest>(
    context: context,
    builder: (BuildContext context) => const _VoidSaleDialog(),
  );
}

class _VoidSaleDialog extends StatefulWidget {
  const _VoidSaleDialog();

  @override
  State<_VoidSaleDialog> createState() => _VoidSaleDialogState();
}

class _VoidSaleDialogState extends State<_VoidSaleDialog> {
  final TextEditingController _reasonController = TextEditingController();
  final TextEditingController _operatorController = TextEditingController(
    text: '店员',
  );
  final TextEditingController _authorizerController = TextEditingController();
  final TextEditingController _pinController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _reasonController.dispose();
    _operatorController.dispose();
    _authorizerController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  void _confirm() {
    final String reason = _reasonController.text.trim();
    final String operatorId = _operatorController.text.trim();
    final String authorizedBy = _authorizerController.text.trim();
    final String pin = _pinController.text.trim();
    if (reason.isEmpty) {
      setState(() => _errorText = '请填写作废原因');
      return;
    }
    if (operatorId.isEmpty) {
      setState(() => _errorText = '请填写操作人');
      return;
    }
    if (authorizedBy.isEmpty) {
      setState(() => _errorText = '请填写授权人');
      return;
    }
    if (pin.isEmpty) {
      setState(() => _errorText = '请填写管理授权码');
      return;
    }
    Navigator.of(context).pop<VoidSaleRequest>(
      VoidSaleRequest(
        reason: reason,
        operatorId: operatorId,
        authorizedBy: authorizedBy,
        authorizationCode: pin,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('作废收银单（冲正）'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text('作废后原单保留在店铺数据中，并生成一条 sale.voided 冲正事件。'),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey<String>('void-reason-field'),
                controller: _reasonController,
                decoration: const InputDecoration(
                  labelText: '作废原因',
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey<String>('void-operator-field'),
                controller: _operatorController,
                decoration: const InputDecoration(
                  labelText: '操作人',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey<String>('void-authorized-by-field'),
                controller: _authorizerController,
                decoration: const InputDecoration(
                  labelText: '授权人',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey<String>('void-pin-field'),
                controller: _pinController,
                decoration: const InputDecoration(
                  labelText: '管理授权码',
                  border: OutlineInputBorder(),
                ),
                obscureText: true,
              ),
              if (_errorText != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  _errorText!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('void-confirm'),
          onPressed: _confirm,
          child: const Text('确认作废'),
        ),
      ],
    );
  }
}

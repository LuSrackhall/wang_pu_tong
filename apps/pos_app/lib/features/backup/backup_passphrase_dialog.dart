// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 显示备份口令输入对话框。
///
/// 返回 null 表示取消；返回空字符串表示未输入口令。
Future<String?> showBackupPassphraseDialog(
  BuildContext context, {
  required String title,
  String? message,
  bool requireConfirmation = false,
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) => _BackupPassphraseDialog(
      title: title,
      message: message,
      requireConfirmation: requireConfirmation,
    ),
  );
}

class _BackupPassphraseDialog extends StatefulWidget {
  const _BackupPassphraseDialog({
    required this.title,
    this.message,
    this.requireConfirmation = false,
  });

  final String title;
  final String? message;
  final bool requireConfirmation;

  @override
  State<_BackupPassphraseDialog> createState() =>
      _BackupPassphraseDialogState();
}

class _BackupPassphraseDialogState extends State<_BackupPassphraseDialog> {
  final TextEditingController _controller = TextEditingController();
  final TextEditingController _confirmController = TextEditingController();
  bool _obscurePassword = true;
  bool _obscureConfirmation = true;

  bool get _confirmationMismatch =>
      widget.requireConfirmation &&
      _confirmController.text.isNotEmpty &&
      _confirmController.text != _controller.text;

  bool get _canConfirm =>
      !widget.requireConfirmation ||
      _controller.text == _confirmController.text;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleTextChanged);
    _confirmController.addListener(_handleTextChanged);
  }

  void _handleTextChanged() {
    setState(() {});
  }

  @override
  void dispose() {
    _controller.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Widget _buildVisibilityToggle({
    required bool obscured,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      key: const ValueKey<String>('backup-passphrase-visibility-toggle'),
      onPressed: onPressed,
      icon: Icon(
        obscured ? Icons.visibility_off_outlined : Icons.visibility_outlined,
      ),
      tooltip: obscured ? '显示密码' : '隐藏密码',
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (widget.message != null) ...<Widget>[
            Text(widget.message!),
            const SizedBox(height: 12),
          ],
          TextField(
            key: const ValueKey<String>('backup-passphrase-input'),
            controller: _controller,
            obscureText: _obscurePassword,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '备份密码',
              suffixIcon: _buildVisibilityToggle(
                obscured: _obscurePassword,
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
          ),
          if (widget.requireConfirmation) ...<Widget>[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('backup-passphrase-confirm-input'),
              controller: _confirmController,
              obscureText: _obscureConfirmation,
              decoration: InputDecoration(
                labelText: '确认密码',
                suffixIcon: _buildVisibilityToggle(
                  obscured: _obscureConfirmation,
                  onPressed: () => setState(
                    () => _obscureConfirmation = !_obscureConfirmation,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '已输入 ${_controller.text.length} 位，建议至少 8 位',
              key: const ValueKey<String>('backup-passphrase-strength'),
            ),
            const SizedBox(height: 4),
            const Text(
              '忘记密码将无法恢复，请务必妥善保管。',
              key: ValueKey<String>('backup-passphrase-warning'),
            ),
            if (_confirmationMismatch) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '两次输入的密码不一致',
                key: const ValueKey<String>('backup-passphrase-mismatch'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('backup-passphrase-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('backup-passphrase-confirm'),
          onPressed: _canConfirm
              ? () => Navigator.of(context).pop(_controller.text)
              : null,
          child: const Text('确定'),
        ),
      ],
    );
  }
}

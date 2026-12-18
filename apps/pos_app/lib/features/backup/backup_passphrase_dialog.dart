// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 显示备份口令输入对话框。
///
/// 返回 null 表示取消；返回空字符串表示未输入口令。
Future<String?> showBackupPassphraseDialog(
  BuildContext context, {
  required String title,
  String? message,
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) =>
        _BackupPassphraseDialog(title: title, message: message),
  );
}

class _BackupPassphraseDialog extends StatefulWidget {
  const _BackupPassphraseDialog({required this.title, this.message});

  final String title;
  final String? message;

  @override
  State<_BackupPassphraseDialog> createState() =>
      _BackupPassphraseDialogState();
}

class _BackupPassphraseDialogState extends State<_BackupPassphraseDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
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
            obscureText: true,
            autofocus: true,
            decoration: const InputDecoration(labelText: '备份密码'),
          ),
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
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('确定'),
        ),
      ],
    );
  }
}

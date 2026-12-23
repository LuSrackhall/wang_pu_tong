import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'data/backup_file_service.dart';

/// 显示应用内保存路径对话框。
///
/// 返回用户确认的保存路径；取消时返回 null。
Future<String?> showBackupSavePathDialog(
  BuildContext context, {
  required String suggestedName,
  Future<Directory> Function()? directoryProvider,
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) => _BackupSavePathDialog(
      suggestedName: suggestedName,
      directoryProvider: directoryProvider,
    ),
  );
}

/// 显示应用内备份文件选择对话框。
///
/// 返回用户确认的备份文件路径；取消时返回 null。
Future<String?> showBackupImportPathDialog(
  BuildContext context, {
  Future<Directory> Function()? directoryProvider,
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) =>
        _BackupImportPathDialog(directoryProvider: directoryProvider),
  );
}

String _backupDirectoryPath(Directory base) =>
    '${base.path}${Platform.pathSeparator}'
    '${SystemBackupFileService.backupDirectoryName}';

class _BackupSavePathDialog extends StatefulWidget {
  const _BackupSavePathDialog({
    required this.suggestedName,
    this.directoryProvider,
  });

  final String suggestedName;
  final Future<Directory> Function()? directoryProvider;

  @override
  State<_BackupSavePathDialog> createState() => _BackupSavePathDialogState();
}

class _BackupSavePathDialogState extends State<_BackupSavePathDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  Future<void> _prefill() async {
    final Future<Directory> Function() provider =
        widget.directoryProvider ?? getApplicationDocumentsDirectory;
    try {
      final Directory base = await provider();
      if (!mounted || _controller.text.isNotEmpty) {
        return;
      }
      setState(() {
        _controller.text =
            '${_backupDirectoryPath(base)}'
            '${Platform.pathSeparator}${widget.suggestedName}';
      });
    } on Exception {
      // 取不到应用文档目录时保留空输入，由用户手动输入路径。
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() {
    final String path = _controller.text.trim();
    if (path.isEmpty) {
      setState(() => _errorText = '请输入路径');
      return;
    }
    Navigator.of(context).pop(path);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('选择保存路径'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('直接输入保存路径，不打开系统文件对话框'),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey<String>('backup-save-path-input'),
            controller: _controller,
            autofocus: true,
            onChanged: (_) {
              if (_errorText != null) {
                setState(() => _errorText = null);
              }
            },
            decoration: InputDecoration(
              labelText: '保存路径',
              errorText: _errorText,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('backup-save-path-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('backup-save-path-confirm'),
          onPressed: _confirm,
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _BackupImportPathDialog extends StatefulWidget {
  const _BackupImportPathDialog({this.directoryProvider});

  final Future<Directory> Function()? directoryProvider;

  @override
  State<_BackupImportPathDialog> createState() =>
      _BackupImportPathDialogState();
}

class _BackupImportPathDialogState extends State<_BackupImportPathDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;
  List<File>? _recentFiles;

  @override
  void initState() {
    super.initState();
    _loadRecentFiles();
  }

  Future<void> _loadRecentFiles() async {
    final Future<Directory> Function() provider =
        widget.directoryProvider ?? getApplicationDocumentsDirectory;
    List<File> files = <File>[];
    try {
      final Directory base = await provider();
      final Directory directory = Directory(_backupDirectoryPath(base));
      if (await directory.exists()) {
        await for (final FileSystemEntity entity in directory.list(
          followLinks: false,
        )) {
          if (entity is! File) {
            continue;
          }
          final String name = entity.path.split(Platform.pathSeparator).last;
          if (name.endsWith('.json') || name.endsWith('.wptbak')) {
            files.add(entity);
          }
        }
        files.sort(
          (File a, File b) =>
              b.lastModifiedSync().compareTo(a.lastModifiedSync()),
        );
      }
    } on Exception {
      files = <File>[];
    }
    if (!mounted) {
      return;
    }
    setState(() => _recentFiles = files);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() {
    final String path = _controller.text.trim();
    if (path.isEmpty) {
      setState(() => _errorText = '请输入路径');
      return;
    }
    Navigator.of(context).pop(path);
  }

  void _selectRecentFile(File file) {
    _controller.text = file.path;
    Navigator.of(context).pop(file.path);
  }

  @override
  Widget build(BuildContext context) {
    final List<File>? recentFiles = _recentFiles;
    return AlertDialog(
      title: const Text('选择备份文件'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              key: const ValueKey<String>('backup-import-path-input'),
              controller: _controller,
              autofocus: true,
              onChanged: (_) {
                if (_errorText != null) {
                  setState(() => _errorText = null);
                }
              },
              decoration: InputDecoration(
                labelText: '备份文件路径',
                errorText: _errorText,
              ),
            ),
            const SizedBox(height: 12),
            if (recentFiles == null)
              const SizedBox.shrink()
            else if (recentFiles.isEmpty)
              const Text('暂无最近备份')
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView(
                  shrinkWrap: true,
                  children: <Widget>[
                    for (final File file in recentFiles)
                      ListTile(
                        key: ValueKey<String>(
                          'backup-recent-file-'
                          '${file.path.split(Platform.pathSeparator).last}',
                        ),
                        dense: true,
                        leading: const Icon(Icons.description_outlined),
                        title: Text(
                          file.path.split(Platform.pathSeparator).last,
                        ),
                        onTap: () => _selectRecentFile(file),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('backup-import-path-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('backup-import-path-confirm'),
          onPressed: _confirm,
          child: const Text('确定'),
        ),
      ],
    );
  }
}

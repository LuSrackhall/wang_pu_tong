// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'application/product_package_controller.dart';
import 'data/product_package_import_service.dart';
import 'domain/product_package_models.dart';
import 'domain/product_package_preview.dart';

/// 商品档案包导入页：选文件 → 预检 → 确认 → 结果报告。
class ProductPackageImportPage extends ConsumerWidget {
  const ProductPackageImportPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<ProductPackageImportState> async = ref.watch(
      productPackageImportControllerProvider,
    );
    final ProductPackageImportController controller = ref.read(
      productPackageImportControllerProvider.notifier,
    );
    final ProductPackageImportState state =
        async.value ?? const ProductPackageImportState();

    return Scaffold(
      appBar: AppBar(title: const Text('导入商品档案包')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: <Widget>[
          if (state.errorMessage != null)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  state.errorMessage!,
                  key: const ValueKey<String>('product-package-import-error'),
                ),
              ),
            ),
          _ImportHeader(
            state: state,
            onPickFile: controller.pickFile,
            onReset: controller.reset,
          ),
          if (state.warnings.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            for (final String warning in state.warnings)
              Text(warning, style: Theme.of(context).textTheme.bodySmall),
          ],
          if (state.phase == ProductPackageImportPhase.preview &&
              state.preview != null)
            _PreviewSection(
              preview: state.preview!,
              onExistingActionChanged: controller.setExistingAction,
              onConfirm: controller.confirmImport,
              onSaveErrorDetails: () async {
                final String? path = await controller.saveErrorDetails();
                if (path != null && context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text('错误明细已保存：$path')));
                }
              },
            ),
          if (state.phase == ProductPackageImportPhase.importing)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (state.phase == ProductPackageImportPhase.result &&
              state.result != null)
            _ResultSection(
              result: state.result!,
              resultWarnings: state.warnings,
            ),
        ],
      ),
    );
  }
}

class _ImportHeader extends StatelessWidget {
  const _ImportHeader({
    required this.state,
    required this.onPickFile,
    required this.onReset,
  });

  final ProductPackageImportState state;
  final Future<void> Function() onPickFile;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final bool busy = state.phase == ProductPackageImportPhase.importing;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '选择 .csv 或 .json 商品档案包文件，先在本地预检，确认后再写入商品。',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                FilledButton.icon(
                  key: const ValueKey<String>('product-package-pick-file'),
                  onPressed: busy ? null : onPickFile,
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('选择文件'),
                ),
                if (state.phase != ProductPackageImportPhase.idle) ...<Widget>[
                  const SizedBox(width: 8),
                  OutlinedButton(
                    key: const ValueKey<String>('product-package-reset'),
                    onPressed: busy ? null : onReset,
                    child: const Text('重新选择'),
                  ),
                ],
              ],
            ),
            if (state.fileName.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                '文件：${state.fileName}',
                key: const ValueKey<String>('product-package-file-name'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PreviewSection extends StatelessWidget {
  const _PreviewSection({
    required this.preview,
    required this.onExistingActionChanged,
    required this.onConfirm,
    required this.onSaveErrorDetails,
  });

  final ProductPackagePreview preview;
  final Future<void> Function(ProductPackageExistingAction action)
  onExistingActionChanged;
  final Future<void> Function() onConfirm;
  final Future<void> Function() onSaveErrorDetails;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('预检结果', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: <Widget>[
                _CountChip(
                  key: const ValueKey<String>('product-package-count-new'),
                  label: '新增',
                  count: preview.newCount,
                ),
                _CountChip(
                  key: const ValueKey<String>('product-package-count-existing'),
                  label: '已存在',
                  count: preview.existingCount,
                ),
                _CountChip(
                  key: const ValueKey<String>(
                    'product-package-count-duplicate',
                  ),
                  label: '重复',
                  count: preview.duplicateCount,
                ),
                _CountChip(
                  key: const ValueKey<String>('product-package-count-error'),
                  label: '错误',
                  count: preview.errorCount,
                ),
              ],
            ),
            if (preview.existingCount > 0) ...<Widget>[
              const SizedBox(height: 12),
              SegmentedButton<ProductPackageExistingAction>(
                key: const ValueKey<String>('product-package-existing-action'),
                segments: const <ButtonSegment<ProductPackageExistingAction>>[
                  ButtonSegment<ProductPackageExistingAction>(
                    value: ProductPackageExistingAction.skip,
                    label: Text('已存在，跳过'),
                  ),
                  ButtonSegment<ProductPackageExistingAction>(
                    value: ProductPackageExistingAction.update,
                    label: Text('更新已有资料'),
                  ),
                ],
                selected: <ProductPackageExistingAction>{
                  preview.existingAction,
                },
                onSelectionChanged: (Set<ProductPackageExistingAction> value) {
                  if (value.isNotEmpty) {
                    onExistingActionChanged(value.first);
                  }
                },
              ),
              const SizedBox(height: 4),
              Text(
                '更新已有资料只更新名称/分类/单位，不改售价、不改停用状态。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 12),
            if (preview.batchAlreadyImported)
              Text(
                '该文件内容已导入过，本次将全部跳过。',
                key: const ValueKey<String>('product-package-already-imported'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 8),
            Text('逐行明细', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final ProductPackagePreviewRow row in preview.rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  '第 ${row.row.lineNumber} 行 · ${_outcomeLabel(row)} · ${row.reason}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                FilledButton.icon(
                  key: const ValueKey<String>('product-package-confirm'),
                  onPressed: preview.hasImportableRows ? onConfirm : null,
                  icon: const Icon(Icons.check_outlined),
                  label: const Text('确认导入'),
                ),
                if (preview.errorCount > 0) ...<Widget>[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const ValueKey<String>(
                      'product-package-download-errors',
                    ),
                    onPressed: onSaveErrorDetails,
                    icon: const Icon(Icons.description_outlined),
                    label: const Text('下载错误明细 CSV'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _outcomeLabel(ProductPackagePreviewRow row) {
    return switch (row.outcome) {
      ProductPackagePreviewOutcome.added => '新增',
      ProductPackagePreviewOutcome.existing => '已存在',
      ProductPackagePreviewOutcome.duplicate => '重复',
      ProductPackagePreviewOutcome.error => '错误',
    };
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip({super.key, required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Chip(label: Text('$label $count'));
  }
}

class _ResultSection extends StatelessWidget {
  const _ResultSection({
    required this.result,
    this.resultWarnings = const <String>[],
  });

  final ProductPackageImportResult result;
  final List<String> resultWarnings;

  @override
  Widget build(BuildContext context) {
    final List<String> parseWarnings = <String>[
      for (final String warning in resultWarnings)
        if (!warning.startsWith('跳过拆箱搭配 ')) warning,
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('导入结果', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              result.report,
              key: const ValueKey<String>('product-package-result-report'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              '批次：${result.batchId} · 写入事件 ${result.eventCount} 条',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (result.formatVersion >= 2) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                '关联同款组 ${result.groupCount} 组、拆箱搭配 ${result.pairCount} 条',
                key: const ValueKey<String>('product-package-result-relations'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              Text(
                '跳过拆箱搭配 ${result.skippedPairCount} 条',
                key: const ValueKey<String>(
                  'product-package-result-skipped-pairs',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (result.warnings.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Text('跳过搭配提醒', style: Theme.of(context).textTheme.titleSmall),
              for (final String warning in result.warnings)
                Text(
                  warning,
                  key: const ValueKey<String>(
                    'product-package-skipped-pair-warning',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
            if (parseWarnings.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              for (final String warning in parseWarnings)
                Text(warning, style: Theme.of(context).textTheme.bodySmall),
            ],
            if (result.batchAlreadyImported) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '该文件此前已导入，本次未新增任何商品。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (result.errorLines.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Text('错误行', style: Theme.of(context).textTheme.titleSmall),
              for (final ProductPackageIssue issue in result.errorLines)
                Text(issue.text, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}

/// 商品档案包导入状态机：idle → preview → importing → result。
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/ledger/ledger_providers.dart';
import '../../backup/application/backup_controller.dart';
import '../../backup/data/backup_file_service.dart';
import '../../products/application/product_catalog_controller.dart';
import '../../products/data/product_repository.dart';
import '../../products/data/product_repository_provider.dart';
import '../../stock/application/stock_controller.dart';
import '../data/product_package_export_service.dart';
import '../data/product_package_import_service.dart';
import '../domain/product_package_models.dart';
import '../domain/product_package_parser.dart';
import '../domain/product_package_preview.dart';

/// 导入页阶段。
enum ProductPackageImportPhase {
  /// 未选文件。
  idle,

  /// 已解析并完成预检，等待确认。
  preview,

  /// 正在写入事件账本。
  importing,

  /// 导入完成，展示结果报告。
  result,
}

/// 导入页状态。
class ProductPackageImportState {
  const ProductPackageImportState({
    this.phase = ProductPackageImportPhase.idle,
    this.fileName = '',
    this.preview,
    this.result,
    this.warnings = const <String>[],
    this.errorMessage,
  });

  final ProductPackageImportPhase phase;
  final String fileName;
  final ProductPackagePreview? preview;
  final ProductPackageImportResult? result;
  final List<String> warnings;
  final String? errorMessage;

  ProductPackageImportState copyWith({
    ProductPackageImportPhase? phase,
    String? fileName,
    ProductPackagePreview? preview,
    ProductPackageImportResult? result,
    List<String>? warnings,
    Object? errorMessage = _unset,
  }) {
    return ProductPackageImportState(
      phase: phase ?? this.phase,
      fileName: fileName ?? this.fileName,
      preview: preview ?? this.preview,
      result: result ?? this.result,
      warnings: warnings ?? this.warnings,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}

const Object _unset = Object();

/// 商品档案包导入服务：共享应用账本与商品仓储。
final productPackageImportServiceProvider =
    FutureProvider<ProductPackageImportService>((Ref ref) async {
      final eventStore = await ref.watch(eventStoreProvider.future);
      final repository = await ref.watch(productRepositoryProvider.future);
      return ProductPackageImportService(
        eventStore: eventStore,
        repository: repository,
      );
    });

/// 商品档案包导出服务：复用备份文件能力。
final productPackageExportServiceProvider =
    Provider<ProductPackageExportService>(
      (Ref ref) => ProductPackageExportService(
        fileService: ref.watch(backupFileServiceProvider),
      ),
    );

/// 导入页控制器。
class ProductPackageImportController
    extends AsyncNotifier<ProductPackageImportState> {
  @override
  Future<ProductPackageImportState> build() async {
    return const ProductPackageImportState();
  }

  ProductPackageImportState get _current =>
      state.value ?? const ProductPackageImportState();

  /// 选择文件；取消时保持当前状态。
  Future<void> pickFile() async {
    final BackupFileService fileService = ref.read(backupFileServiceProvider);
    try {
      final String? path = await fileService.pickImportFile();
      if (path == null || path.isEmpty) {
        return;
      }
      await openFile(path);
    } catch (error) {
      state = AsyncData(
        const ProductPackageImportState().copyWith(
          errorMessage: '选择文件失败：$error',
        ),
      );
    }
  }

  /// 读取并解析指定文件，生成预检（不写库）。
  Future<void> openFile(String path) async {
    final BackupFileService fileService = ref.read(backupFileServiceProvider);
    final ProductPackageImportService service = await ref.read(
      productPackageImportServiceProvider.future,
    );
    final String fileName = productPackageFileBaseName(path);
    try {
      final String text = await fileService.readFile(path);
      final ProductPackageParseResult parse = parseProductPackageFile(
        fileName: fileName,
        bytes: utf8.encode(text),
      );
      final ProductPackagePreview preview = service.buildPreview(
        parse.rows,
        formatVersion: parse.formatVersion,
        groups: parse.groups,
        pairs: parse.pairs,
      );
      state = AsyncData(
        ProductPackageImportState(
          phase: ProductPackageImportPhase.preview,
          fileName: fileName,
          preview: preview,
          warnings: <String>[
            for (final ProductPackageParseWarning warning in parse.warnings)
              warning.message,
          ],
        ),
      );
    } on ProductPackageFileError catch (error) {
      state = AsyncData(
        const ProductPackageImportState().copyWith(errorMessage: error.message),
      );
    } catch (error) {
      state = AsyncData(
        const ProductPackageImportState().copyWith(
          errorMessage: '读取文件失败：$error',
        ),
      );
    }
  }

  /// 切换已存在商品的处理方式；只重算分类与计数，不重新读文件。
  Future<void> setExistingAction(ProductPackageExistingAction action) async {
    final ProductPackageImportState current = _current;
    final ProductPackagePreview? preview = current.preview;
    if (preview == null || preview.existingAction == action) {
      return;
    }
    final ProductPackageImportService service = await ref.read(
      productPackageImportServiceProvider.future,
    );
    state = AsyncData(
      current.copyWith(
        preview: service.withExistingAction(preview, action),
        errorMessage: null,
      ),
    );
  }

  /// 确认导入：同批写入事件并刷新商品目录与导入批次。
  Future<void> confirmImport() async {
    final ProductPackageImportState current = _current;
    final ProductPackagePreview? preview = current.preview;
    if (preview == null ||
        current.phase == ProductPackageImportPhase.importing) {
      return;
    }
    final ProductPackageImportService service = await ref.read(
      productPackageImportServiceProvider.future,
    );
    state = AsyncData(
      current.copyWith(
        phase: ProductPackageImportPhase.importing,
        errorMessage: null,
      ),
    );
    try {
      final ProductPackageImportResult result = service.confirmImport(
        preview,
        fileName: current.fileName,
      );
      ref.invalidate(allStockUnitPairsProvider);
      ref.invalidate(stockUnitPairsProvider);
      ref.invalidate(productCatalogProvider);
      ref.invalidate(importBatchesProvider);
      ref.invalidate(stockProvider);
      state = AsyncData(
        ProductPackageImportState(
          phase: ProductPackageImportPhase.result,
          fileName: current.fileName,
          preview: preview,
          result: result,
          warnings: current.warnings,
        ),
      );
    } on ProductPackageRelationConflictException catch (error) {
      // 确定性组冲突/复合键歧义：文件与目标侧组结构矛盾，重预检不会化解。
      state = AsyncData(
        current.copyWith(
          phase: ProductPackageImportPhase.preview,
          errorMessage: error.message,
        ),
      );
    } on ProductValidationException catch (error) {
      // 预检后数据变化：按最新投影重新预检，让用户确认后再导入（保留 v2 关联元数据）。
      final ProductPackagePreview refreshed = service.buildPreview(
        <ProductPackageRow>[
          for (final ProductPackagePreviewRow row in preview.rows) row.row,
        ],
        existingAction: preview.existingAction,
        formatVersion: preview.formatVersion,
        groups: preview.groups,
        pairs: preview.pairs,
      );
      state = AsyncData(
        ProductPackageImportState(
          phase: ProductPackageImportPhase.preview,
          fileName: current.fileName,
          preview: refreshed,
          warnings: current.warnings,
          errorMessage: '数据已变化，请重新确认：$error',
        ),
      );
    } catch (error) {
      state = AsyncData(
        current.copyWith(
          phase: ProductPackageImportPhase.preview,
          errorMessage: '导入失败：$error',
        ),
      );
    }
  }

  /// 保存错误明细 CSV；无错误行时返回 null。
  Future<String?> saveErrorDetails() async {
    final ProductPackagePreview? preview = _current.preview;
    if (preview == null || preview.errorCount == 0) {
      return null;
    }
    return saveProductPackageErrorDetailCsv(
      preview,
      ref.read(backupFileServiceProvider),
    );
  }

  /// 回到未选文件状态，便于再次导入。
  void reset() {
    state = const AsyncData(ProductPackageImportState());
  }
}

final productPackageImportControllerProvider =
    AsyncNotifierProvider<
      ProductPackageImportController,
      ProductPackageImportState
    >(ProductPackageImportController.new);

/// 从路径中取出文件名（兼容 `/` 与 `\`）。
String productPackageFileBaseName(String path) {
  final int index = path.lastIndexOf(RegExp(r'[/\\]'));
  return index < 0 ? path : path.substring(index + 1);
}

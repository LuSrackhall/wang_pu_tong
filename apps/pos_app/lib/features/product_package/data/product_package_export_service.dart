/// 商品档案包导出落盘与系统分享。
library;

import 'package:ledger_core/ledger_core.dart';

import '../../backup/data/backup_file_service.dart';
import '../domain/product_package_exporter.dart';
import '../domain/product_package_spec.dart';

/// 一次导出的落盘结果：建议文件名、保存路径与导出数量。
class ProductPackageExportResult {
  const ProductPackageExportResult({
    required this.fileName,
    required this.path,
    required this.count,
    this.groupCount = 0,
    this.pairCount = 0,
  });

  /// 导出的文件名（`商品档案包_<店铺>_<yyyyMMdd-HHmmss>.csv`）。
  final String fileName;

  /// 保存后的绝对路径。
  final String path;

  /// 导出的商品数量。
  final int count;

  /// 导出范围内完整保留的同款组数量。
  final int groupCount;

  /// 导出范围内完整保留的拆箱搭配方向数量。
  final int pairCount;
}

/// 把商品档案包保存为文件并可选调用系统分享。
///
/// 复用 [BackupFileService] 的 saveExport / shareFile，与备份、报表导出共用
/// 同一套文件能力；本服务只负责商品资料，不接触账本事件或经营数据。
class ProductPackageExportService {
  ProductPackageExportService({
    required BackupFileService fileService,
    DateTime Function()? clock,
  }) : _fileService = fileService,
       _clock = clock ?? DateTime.now;

  final BackupFileService _fileService;
  final DateTime Function() _clock;

  /// 保存导出文件，返回落盘结果；可选随后调用系统分享。
  Future<ProductPackageExportResult> export({
    required List<StockUnitRecord> products,
    ProductPackageExportScope scope = ProductPackageExportScope.all,
    bool Function(StockUnitRecord product)? filter,
    Set<String> selectedStockUnitIds = const <String>{},
    List<StockUnitPairRecord> pairs = const <StockUnitPairRecord>[],
    String? storeId,
    bool share = true,
  }) async {
    final ProductPackageExport export = buildProductPackageExport(
      products,
      scope: scope,
      filter: filter,
      selectedStockUnitIds: selectedStockUnitIds,
      pairs: pairs,
      now: _clock(),
    );
    final String fileName = productPackageFileName(
      productPackageStoreLabel(storeId),
      _clock(),
    );
    final String path = await _fileService.saveExport(fileName, export.csv);
    if (share) {
      await _fileService.shareFile(path);
    }
    return ProductPackageExportResult(
      fileName: fileName,
      path: path,
      count: export.count,
      groupCount: export.groups.length,
      pairCount: export.pairs.length,
    );
  }
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../../../app/ledger/ledger_providers.dart';
import '../../checkout/application/checkout_controller.dart';
import '../../checkout/data/checkout_repository_provider.dart';
import '../../products/data/product_repository_provider.dart';
import '../../reports/data/report_repository_provider.dart';
import '../../returns/data/returns_repository_provider.dart';
import '../../shifts/data/shift_repository_provider.dart';
import '../../stock/data/stock_repository_provider.dart';
import '../data/backup_file_service.dart';
import '../data/backup_service.dart';

/// 备份服务 Provider：共享应用账本，默认使用系统文件选择与分享。
final backupServiceProvider = FutureProvider<BackupService>((Ref ref) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return BackupService(
    eventStore: eventStore,
    fileService: const SystemBackupFileService(),
  );
});

/// 最近导入批次列表。
final importBatchesProvider = FutureProvider<List<ImportBatchRecord>>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return eventStore.importBatches();
});

/// 备份页状态：最近一次导出与导入结果。
class BackupState {
  const BackupState({
    this.lastExport,
    this.lastImport,
    this.busy = false,
    this.waitingForExportPicker = false,
    this.waitingForImportPicker = false,
  });

  final BackupExportResult? lastExport;
  final ImportReport? lastImport;
  final bool busy;

  /// 导出路径的原生文件对话框已打开但未完成，界面需显示提示与取消入口。
  final bool waitingForExportPicker;

  /// 导入路径的原生文件对话框已打开但未完成，界面需显示提示与取消入口。
  final bool waitingForImportPicker;

  BackupState copyWith({
    BackupExportResult? lastExport,
    ImportReport? lastImport,
    bool? busy,
    bool? waitingForExportPicker,
    bool? waitingForImportPicker,
  }) {
    return BackupState(
      lastExport: lastExport ?? this.lastExport,
      lastImport: lastImport ?? this.lastImport,
      busy: busy ?? this.busy,
      waitingForExportPicker:
          waitingForExportPicker ?? this.waitingForExportPicker,
      waitingForImportPicker:
          waitingForImportPicker ?? this.waitingForImportPicker,
    );
  }
}

/// 备份与恢复页面控制器。
class BackupController extends AsyncNotifier<BackupState> {
  Completer<Object?> _pickerWait = Completer<Object?>();
  int _operationId = 0;

  @override
  Future<BackupState> build() async => const BackupState();

  /// 放弃等待原生文件对话框，让当前操作以取消错误结束。
  void cancelWaitingForPicker() {
    if (!_pickerWait.isCompleted) {
      _pickerWait.complete(BackupException('已取消等待系统文件对话框'));
    }
  }

  Future<T> _withPickerCancellation<T>(Future<T> Function() operation) async {
    final Completer<Object?> wait = Completer<Object?>();
    _pickerWait = wait;
    final Future<T> pending = operation();
    unawaited(
      pending.then(
        (T _) => wait.complete(),
        onError: (Object _, StackTrace _) => wait.complete(),
      ),
    );
    final Object? cancellation = await wait.future;
    if (cancellation != null) {
      throw cancellation;
    }
    return pending;
  }

  Future<BackupExportResult> export({
    DateTime? from,
    DateTime? to,
    String? passphrase,
    String? savePath,
  }) async {
    final BackupService service = await ref.read(backupServiceProvider.future);
    final int operationId = ++_operationId;
    state = AsyncData(
      (state.value ?? const BackupState()).copyWith(
        busy: true,
        waitingForExportPicker: savePath == null,
      ),
    );
    try {
      final BackupExportResult result = await _withPickerCancellation(
        () => service.export(
          from: from,
          to: to,
          passphrase: passphrase,
          savePath: savePath,
        ),
      );
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const BackupState()).copyWith(
            lastExport: result,
            busy: false,
            waitingForExportPicker: false,
          ),
        );
      }
      return result;
    } catch (_) {
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const BackupState()).copyWith(
            busy: false,
            waitingForExportPicker: false,
          ),
        );
      }
      rethrow;
    }
  }

  Future<ImportReport> importBackup({
    String? passphrase,
    String? filePath,
  }) async {
    final BackupService service = await ref.read(backupServiceProvider.future);
    final int operationId = ++_operationId;
    state = AsyncData(
      (state.value ?? const BackupState()).copyWith(
        busy: true,
        waitingForImportPicker: filePath == null,
      ),
    );
    try {
      final ImportReport report = await _withPickerCancellation(
        () =>
            service.importFromFile(passphrase: passphrase, filePath: filePath),
      );
      // 导入可能恢复了店铺身份并写入大量事件：刷新所有仓储与报表缓存。
      ref.invalidate(productRepositoryProvider);
      ref.invalidate(checkoutRepositoryProvider);
      ref.invalidate(stockRepositoryProvider);
      ref.invalidate(returnsRepositoryProvider);
      ref.invalidate(shiftRepositoryProvider);
      ref.invalidate(reportDataSourceProvider);
      ref.invalidate(checkoutControllerProvider);
      ref.invalidate(importBatchesProvider);
      state = AsyncData(
        (state.value ?? const BackupState()).copyWith(
          lastImport: report,
          busy: false,
          waitingForImportPicker: false,
        ),
      );
      return report;
    } catch (_) {
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const BackupState()).copyWith(
            busy: false,
            waitingForImportPicker: false,
          ),
        );
      }
      rethrow;
    }
  }

  Future<void> share(String path) async {
    final BackupService service = await ref.read(backupServiceProvider.future);
    await service.share(path);
  }
}

final backupControllerProvider =
    AsyncNotifierProvider<BackupController, BackupState>(
      BackupController.new,
      retry: (int retryCount, Object error) => null,
    );

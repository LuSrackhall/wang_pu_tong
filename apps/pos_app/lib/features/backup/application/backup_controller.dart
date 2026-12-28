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

/// 触发系统文件对话框的备份操作。
enum BackupPickerOperation { export, import }

/// 系统文件对话框等待超时或取消后的可恢复提示。
class BackupPickerRecover {
  const BackupPickerRecover(this.operation, this.message);

  final BackupPickerOperation operation;
  final String message;
}

const Object _unset = Object();

/// 备份服务 Provider：共享应用账本，默认使用系统文件选择与分享。
final backupServiceProvider = FutureProvider<BackupService>((Ref ref) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return BackupService(
    eventStore: eventStore,
    fileService: SystemBackupFileService(),
  );
});

/// 最近导入批次列表。
final importBatchesProvider = FutureProvider<List<ImportBatchRecord>>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return eventStore.importBatches();
});

/// 最近可导入的备份文件列表。
final recentBackupsProvider = FutureProvider<List<RecentBackupFile>>((
  Ref ref,
) async {
  final BackupService service = await ref.watch(backupServiceProvider.future);
  return service.listRecentBackups();
});

/// 备份页状态：最近一次导出与导入结果。
class BackupState {
  const BackupState({
    this.lastExport,
    this.lastImport,
    this.busy = false,
    this.waitingForExportPicker = false,
    this.waitingForImportPicker = false,
    this.pickerRecover,
  });

  final BackupExportResult? lastExport;
  final ImportReport? lastImport;
  final bool busy;

  /// 导出路径的原生文件对话框已打开但未完成，界面需显示提示与取消入口。
  final bool waitingForExportPicker;

  /// 导入路径的原生文件对话框已打开但未完成，界面需显示提示与取消入口。
  final bool waitingForImportPicker;

  /// 原生文件对话框被用户取消后的可恢复提示；null 表示没有提示。
  final BackupPickerRecover? pickerRecover;

  BackupState copyWith({
    BackupExportResult? lastExport,
    ImportReport? lastImport,
    bool? busy,
    bool? waitingForExportPicker,
    bool? waitingForImportPicker,
    Object? pickerRecover = _unset,
  }) {
    return BackupState(
      lastExport: lastExport ?? this.lastExport,
      lastImport: lastImport ?? this.lastImport,
      busy: busy ?? this.busy,
      waitingForExportPicker:
          waitingForExportPicker ?? this.waitingForExportPicker,
      waitingForImportPicker:
          waitingForImportPicker ?? this.waitingForImportPicker,
      pickerRecover: identical(pickerRecover, _unset)
          ? this.pickerRecover
          : pickerRecover as BackupPickerRecover?,
    );
  }
}

BackupPickerRecover? _pickerRecoverFor(
  Object error,
  BackupPickerOperation operation,
) {
  if (error is BackupPickerCancelled) {
    return BackupPickerRecover(operation, error.toString());
  }
  return null;
}

/// 备份与恢复页面控制器。
class BackupController extends AsyncNotifier<BackupState> {
  BackupController({this.pickerWaitTimeout = const Duration(seconds: 30)});

  /// 等待系统文件对话框的兜底超时时长。
  final Duration pickerWaitTimeout;

  Completer<Object?> _pickerWait = Completer<Object?>();
  Timer? _pickerWaitTimer;
  int _operationId = 0;

  @override
  Future<BackupState> build() async {
    ref.onDispose(_cancelPickerWaitTimer);
    return const BackupState();
  }

  void _cancelPickerWaitTimer() {
    _pickerWaitTimer?.cancel();
    _pickerWaitTimer = null;
  }

  /// 放弃等待原生文件对话框，让当前操作以取消错误结束。
  void cancelWaitingForPicker() {
    _cancelPickerWaitTimer();
    if (!_pickerWait.isCompleted) {
      _pickerWait.complete(BackupException('已取消等待系统文件对话框'));
    }
  }

  Future<T> _withPickerCancellation<T>(
    Future<T> Function() operation, {
    bool usesSystemPicker = false,
  }) async {
    _cancelPickerWaitTimer();
    final Completer<Object?> wait = Completer<Object?>();
    _pickerWait = wait;
    final Timer? timer = usesSystemPicker
        ? Timer(pickerWaitTimeout, () {
            if (!wait.isCompleted) {
              wait.complete(const SystemFilePickerTimeout('系统文件对话框等待超时'));
            }
          })
        : null;
    _pickerWaitTimer = timer;
    try {
      final Future<T> pending = operation();
      unawaited(
        pending.then(
          (T _) {
            if (!wait.isCompleted) {
              wait.complete();
            }
          },
          onError: (Object _, StackTrace _) {
            if (!wait.isCompleted) {
              wait.complete();
            }
          },
        ),
      );
      final Object? cancellation = await wait.future;
      if (cancellation != null) {
        throw cancellation;
      }
      return await pending;
    } finally {
      if (timer != null) {
        timer.cancel();
        if (identical(_pickerWaitTimer, timer)) {
          _pickerWaitTimer = null;
        }
      }
    }
  }

  /// 清掉原生文件对话框取消后的可恢复提示，回到待机态。
  void dismissPickerRecover() {
    state = AsyncData(
      (state.value ?? const BackupState()).copyWith(pickerRecover: null),
    );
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
        pickerRecover: null,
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
        usesSystemPicker: savePath == null,
      );
      ref.invalidate(recentBackupsProvider);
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
    } catch (error) {
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const BackupState()).copyWith(
            busy: false,
            waitingForExportPicker: false,
            pickerRecover: _pickerRecoverFor(
              error,
              BackupPickerOperation.export,
            ),
          ),
        );
      }
      rethrow;
    }
  }

  Future<ImportReport> importBackup({
    String? passphrase,
    String? path,
    String? filePath,
  }) async {
    final String? importPath = path ?? filePath;
    final BackupService service = await ref.read(backupServiceProvider.future);
    final int operationId = ++_operationId;
    state = AsyncData(
      (state.value ?? const BackupState()).copyWith(
        busy: true,
        waitingForImportPicker: importPath == null,
        pickerRecover: null,
      ),
    );
    try {
      final ImportReport report = await _withPickerCancellation(
        () => service.importFromFile(
          passphrase: passphrase,
          filePath: importPath,
        ),
        usesSystemPicker: importPath == null,
      );
      // 导入可能恢复了店铺身份并写入大量事件：刷新所有仓储与报表缓存。
      ref.invalidate(productRepositoryProvider);
      ref.invalidate(checkoutRepositoryProvider);
      ref.invalidate(stockRepositoryProvider);
      ref.invalidate(projectionStoreProvider);
      ref.invalidate(returnsRepositoryProvider);
      ref.invalidate(shiftRepositoryProvider);
      ref.invalidate(reportDataSourceProvider);
      ref.invalidate(checkoutControllerProvider);
      ref.invalidate(importBatchesProvider);
      ref.invalidate(recentBackupsProvider);
      state = AsyncData(
        (state.value ?? const BackupState()).copyWith(
          lastImport: report,
          busy: false,
          waitingForImportPicker: false,
        ),
      );
      return report;
    } catch (error) {
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const BackupState()).copyWith(
            busy: false,
            waitingForImportPicker: false,
            pickerRecover: _pickerRecoverFor(
              error,
              BackupPickerOperation.import,
            ),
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

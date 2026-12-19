import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../../../app/ledger/ledger_providers.dart';
import '../../checkout/application/checkout_controller.dart';
import '../../checkout/data/checkout_repository_provider.dart';
import '../../pairing/application/pairing_controller.dart';
import '../../products/data/product_repository_provider.dart';
import '../../reports/data/report_repository_provider.dart';
import '../../returns/data/returns_repository_provider.dart';
import '../../settings/application/store_role_controller.dart';
import '../../settings/data/store_config_repository.dart';
import '../../shifts/data/shift_repository_provider.dart';
import '../../stock/data/stock_repository_provider.dart';
import '../../../services/hub/hub_sync_providers.dart';
import '../data/backup_file_service.dart';
import '../data/backup_service.dart';
import '../data/host_recovery_service.dart';
import 'backup_controller.dart';

/// 店主机换机恢复服务：恢复成功后把本机切换为店主机并广播。
final hostRecoveryServiceProvider = FutureProvider<HostRecoveryService>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return HostRecoveryService(
    eventStore: eventStore,
    fileService: ref.watch(backupFileServiceProvider),
    storeConfigLoader: () async {
      final StoreConfigRepository repository = await ref.read(
        storeConfigRepositoryProvider.future,
      );
      return repository.load();
    },
    promoteToStoreHost: () async {
      // 导入已改变账本 store_id：先丢弃按旧身份构建的仓储与同步配置。
      ref.invalidate(storeConfigRepositoryProvider);
      final StoreConfigRepository repository = await ref.read(
        storeConfigRepositoryProvider.future,
      );
      final StoreConfig config = await repository.load();
      await repository.save(config.enableStoreHost());
      ref.invalidate(storeRoleControllerProvider);
      ref.invalidate(hubSyncControllerProvider);
    },
  );
});

/// 当前店铺配置：店主机备份页据此判断本机是否为店主机。
final hostRecoveryStoreConfigProvider = FutureProvider<StoreConfig>((
  Ref ref,
) async {
  final StoreConfigRepository repository = await ref.watch(
    storeConfigRepositoryProvider.future,
  );
  return repository.load();
});

/// 店主机换机恢复页状态。
class HostRecoveryState {
  const HostRecoveryState({
    this.lastExport,
    this.lastReport,
    this.busy = false,
    this.waitingForSystemPicker = false,
  });

  final BackupExportResult? lastExport;
  final HostRecoveryReport? lastReport;
  final bool busy;

  /// 原生文件对话框已打开但未完成，界面需显示提示与取消入口。
  final bool waitingForSystemPicker;

  HostRecoveryState copyWith({
    BackupExportResult? lastExport,
    HostRecoveryReport? lastReport,
    bool? busy,
    bool? waitingForSystemPicker,
  }) {
    return HostRecoveryState(
      lastExport: lastExport ?? this.lastExport,
      lastReport: lastReport ?? this.lastReport,
      busy: busy ?? this.busy,
      waitingForSystemPicker:
          waitingForSystemPicker ?? this.waitingForSystemPicker,
    );
  }
}

/// 店主机备份与换机恢复控制器。
class HostRecoveryController extends AsyncNotifier<HostRecoveryState> {
  Completer<Object?> _pickerWait = Completer<Object?>();
  int _operationId = 0;

  @override
  Future<HostRecoveryState> build() async => const HostRecoveryState();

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

  Future<BackupExportResult> exportHostBackup({String? passphrase}) async {
    final HostRecoveryService service = await ref.read(
      hostRecoveryServiceProvider.future,
    );
    final int operationId = ++_operationId;
    state = AsyncData(
      (state.value ?? const HostRecoveryState()).copyWith(
        busy: true,
        waitingForSystemPicker: true,
      ),
    );
    try {
      final BackupExportResult result = await _withPickerCancellation(
        () => service.exportHostBackup(passphrase: passphrase),
      );
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const HostRecoveryState()).copyWith(
            lastExport: result,
            busy: false,
            waitingForSystemPicker: false,
          ),
        );
      }
      return result;
    } catch (_) {
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const HostRecoveryState()).copyWith(
            busy: false,
            waitingForSystemPicker: false,
          ),
        );
      }
      rethrow;
    }
  }

  Future<void> share(String path) async {
    final HostRecoveryService service = await ref.read(
      hostRecoveryServiceProvider.future,
    );
    await service.share(path);
  }

  Future<HostRecoveryReport> restoreFromFile({String? passphrase}) async {
    final HostRecoveryService service = await ref.read(
      hostRecoveryServiceProvider.future,
    );
    final int operationId = ++_operationId;
    state = AsyncData(
      (state.value ?? const HostRecoveryState()).copyWith(
        busy: true,
        waitingForSystemPicker: true,
      ),
    );
    try {
      final HostRecoveryReport report = await _withPickerCancellation(
        () => service.restoreFromFile(passphrase: passphrase),
      );
      _invalidateLedgerConsumers();
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const HostRecoveryState()).copyWith(
            lastReport: report,
            busy: false,
            waitingForSystemPicker: false,
          ),
        );
      }
      return report;
    } catch (_) {
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const HostRecoveryState()).copyWith(
            busy: false,
            waitingForSystemPicker: false,
          ),
        );
      }
      rethrow;
    }
  }

  /// 恢复写入大量事件并更换店铺身份：刷新所有仓储、报表与同步状态缓存。
  void _invalidateLedgerConsumers() {
    ref.invalidate(productRepositoryProvider);
    ref.invalidate(checkoutRepositoryProvider);
    ref.invalidate(stockRepositoryProvider);
    ref.invalidate(returnsRepositoryProvider);
    ref.invalidate(shiftRepositoryProvider);
    ref.invalidate(reportDataSourceProvider);
    ref.invalidate(checkoutControllerProvider);
    ref.invalidate(importBatchesProvider);
    ref.invalidate(pairingRepositoryProvider);
    ref.invalidate(pairingControllerProvider);
  }
}

final hostRecoveryControllerProvider =
    AsyncNotifierProvider<HostRecoveryController, HostRecoveryState>(
      HostRecoveryController.new,
      retry: (int retryCount, Object error) => null,
    );

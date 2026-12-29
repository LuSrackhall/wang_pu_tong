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
      ref.invalidate(hostRecoveryStoreConfigProvider);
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

const Object _unset = Object();

/// 店主机换机恢复页状态。
class HostRecoveryState {
  const HostRecoveryState({
    this.lastExport,
    this.lastReport,
    this.busy = false,
    this.waitingForSystemPicker,
    this.pickerRecover,
    this.ledgerEmpty,
  });

  final BackupExportResult? lastExport;
  final HostRecoveryReport? lastReport;
  final bool busy;

  /// 正在等待的系统文件对话框由哪个操作触发；null 表示不在等待。
  final BackupPickerOperation? waitingForSystemPicker;

  /// 等待超时或取消后的可恢复提示；null 表示没有提示。
  final BackupPickerRecover? pickerRecover;

  /// 当前账本是否为空：null 尚未读出，true 空账本符合恢复条件，false 非空不符合。
  final bool? ledgerEmpty;

  /// 是否具备换机恢复资格：只有已读出且账本为空时才为 true。
  bool get restoreEligible => ledgerEmpty == true;

  HostRecoveryState copyWith({
    BackupExportResult? lastExport,
    HostRecoveryReport? lastReport,
    bool? busy,
    Object? waitingForSystemPicker = _unset,
    Object? pickerRecover = _unset,
    bool? ledgerEmpty,
  }) {
    return HostRecoveryState(
      lastExport: lastExport ?? this.lastExport,
      lastReport: lastReport ?? this.lastReport,
      busy: busy ?? this.busy,
      waitingForSystemPicker: identical(waitingForSystemPicker, _unset)
          ? this.waitingForSystemPicker
          : waitingForSystemPicker as BackupPickerOperation?,
      pickerRecover: identical(pickerRecover, _unset)
          ? this.pickerRecover
          : pickerRecover as BackupPickerRecover?,
      ledgerEmpty: ledgerEmpty ?? this.ledgerEmpty,
    );
  }
}

BackupPickerRecover? _pickerRecoverFor(
  Object error,
  BackupPickerOperation operation,
) {
  if (error is SystemFilePickerTimeout || error is BackupPickerCancelled) {
    return BackupPickerRecover(operation, error.toString());
  }
  return null;
}

/// 店主机备份与换机恢复控制器。
class HostRecoveryController extends AsyncNotifier<HostRecoveryState> {
  int _operationId = 0;

  @override
  Future<HostRecoveryState> build() async {
    final HostRecoveryService service = await ref.watch(
      hostRecoveryServiceProvider.future,
    );
    return HostRecoveryState(ledgerEmpty: service.ledgerIsEmpty);
  }

  /// 清掉等待超时或取消后的可恢复提示，回到待机态。
  void dismissPickerRecover() {
    state = AsyncData(
      (state.value ?? const HostRecoveryState()).copyWith(pickerRecover: null),
    );
  }

  Future<BackupExportResult> exportHostBackup({String? passphrase}) async {
    final HostRecoveryService service = await ref.read(
      hostRecoveryServiceProvider.future,
    );
    final int operationId = ++_operationId;
    state = AsyncData(
      (state.value ?? const HostRecoveryState()).copyWith(
        busy: true,
        waitingForSystemPicker: BackupPickerOperation.export,
        pickerRecover: null,
      ),
    );
    try {
      final BackupExportResult result = await service.exportHostBackup(
        passphrase: passphrase,
      );
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const HostRecoveryState()).copyWith(
            lastExport: result,
            busy: false,
            waitingForSystemPicker: null,
          ),
        );
      }
      return result;
    } catch (error) {
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const HostRecoveryState()).copyWith(
            busy: false,
            waitingForSystemPicker: null,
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
        waitingForSystemPicker: BackupPickerOperation.import,
        pickerRecover: null,
      ),
    );
    try {
      final HostRecoveryReport report = await service.restoreFromFile(
        passphrase: passphrase,
      );
      _invalidateLedgerConsumers();
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const HostRecoveryState()).copyWith(
            lastReport: report,
            busy: false,
            waitingForSystemPicker: null,
            ledgerEmpty: service.ledgerIsEmpty,
          ),
        );
      }
      return report;
    } catch (error) {
      if (operationId == _operationId) {
        state = AsyncData(
          (state.value ?? const HostRecoveryState()).copyWith(
            busy: false,
            waitingForSystemPicker: null,
            pickerRecover: _pickerRecoverFor(
              error,
              BackupPickerOperation.import,
            ),
            ledgerEmpty: service.ledgerIsEmpty,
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
    ref.invalidate(projectionStoreProvider);
    ref.invalidate(returnsRepositoryProvider);
    ref.invalidate(shiftRepositoryProvider);
    ref.invalidate(reportDataSourceProvider);
    ref.invalidate(checkoutControllerProvider);
    ref.invalidate(importBatchesProvider);
    ref.invalidate(pairingRepositoryProvider);
    ref.invalidate(pairingControllerProvider);
  }
}

/// 离开页面即释放，重新进入时重新读取当前账本是否为空。
final hostRecoveryControllerProvider =
    AsyncNotifierProvider<HostRecoveryController, HostRecoveryState>(
      HostRecoveryController.new,
      retry: (int retryCount, Object error) => null,
      isAutoDispose: true,
    );

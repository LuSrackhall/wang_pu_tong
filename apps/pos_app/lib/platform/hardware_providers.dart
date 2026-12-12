import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'hardware_settings.dart';
import 'hardware_settings_store.dart';
import 'pos_hardware.dart';
import 'windows/windows_pos_hardware.dart';

/// 启动时从配置文件加载的初始外设配置。
///
/// `main` 会在创建 `ProviderScope` 时覆盖它；测试默认使用空配置。
final initialHardwareSettingsProvider = Provider<HardwareSettings>(
  (Ref ref) => HardwareSettings.defaults(),
);

/// 外设配置存储。
final hardwareSettingsStoreProvider = Provider<HardwareSettingsStore>(
  (Ref ref) => FileHardwareSettingsStore(),
);

/// 当前外设配置，设置页保存后即时生效。
class HardwareSettingsController extends Notifier<HardwareSettings> {
  @override
  HardwareSettings build() => ref.watch(initialHardwareSettingsProvider);

  Future<void> save(HardwareSettings settings) async {
    await ref.read(hardwareSettingsStoreProvider).write(settings);
    state = settings;
  }
}

final hardwareSettingsProvider =
    NotifierProvider<HardwareSettingsController, HardwareSettings>(
      HardwareSettingsController.new,
    );

/// 当前平台的外设运行时；配置变化时重建。
final posHardwareProvider = Provider<PosHardware>((Ref ref) {
  final HardwareSettings settings = ref.watch(hardwareSettingsProvider);
  final PosHardware hardware = createPosHardware(settings);
  ref.onDispose(hardware.dispose);
  return hardware;
});

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/settings/hardware_page.dart';
import 'package:pos_app/platform/hardware_providers.dart';
import 'package:pos_app/platform/hardware_settings.dart';
import 'package:pos_app/platform/hardware_settings_store.dart';

class _MemoryHardwareSettingsStore implements HardwareSettingsStore {
  _MemoryHardwareSettingsStore(this.settings);

  HardwareSettings settings;

  @override
  Future<HardwareSettings> read() async => settings;

  @override
  Future<void> write(HardwareSettings settings) async {
    this.settings = settings;
  }
}

void main() {
  testWidgets('外设设置页展示配置并可保存', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const HardwareSettings initial = HardwareSettings(
      printerName: 'XP-58',
      paperWidth: PaperWidth.mm58,
      scannerMode: ScannerMode.serial,
      scannerSerialPort: 'COM3',
    );
    final _MemoryHardwareSettingsStore store = _MemoryHardwareSettingsStore(
      initial,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialHardwareSettingsProvider.overrideWithValue(initial),
          hardwareSettingsStoreProvider.overrideWithValue(store),
        ],
        child: const MaterialApp(home: HardwarePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Windows 外设'), findsOneWidget);
    expect(find.text('扫码枪'), findsOneWidget);
    expect(find.text('小票打印机（ESC/POS）'), findsOneWidget);
    expect(find.text('钱箱'), findsOneWidget);
    expect(find.text('客显'), findsOneWidget);
    expect(find.text('XP-58'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('hardware-printer-name')),
      'XP-80',
    );
    await tester.tap(find.byKey(const ValueKey<String>('hardware-save')));
    await tester.pumpAndSettle();

    expect(store.settings.printerName, 'XP-80');
    expect(find.text('外设配置已保存'), findsOneWidget);
  });

  testWidgets('串口扫码模式下显示串口与波特率设置', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const HardwareSettings initial = HardwareSettings(
      scannerMode: ScannerMode.serial,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialHardwareSettingsProvider.overrideWithValue(initial),
          hardwareSettingsStoreProvider.overrideWithValue(
            _MemoryHardwareSettingsStore(initial),
          ),
        ],
        child: const MaterialApp(home: HardwarePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('hardware-scanner-port')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('hardware-scanner-baud')),
      findsOneWidget,
    );
  });
}

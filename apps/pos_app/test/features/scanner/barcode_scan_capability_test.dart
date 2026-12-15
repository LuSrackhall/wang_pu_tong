import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/scanner/barcode_scan_dialog.dart';
import 'package:pos_app/features/scanner/barcode_scan_formats.dart';
import 'package:pos_app/platform/hardware_providers.dart';
import 'package:pos_app/platform/hardware_settings.dart';

BarcodeScanCapability _readCapability({
  required BarcodeScanPlatform platform,
  ScannerMode scannerMode = ScannerMode.hidKeyboard,
}) {
  final ProviderContainer container = ProviderContainer(
    overrides: [
      barcodeScanPlatformProvider.overrideWithValue(platform),
      initialHardwareSettingsProvider.overrideWithValue(
        HardwareSettings(scannerMode: scannerMode),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container.read(barcodeScanCapabilityProvider);
}

void main() {
  group('barcodeScanCapabilityProvider', () {
    test('Android 平台为 camera 能力', () {
      expect(
        _readCapability(
          platform: const BarcodeScanPlatform(isAndroid: true),
          scannerMode: ScannerMode.disabled,
        ),
        BarcodeScanCapability.camera,
      );
    });

    test('Windows ScannerMode.disabled 为 none 能力', () {
      expect(
        _readCapability(
          platform: const BarcodeScanPlatform(isWindows: true),
          scannerMode: ScannerMode.disabled,
        ),
        BarcodeScanCapability.none,
      );
    });

    test('Windows hidKeyboard / serial 为 hardwareScanner 能力', () {
      expect(
        _readCapability(
          platform: const BarcodeScanPlatform(isWindows: true),
          scannerMode: ScannerMode.hidKeyboard,
        ),
        BarcodeScanCapability.hardwareScanner,
      );
      expect(
        _readCapability(
          platform: const BarcodeScanPlatform(isWindows: true),
          scannerMode: ScannerMode.serial,
        ),
        BarcodeScanCapability.hardwareScanner,
      );
    });

    test('HarmonyOS 无可用能力时为 none', () {
      expect(
        _readCapability(platform: const BarcodeScanPlatform(isHarmonyOS: true)),
        BarcodeScanCapability.none,
      );
    });

    test('HarmonyOS ScanKit 可用时为 camera 能力', () {
      expect(
        _readCapability(
          platform: const BarcodeScanPlatform(
            isHarmonyOS: true,
            harmonyScanKitAvailable: true,
          ),
        ),
        BarcodeScanCapability.camera,
      );
    });

    test('其它平台为 none 能力', () {
      expect(
        _readCapability(platform: const BarcodeScanPlatform()),
        BarcodeScanCapability.none,
      );
    });
  });

  group('resolveBarcodeScanCapability', () {
    test('覆盖 Android / Windows / HarmonyOS / 其它平台', () {
      expect(
        resolveBarcodeScanCapability(
          isAndroid: true,
          isWindows: false,
          scannerMode: ScannerMode.disabled,
        ),
        BarcodeScanCapability.camera,
      );
      expect(
        resolveBarcodeScanCapability(
          isAndroid: false,
          isWindows: true,
          scannerMode: ScannerMode.disabled,
        ),
        BarcodeScanCapability.none,
      );
      expect(
        resolveBarcodeScanCapability(
          isAndroid: false,
          isWindows: true,
          scannerMode: ScannerMode.serial,
        ),
        BarcodeScanCapability.hardwareScanner,
      );
      expect(
        resolveBarcodeScanCapability(
          isAndroid: false,
          isWindows: false,
          scannerMode: ScannerMode.hidKeyboard,
          isHarmonyOS: true,
        ),
        BarcodeScanCapability.none,
      );
      expect(
        resolveBarcodeScanCapability(
          isAndroid: false,
          isWindows: false,
          scannerMode: ScannerMode.hidKeyboard,
        ),
        BarcodeScanCapability.none,
      );
    });
  });

  test('Android 摄像头扫码默认使用 kRetailBarcodeFormats 与 noDuplicates', () {
    final BarcodeScanView view = BarcodeScanView(
      onScan: (BarcodeScanResult result) {},
    );
    expect(view.formats, kRetailBarcodeFormats);
    expect(view.detectionSpeed, DetectionSpeed.noDuplicates);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/scanner/barcode_scan_dialog.dart';
import 'package:pos_app/features/scanner/barcode_scan_formats.dart';
import 'package:pos_app/platform/hardware_settings.dart';

void main() {
  test('kRetailBarcodeFormats 覆盖六种必测码制与常见零售码制', () {
    expect(
      kRetailBarcodeFormats,
      containsAll(<BarcodeFormat>[
        BarcodeFormat.ean13,
        BarcodeFormat.ean8,
        BarcodeFormat.upcA,
        BarcodeFormat.upcE,
        BarcodeFormat.code128,
        BarcodeFormat.qrCode,
      ]),
    );
    expect(kRetailBarcodeFormats, contains(BarcodeFormat.code39));
    expect(kRetailBarcodeFormats, contains(BarcodeFormat.code93));
    expect(kRetailBarcodeFormats, contains(BarcodeFormat.itf14));
    expect(kRetailBarcodeFormats, contains(BarcodeFormat.codabar));
    expect(kRetailBarcodeFormats, isNot(contains(BarcodeFormat.unknown)));
    expect(isRetailBarcodeFormat(BarcodeFormat.ean13), isTrue);
    expect(isRetailBarcodeFormat(BarcodeFormat.pdf417), isFalse);
  });

  test('resolveBarcodeScanCapability 覆盖平台与扫码枪模式', () {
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
        scannerMode: ScannerMode.hidKeyboard,
      ),
      BarcodeScanCapability.hardwareScanner,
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
  });

  test('barcodeScanResultFromCapture 取首个非空 rawValue 的条码及码制', () {
    final BarcodeCapture capture = BarcodeCapture(
      barcodes: <Barcode>[
        const Barcode(rawValue: null),
        const Barcode(rawValue: ''),
        const Barcode(rawValue: '6901234567892', format: BarcodeFormat.ean13),
        const Barcode(rawValue: 'ignored', format: BarcodeFormat.qrCode),
      ],
    );
    final BarcodeScanResult? result = barcodeScanResultFromCapture(capture);
    expect(result, isNotNull);
    expect(result!.rawValue, '6901234567892');
    expect(result.format, BarcodeFormat.ean13);
    expect(barcodeScanResultFromCapture(const BarcodeCapture()), isNull);
  });
}

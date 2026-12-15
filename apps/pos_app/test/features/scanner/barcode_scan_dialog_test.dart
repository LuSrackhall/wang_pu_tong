// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pos_app/features/scanner/barcode_scan_dialog.dart';

void main() {
  testWidgets('showBarcodeScanDialog 通过 scannerBuilder 返回扫码结果', (
    WidgetTester tester,
  ) async {
    BarcodeScanResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => FilledButton(
            key: const ValueKey<String>('open-scan-dialog'),
            onPressed: () async {
              result = await showBarcodeScanDialog(
                context,
                scannerBuilder:
                    (
                      BuildContext dialogContext,
                      ValueChanged<BarcodeScanResult> onScan,
                    ) {
                      return TextButton(
                        key: const ValueKey<String>('fake-scan-result'),
                        onPressed: () => onScan(
                          const BarcodeScanResult(
                            rawValue: '6901234567892',
                            format: BarcodeFormat.ean13,
                          ),
                        ),
                        child: const Text('模拟扫码'),
                      );
                    },
              );
            },
            child: const Text('打开扫码'),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-scan-dialog')));
    await tester.pumpAndSettle();
    expect(find.text('扫描条码'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('fake-scan-result')));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.rawValue, '6901234567892');
    expect(result!.format, BarcodeFormat.ean13);
    expect(find.text('扫描条码'), findsNothing);
  });

  testWidgets('showBarcodeScanDialog 取消返回 null', (WidgetTester tester) async {
    BarcodeScanResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => FilledButton(
            key: const ValueKey<String>('open-scan-dialog'),
            onPressed: () async {
              result = await showBarcodeScanDialog(
                context,
                scannerBuilder:
                    (
                      BuildContext dialogContext,
                      ValueChanged<BarcodeScanResult> onScan,
                    ) => const Text('扫描控件'),
              );
            },
            child: const Text('打开扫码'),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-scan-dialog')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('barcode-scan-cancel')));
    await tester.pumpAndSettle();

    expect(result, isNull);
    expect(find.text('扫描条码'), findsNothing);
  });
}

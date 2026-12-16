// 模拟条码样本：摄像头真扫码不作为 E2E 的验收项，用模拟条码数据代替
// （在扫描结果入口注入条码样本）。
//
// 扫描结果入口：收银页的条码输入框（checkout-barcode-field）+
// checkout-barcode-add，走与真扫码相同的 CheckoutController.addByBarcode 业务路径。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'e2e_harness.dart';

/// 固定模拟条码样本（EAN-13）。
const String kMockBarcodeSample = '6901234567890';

/// 模拟条码样本集合：固定数据，供条码相关用例使用。
const List<String> kMockBarcodeSamples = <String>[
  '6901234567890',
  '6901234567891',
  '6901234567892',
];

/// 在扫描结果入口注入条码样本：把 [barcode] 填进收银页的条码输入框并提交，
/// 走与真扫码相同的 `CheckoutController.addByBarcode` 业务路径。
Future<void> injectBarcodeSample(WidgetTester tester, String barcode) async {
  await pumpUntilVisible(
    tester,
    find.byKey(const ValueKey<String>('checkout-barcode-field')),
  );
  await enterTextByKey(tester, 'checkout-barcode-field', barcode);
  await tapByKey(tester, 'checkout-barcode-add');
  await tester.pumpAndSettle();
}

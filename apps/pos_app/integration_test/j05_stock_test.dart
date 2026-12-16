// J5 入库 → 出库 → 盘点。
//
// 走真实 App（app.main()）与真实 SQLite 账本（getApplicationSupportDirectory 下
// wang_pu_tong_ledger.db），不 override 任何 provider。

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/e2e_harness.dart';
import 'helpers/journey_driver.dart';

const String _sku = '6900000000003';
const String _productName = '矿泉水 550ml';
const String _managerPin = '8888';

void main() {
  initE2EBinding();

  setUp(() async {
    await resetLedger();
  });

  testWidgets('J5 入库 → 出库 → 盘点', (WidgetTester tester) async {
    final JourneyDriver driver = JourneyDriver(tester, journey: 'j05');

    await driver.step('启动 App', () async {
      await launchApp(tester);
      await pumpUntilVisible(tester, find.text('购物车为空'));
    });

    await driver.step('建品', () async {
      await createProductViaUi(
        tester,
        sku: _sku,
        name: _productName,
        category: '饮料',
        unit: '瓶',
        price: '2.00',
      );
    });

    await driver.step('进入库存页', () async {
      await tapByKey(tester, 'nav-inventory');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-movement-fab')),
      );
      expect(find.text(_productName), findsOneWidget);
    });

    await driver.step('入库 10 瓶', () async {
      await tapByKey(tester, 'stock-movement-fab');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-submit-button')),
      );
      await tapByKey(tester, 'stock-direction-in');
      await enterTextByKey(tester, 'stock-qty-field', '10');
      await enterTextByKey(tester, 'stock-operator-field', '店员');
      await enterTextByKey(tester, 'stock-pin-field', _managerPin);
      await tapByKey(tester, 'stock-submit-button');
      await pumpUntilVisible(tester, find.text('10 瓶'));
      expect(
        tester
            .widget<Text>(
              find.byKey(
                ValueKey<String>('stock-quantity-${_productIdOf(tester)}'),
              ),
            )
            .data,
        '10 瓶',
      );
    });

    await driver.step('出库 3 瓶', () async {
      await tapByKey(tester, 'stock-movement-fab');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-submit-button')),
      );
      await tapByKey(tester, 'stock-direction-out');
      await enterTextByKey(tester, 'stock-qty-field', '3');
      await enterTextByKey(tester, 'stock-operator-field', '店员');
      await enterTextByKey(tester, 'stock-pin-field', _managerPin);
      await tapByKey(tester, 'stock-submit-button');
      await pumpUntilVisible(tester, find.text('7 瓶'));
    });

    await driver.step('盘点为 5 瓶', () async {
      await tapByKey(tester, 'stock-movement-fab');
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-submit-button')),
      );
      await tapByKey(tester, 'stock-direction-adjust');
      await enterTextByKey(tester, 'stock-qty-field', '5');
      await enterTextByKey(tester, 'stock-operator-field', '店员');
      await enterTextByKey(tester, 'stock-authorizer-field', '店长');
      await enterTextByKey(tester, 'stock-pin-field', _managerPin);
      await tapByKey(tester, 'stock-submit-button');
      await pumpUntilVisible(tester, find.text('5 瓶'));
    });

    await driver.step('打开库存详情确认流水', () async {
      await tapByText(tester, _productName);
      await pumpUntilVisible(
        tester,
        find.byKey(const ValueKey<String>('stock-detail-quantity')),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('stock-detail-quantity')),
            )
            .data,
        '5 瓶',
      );
      await revealFinder(tester, find.text('库存流水'));
      expect(find.text('库存流水'), findsOneWidget);
      final Finder movements = findKeyStartingWith('stock-movement-');
      await revealFinder(tester, movements);
      expect(movements, findsNWidgets(3));
    });
  });
}

/// 从库存列表的 tile key 中读出当前商品的 productId。
String _productIdOf(WidgetTester tester) {
  final Finder tiles = find.byWidgetPredicate((Widget widget) {
    final Key? key = widget.key;
    return key is ValueKey<String> && key.value.startsWith('stock-tile-');
  });
  expect(tiles, findsOneWidget);
  final ValueKey<String> key =
      tester.widget(tiles.first).key! as ValueKey<String>;
  return key.value.substring('stock-tile-'.length);
}

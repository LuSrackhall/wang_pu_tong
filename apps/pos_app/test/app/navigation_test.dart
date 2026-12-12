// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/app/app.dart';

void main() {
  testWidgets('底部导航覆盖收银、商品、库存、报表、设置', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: WangPuTongApp()));
    await tester.pumpAndSettle();

    const Map<String, String> destinations = <String, String>{
      'nav-checkout': '收银',
      'nav-products': '商品',
      'nav-inventory': '库存',
      'nav-reports': '报表',
      'nav-settings': '设置',
    };

    for (final MapEntry<String, String> destination in destinations.entries) {
      await tester.tap(find.byKey(ValueKey<String>(destination.key)));
      await tester.pumpAndSettle();
      expect(find.text(destination.value), findsWidgets);
    }
  });
}

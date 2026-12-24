// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/checkout/widgets/payment_dialog.dart';

void main() {
  testWidgets('收款金额补足到应收金额后清除「收款金额合计必须等于应收金额」提示', (WidgetTester tester) async {
    PaymentDialogResult? result;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => FilledButton(
            key: const ValueKey<String>('open-payment-dialog'),
            onPressed: () async {
              result = await showCheckoutPaymentDialog(
                context,
                total: Money.fromYuan(3.5),
              );
            },
            child: const Text('打开收款对话框'),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-payment-dialog')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-payment-amount-0')),
      '2',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-payment-confirm')),
    );
    await tester.pumpAndSettle();
    expect(find.text('收款金额合计必须等于应收金额'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-payment-add')),
    );
    await tester.pumpAndSettle();
    expect(find.text('已收 ¥3.50 · 剩余 ¥0.00'), findsOneWidget);
    expect(find.text('收款金额合计必须等于应收金额'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-payment-confirm')),
    );
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.payments, hasLength(2));
  });

  testWidgets('修改收款金额后清除旧的合计校验提示', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => FilledButton(
            key: const ValueKey<String>('open-payment-dialog'),
            onPressed: () =>
                showCheckoutPaymentDialog(context, total: Money.fromYuan(3.5)),
            child: const Text('打开收款对话框'),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-payment-dialog')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-payment-amount-0')),
      '2',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-payment-confirm')),
    );
    await tester.pumpAndSettle();
    expect(find.text('收款金额合计必须等于应收金额'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('checkout-payment-amount-0')),
      '3.50',
    );
    await tester.pumpAndSettle();
    expect(find.text('收款金额合计必须等于应收金额'), findsNothing);
  });

  testWidgets('小屏键盘弹起时结账收款对话框可滚动不溢出', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: 600 * 3);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => FilledButton(
            key: const ValueKey<String>('open-payment-dialog'),
            onPressed: () =>
                showCheckoutPaymentDialog(context, total: Money.fromYuan(3.5)),
            child: const Text('打开收款对话框'),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-payment-dialog')));
    await tester.pumpAndSettle();

    expect(find.text('结账收款'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/shifts/widgets/shift_dialogs.dart';

class _CloseShiftDialogHost extends StatefulWidget {
  const _CloseShiftDialogHost({required this.expectedCash});

  final Money expectedCash;

  @override
  State<_CloseShiftDialogHost> createState() => _CloseShiftDialogHostState();
}

class _CloseShiftDialogHostState extends State<_CloseShiftDialogHost> {
  CloseShiftRequest? result;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: FilledButton(
          key: const ValueKey<String>('open-close-shift-dialog'),
          onPressed: () async {
            final CloseShiftRequest? request = await showCloseShiftDialog(
              context,
              shiftId: 'shift-12345678',
              expectedCash: widget.expectedCash,
            );
            if (mounted) {
              setState(() => result = request);
            }
          },
          child: const Text('打开关班对话框'),
        ),
      ),
    );
  }
}

class _OpenShiftDialogHost extends StatelessWidget {
  const _OpenShiftDialogHost();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: FilledButton(
          key: const ValueKey<String>('open-open-shift-dialog'),
          onPressed: () => showOpenShiftDialog(context),
          child: const Text('打开开班对话框'),
        ),
      ),
    );
  }
}

Future<_CloseShiftDialogHostState> _open(
  WidgetTester tester, {
  required Money expectedCash,
}) async {
  await tester.pumpWidget(
    MaterialApp(home: _CloseShiftDialogHost(expectedCash: expectedCash)),
  );
  await tester.tap(
    find.byKey(const ValueKey<String>('open-close-shift-dialog')),
  );
  await tester.pumpAndSettle();
  return tester.state<_CloseShiftDialogHostState>(
    find.byType(_CloseShiftDialogHost),
  );
}

void _usePhoneKeyboardViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(402 * 3, 874 * 3);
  tester.view.devicePixelRatio = 3.0;
  tester.view.viewInsets = const FakeViewPadding(bottom: 600 * 3);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
}

void main() {
  testWidgets('实收现金与应有现金一致时直接关班', (WidgetTester tester) async {
    final _CloseShiftDialogHostState state = await _open(
      tester,
      expectedCash: Money.fromYuan(507),
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      '507',
    );
    await tester.tap(find.byKey(const ValueKey<String>('shift-close-submit')));
    await tester.pumpAndSettle();

    expect(state.result, isNotNull);
    expect(state.result!.closingCash, Money.fromYuan(507));
    expect(state.result!.varianceReason, isNull);
    expect(
      find.byKey(const ValueKey<String>('shift-close-variance-reason')),
      findsNothing,
    );
  });

  testWidgets('实收现金存在差异时弹出二次确认并必填差异原因', (WidgetTester tester) async {
    final _CloseShiftDialogHostState state = await _open(
      tester,
      expectedCash: Money.fromYuan(507),
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      '500',
    );
    await tester.pump();
    expect(find.text('差异预览：-7.00'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('shift-close-submit')));
    await tester.pumpAndSettle();

    expect(state.result, isNull);
    expect(
      find.byKey(const ValueKey<String>('shift-close-variance-reason')),
      findsOneWidget,
    );
    expect(find.textContaining('差异 -7.00'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('shift-close-variance-confirm')),
    );
    await tester.pumpAndSettle();
    expect(find.text('请填写差异原因'), findsOneWidget);
    expect(state.result, isNull);

    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-variance-reason')),
      '顾客少付',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('shift-close-variance-confirm')),
    );
    await tester.pumpAndSettle();

    expect(state.result, isNotNull);
    expect(state.result!.closingCash, Money.fromYuan(500));
    expect(state.result!.varianceReason, '顾客少付');
  });

  testWidgets('二次确认返回修改后原关班对话框仍可改金额', (WidgetTester tester) async {
    final _CloseShiftDialogHostState state = await _open(
      tester,
      expectedCash: Money.fromYuan(507),
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      '500',
    );
    await tester.tap(find.byKey(const ValueKey<String>('shift-close-submit')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('shift-close-variance-reason')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('shift-close-variance-cancel')),
    );
    await tester.pumpAndSettle();
    expect(state.result, isNull);
    expect(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      '507',
    );
    await tester.tap(find.byKey(const ValueKey<String>('shift-close-submit')));
    await tester.pumpAndSettle();
    expect(state.result, isNotNull);
    expect(state.result!.closingCash, Money.fromYuan(507));
  });

  testWidgets('小屏键盘弹起时开班对话框可滚动不溢出', (WidgetTester tester) async {
    _usePhoneKeyboardViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: _OpenShiftDialogHost()));
    await tester.tap(
      find.byKey(const ValueKey<String>('open-open-shift-dialog')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-open-cash')),
      '200',
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('小屏键盘弹起时关班对话框可滚动不溢出', (WidgetTester tester) async {
    _usePhoneKeyboardViewport(tester);
    await _open(tester, expectedCash: Money.fromYuan(507));
    await tester.enterText(
      find.byKey(const ValueKey<String>('shift-close-cash')),
      '500',
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey<String>('shift-close-submit')));
    await tester.pumpAndSettle();
    expect(find.text('现金差异确认'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

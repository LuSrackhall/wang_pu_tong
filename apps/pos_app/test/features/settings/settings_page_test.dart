// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/app/app.dart';
import 'package:pos_app/app/device/device_info.dart';
import 'package:pos_app/app/logging/app_logger.dart';

void main() {
  testWidgets('设置页可进入设备信息页', (WidgetTester tester) async {
    final AppLogger logger = AppLogger();
    addTearDown(logger.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceInfoProvider.overrideWithValue(
            const DeviceInfo(
              appVersion: '9.9.9',
              platform: 'android',
              osVersion: 'Android 14',
              processorCount: 8,
              dartVersion: 'Dart 3.14.3',
            ),
          ),
          appLoggerProvider.overrideWithValue(logger),
        ],
        child: const WangPuTongApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
    await tester.pumpAndSettle();
    expect(find.text('设备信息'), findsOneWidget);
    expect(find.text('诊断日志'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);

    await tester.tap(find.text('设备信息'));
    await tester.pumpAndSettle();
    expect(find.text('9.9.9'), findsOneWidget);
    expect(find.text('Android'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
  });
}

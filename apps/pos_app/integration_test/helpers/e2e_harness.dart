// 固定 E2E 公共 harness：初始化测试绑定、重置真实 SQLite 账本、启动真实 App
// 与稳定等待助手。不 override 任何 provider，走真实 App 依赖图。

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pos_app/main.dart' as app;
import 'package:sqlite3/sqlite3.dart' show Database;

/// 账本数据库文件名：与 lib/app/ledger/ledger_providers.dart 的路径一致。
const String ledgerDatabaseFileName = 'wang_pu_tong_ledger.db';

/// 初始化 IntegrationTestWidgetsFlutterBinding；每个测试文件 main() 开头调用一次。
IntegrationTestWidgetsFlutterBinding initE2EBinding() {
  return IntegrationTestWidgetsFlutterBinding.ensureInitialized();
}

/// 删除应用支持目录下的真实账本数据库及 WAL/SHM 伴随文件，
/// 再在空账本里预置一个 device_id。
///
/// 每个用例前调用，保证从「首次启动」的空账本开始。device_id 必须预置：
/// App 启动时 HubSyncBootstrap 的同步控制器会经 storeConfigRepositoryProvider
/// 读账本，它要求 device_id 已存在，否则抛
/// 「账本缺少 device_id，无法加载店铺配置」的 StateError（真实首次启动由
/// CheckoutRepository 打开时再补写，但启动期 provider 的先后顺序会先读到空值）。
Future<void> resetLedger() async {
  final Directory directory = await getApplicationSupportDirectory();
  for (final String suffix in <String>['', '-wal', '-shm']) {
    final File file = File('${directory.path}/$ledgerDatabaseFileName$suffix');
    if (await file.exists()) {
      await file.delete();
    }
  }
  final Database database = openLedgerDatabase(
    '${directory.path}/$ledgerDatabaseFileName',
  );
  try {
    SqliteEventStore(database).setMeta('device_id', newEventId());
  } finally {
    database.dispose();
  }
}

/// 启动真实 App：直接调用 app.main()，并等待首帧稳定。
///
/// app.main() 的 AppErrorHandler 会覆盖 FlutterError.onError、ErrorWidget.builder
/// 与 PlatformDispatcher.onError（生产行为）。测试里要在启动后还原 flutter_test
/// 绑定安装的处理器，否则测试失败时 _pendingExceptionDetails 为空、binding 断言
/// 失败，`flutter test` 会一直挂到超时而不是报错退出。
Future<void> launchApp(WidgetTester tester) async {
  final FlutterExceptionHandler? savedOnError = FlutterError.onError;
  final ErrorWidgetBuilder savedErrorWidgetBuilder = ErrorWidget.builder;
  final ui.ErrorCallback? savedPlatformOnError =
      ui.PlatformDispatcher.instance.onError;
  app.main();
  FlutterError.onError = savedOnError;
  ErrorWidget.builder = savedErrorWidgetBuilder;
  ui.PlatformDispatcher.instance.onError = savedPlatformOnError;
  await tester.pump();
  await pumpUntilVisible(tester, find.byType(MaterialApp));
  await tester.pumpAndSettle();
}

/// 轮询等待 [finder] 可见，默认最多 30 秒。
Future<void> pumpUntilVisible(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final int attempts = timeout.inMilliseconds ~/ 100;
  for (int i = 0; i < attempts; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) {
      return;
    }
    if (i == 0 || i == 1 || i == 2 || i % 50 == 0) {
      debugPrint(
        '[E2E-DIAG] pumpUntilVisible i=$i count=${finder.evaluate().length} '
        'insets=${tester.view.viewInsets.bottom}',
      );
    }
  }
  fail('pumpUntilVisible 超时（${timeout.inSeconds} 秒）：$finder');
}

/// 轮询等待 [finder] 从控件树消失，默认最多 30 秒。
Future<void> pumpUntilGone(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final int attempts = timeout.inMilliseconds ~/ 100;
  for (int i = 0; i < attempts; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isEmpty) {
      return;
    }
  }
  fail('pumpUntilGone 超时（${timeout.inSeconds} 秒）：$finder');
}

/// 当前页第一个纵向滚动容器（跳过 TabBarView 这类横向 Scrollable）。
///
/// 多行 TextField（maxLines > 1）的 EditableText 内部也有一个 AxisDirection.down
/// 的 Scrollable；要跳过它，否则滚动输入框时列表纹丝不动。
Finder firstVerticalScrollable() {
  return find.byElementPredicate((Element element) {
    final Widget widget = element.widget;
    if (widget is! Scrollable || widget.axisDirection != AxisDirection.down) {
      return false;
    }
    return element.findAncestorWidgetOfExactType<EditableText>() == null;
  }).first;
}

/// 等控件可点/可输入：先等它出现，必要时滚动列表，再把它滚进视口。
///
/// 查找默认跳过 offstage，长列表里视口外的子项既不在控件树也可能被判定为
/// offstage。这里先把列表滚回顶部，再按 ScrollableState.position 逐段向下
/// 扫描（不依赖 tester.drag：拖拽起点落在 TextField 内部 Scrollable 上时
/// 手势会被它抢走，列表纹丝不动），找到后用 `ensureVisible` 对齐视口。
Future<void> _ensureBuilt(WidgetTester tester, Finder finder) async {
  final int startCount = finder.evaluate().length;
  for (int i = 0; i < 20 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  final int afterWaitCount = finder.evaluate().length;
  debugPrint(
    '[E2E-DIAG] _ensureBuilt start=$startCount afterWait=$afterWaitCount '
    'insets=${tester.view.viewInsets.bottom} dpr=${tester.view.devicePixelRatio}',
  );
  if (finder.evaluate().isEmpty) {
    final Finder scrollable = firstVerticalScrollable();
    debugPrint('[E2E-DIAG] scrollable matches=${scrollable.evaluate().length}');
    if (scrollable.evaluate().isNotEmpty) {
      final ScrollableState state = tester.state<ScrollableState>(scrollable);
      final ScrollPosition position = state.position;
      debugPrint(
        '[E2E-DIAG] before jump: vp=${position.viewportDimension} '
        'min=${position.minScrollExtent} max=${position.maxScrollExtent} '
        'pixels=${position.pixels}',
      );
      position.jumpTo(position.minScrollExtent);
      await tester.pump();
      debugPrint(
        '[E2E-DIAG] after min jump: pixels=${position.pixels} '
        'max=${position.maxScrollExtent} found=${finder.evaluate().length}',
      );
      for (
        int i = 0;
        i < 40 &&
            finder.evaluate().isEmpty &&
            position.pixels < position.maxScrollExtent;
        i++
      ) {
        final double step = math.max(200.0, position.viewportDimension * 0.8);
        position.jumpTo(
          math.min(position.pixels + step, position.maxScrollExtent),
        );
        await tester.pump();
        debugPrint(
          '[E2E-DIAG] step $i pixels=${position.pixels} '
          'max=${position.maxScrollExtent} found=${finder.evaluate().length}',
        );
      }
      await tester.pumpAndSettle();
      debugPrint(
        '[E2E-DIAG] after settle: pixels=${position.pixels} '
        'found=${finder.evaluate().length}',
      );
    }
  }
  debugPrint(
    '[E2E-DIAG] before pumpUntilVisible count=${finder.evaluate().length}',
  );
  await pumpUntilVisible(tester, finder);
  try {
    await tester.ensureVisible(finder.first);
    await tester.pumpAndSettle();
  } on Object {
    // 不在可滚动容器里，无需滚动。
  }
}

/// 把 [finder] 命中的控件滚进视口（不点击），用于断言前的可见性准备。
Future<void> revealFinder(WidgetTester tester, Finder finder) {
  return _ensureBuilt(tester, finder);
}

/// 按 `ValueKey<String>` 把控件滚进视口（不点击）。
Future<void> revealByKey(WidgetTester tester, String key) {
  return _ensureBuilt(tester, find.byKey(ValueKey<String>(key)));
}

/// 按 `ValueKey<String>` 点击并等待界面稳定。
Future<void> tapByKey(WidgetTester tester, String key) async {
  final Finder finder = find.byKey(ValueKey<String>(key));
  await _ensureBuilt(tester, finder);
  await pumpUntilVisible(tester, finder);
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

/// 按文本点击（多个命中时取第一个）。
Future<void> tapByText(WidgetTester tester, String text) async {
  final Finder finder = find.text(text);
  await _ensureBuilt(tester, finder);
  await pumpUntilVisible(tester, finder);
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

/// 向输入框填字并等待一帧。
Future<void> enterText(WidgetTester tester, Finder finder, String text) async {
  await _ensureBuilt(tester, finder);
  await pumpUntilVisible(tester, finder);
  await tester.enterText(finder, text);
  await tester.pump();
}

/// 按 `ValueKey<String>` 向输入框填字。
Future<void> enterTextByKey(WidgetTester tester, String key, String text) {
  return enterText(tester, find.byKey(ValueKey<String>(key)), text);
}

/// 匹配 key 以 [prefix] 开头的控件（用于带动态 productId 的 key）。
Finder findKeyStartingWith(String prefix) {
  return find.byWidgetPredicate((Widget widget) {
    final Key? key = widget.key;
    return key is ValueKey<String> && key.value.startsWith(prefix);
  });
}

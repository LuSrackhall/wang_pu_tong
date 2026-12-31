// 固定 E2E 公共 harness：初始化测试绑定、重置真实 SQLite 账本、启动真实 App
// 与稳定等待助手。不 override 任何 provider，走真实 App 依赖图。

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show HitTestEntry, HitTestResult;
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
/// 再在空账本里预置管理授权码；默认同时预置一个 device_id。
///
/// 每个用例前调用，保证从「首次启动」的空账本开始。空账本首次读取店铺配置
/// 时 storeConfigRepositoryProvider 的 ensureDeviceId 会自动补建 device_id
/// （#84 8c2fde9 修复）；验证该路径的用例可传 [seedDeviceId] = false。
Future<void> resetLedger({bool seedDeviceId = true}) async {
  final Directory directory = await getApplicationSupportDirectory();
  for (final String suffix in <String>['', '-wal', '-shm']) {
    final File file = File('${directory.path}/$ledgerDatabaseFileName$suffix');
    if (await file.exists()) {
      await file.delete();
    }
  }
  // 固定 E2E 测试隔离：清理上一轮遗留的反馈草稿与附件缓存，
  // 防止未提交草稿或 dispose 末次保存跨旅程污染断言。
  // 不触碰 feedback/history.json，也不改变生产备份/同步行为。
  final Directory feedbackDir = Directory('${directory.path}/feedback');
  if (await feedbackDir.exists()) {
    for (final FileSystemEntity entity in await feedbackDir.list().toList()) {
      final String name = entity.uri.pathSegments.last;
      if (entity is File &&
          (name == 'drafts.json' ||
              (name.startsWith('drafts.json.') && name.endsWith('.tmp')))) {
        await _deleteFileWithRetry(entity);
      }
    }
  }
  final Directory attachmentsDir = Directory(
    '${feedbackDir.path}/draft_attachments',
  );
  await _deleteDirectoryWithRetry(attachmentsDir);
  final Directory pickedSourceDir = Directory(
    '${directory.path}/e2e_feedback_picked',
  );
  await _deleteDirectoryWithRetry(pickedSourceDir);
  final File unpackPreferenceFile = File(
    '${directory.path}/stock/unpack_preference.json',
  );
  if (await unpackPreferenceFile.exists()) {
    await _deleteFileWithRetry(unpackPreferenceFile);
  }
  final Database database = openLedgerDatabase(
    '${directory.path}/$ledgerDatabaseFileName',
  );
  try {
    final SqliteEventStore store = SqliteEventStore(database);
    if (seedDeviceId) {
      store.setMeta('device_id', newEventId());
    }
    // 管理授权码不再提供 8888 默认值，E2E 显式预置一个已设置的授权码。
    store.setMeta('checkout.manager_pin', '8888');
  } finally {
    database.dispose();
  }
}

Future<void> _deleteFileWithRetry(File file) async {
  for (int attempt = 0; attempt < 20; attempt++) {
    try {
      if (await file.exists()) {
        await file.delete();
      }
      return;
    } on FileSystemException {
      if (attempt == 19) {
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

Future<void> _deleteDirectoryWithRetry(Directory directory) async {
  for (int attempt = 0; attempt < 20; attempt++) {
    try {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
      return;
    } on FileSystemException {
      if (attempt == 19) {
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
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

/// 轮询等待按 `ValueKey<String>` 的输入框出现且预填文本非空，返回文本。
Future<String> pumpUntilTextFieldText(
  WidgetTester tester,
  String key, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final Finder finder = find.byKey(ValueKey<String>(key));
  final int attempts = timeout.inMilliseconds ~/ 100;
  for (int i = 0; i < attempts; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) {
      final String text =
          tester.widget<TextField>(finder).controller?.text ?? '';
      if (text.isNotEmpty) {
        return text;
      }
    }
  }
  fail('pumpUntilTextFieldText 超时（${timeout.inSeconds} 秒）：$key');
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
/// offstage。输入框聚焦后 Android 软键盘会异步改变 viewInsets，把 ListView
/// 视口缩小、已构建的字段裁出控件树：轮询等待和滚动扫描要在同一个循环里
/// 轮番做，且 ensureVisible/pumpAndSettle 之后还要复检 finder 仍在——期间
/// viewInsets 仍可变把刚对齐的字段再次裁掉，不在就回到循环继续找，不能
/// 当成功直接返回（return-authorized-by-field 30 秒超时复发）。
///
/// [requireHitTest] 为 false 时只要求 [finder] 已构建并滚入视口（reveal 断言前
/// 的可见性准备）；点击、输入路径保持默认 true——iOS 软键盘弹出后视口缩小，
/// 长文本（如 feedback-package-preview-text，850 高）的中心点被裁到视口外，
/// 中心命中校验永远不成立，会在本循环里空转到 watchdog 300s 终止。
Future<void> _ensureBuilt(
  WidgetTester tester,
  Finder finder, {
  bool requireHitTest = true,
}) async {
  for (int i = 0; i < 300; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isEmpty) {
      if (i % 5 == 0) {
        await _scrollToFinder(tester, finder);
      }
      continue;
    }
    try {
      await tester.ensureVisible(finder.first);
      await tester.pumpAndSettle();
    } on Object {
      // 不在可滚动容器里，无需滚动。
    }
    if (finder.evaluate().isNotEmpty &&
        (!requireHitTest || _isHitTestable(tester, finder.first))) {
      return;
    }
  }
  fail('pumpUntilVisible 超时（30 秒）：$finder');
}

/// 校验控件中心点确实能被指针命中，排除被 AppBar 遮挡或裁出视口的情况。
///
/// 与 WidgetController.tap 的 warnIfMissed 判定一致：命中路径里要包含控件自身的
/// RenderBox（或其祖先）。不能用内容区滚动视口矩形做裁剪判定，否则底部导航等
/// 滚动容器之外的控件会被误判为不可命中。
bool _isHitTestable(WidgetTester tester, Finder finder) {
  final RenderBox? box = tester.renderObjectList<RenderBox>(finder).firstOrNull;
  if (box == null || !box.hasSize) {
    return false;
  }
  final Offset center = tester.getCenter(finder, warnIfMissed: false);
  final HitTestResult result = tester.hitTestOnBinding(center);
  return result.path.any(
    (HitTestEntry entry) => _isRenderObjectAncestor(box, entry.target),
  );
}

bool _isRenderObjectAncestor(RenderObject box, Object target) {
  if (target == box) {
    return true;
  }
  if (target is! RenderObject) {
    return false;
  }
  for (
    RenderObject? current = target.parent;
    current != null;
    current = current.parent
  ) {
    if (current == box) {
      return true;
    }
  }
  return false;
}

/// 把列表滚回顶部并按视口高度向下扫描，直到 [finder] 命中或扫到底。
Future<void> _scrollToFinder(WidgetTester tester, Finder finder) async {
  final Finder scrollable = firstVerticalScrollable();
  if (scrollable.evaluate().isEmpty) {
    return;
  }
  final ScrollableState state = tester.state<ScrollableState>(scrollable);
  final ScrollPosition position = state.position;
  position.jumpTo(position.minScrollExtent);
  await tester.pump();
  for (
    int i = 0;
    i < 40 &&
        finder.evaluate().isEmpty &&
        position.pixels < position.maxScrollExtent;
    i++
  ) {
    final double step = math.max(200.0, position.viewportDimension * 0.8);
    position.jumpTo(math.min(position.pixels + step, position.maxScrollExtent));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

/// 把 [finder] 命中的控件滚进视口（不点击），用于断言前的可见性准备。
Future<void> revealFinder(WidgetTester tester, Finder finder) {
  return _ensureBuilt(tester, finder, requireHitTest: false);
}

/// 按 `ValueKey<String>` 把控件滚进视口（不点击）。
Future<void> revealByKey(WidgetTester tester, String key) {
  return _ensureBuilt(
    tester,
    find.byKey(ValueKey<String>(key)),
    requireHitTest: false,
  );
}

/// 按 `ValueKey<String>` 点击并等待界面稳定。
Future<void> tapByKey(WidgetTester tester, String key) async {
  final Finder finder = find.byKey(ValueKey<String>(key));
  await _ensureBuilt(tester, finder);
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

/// 按文本点击（多个命中时取第一个）。
Future<void> tapByText(WidgetTester tester, String text) async {
  final Finder finder = find.text(text);
  await _ensureBuilt(tester, finder);
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

/// 向输入框填字并等待一帧。
Future<void> enterText(WidgetTester tester, Finder finder, String text) async {
  await _ensureBuilt(tester, finder);
  await tester.enterText(finder, text);
  await tester.pump();
}

/// 按 `ValueKey<String>` 向输入框填字。
Future<void> enterTextByKey(WidgetTester tester, String key, String text) {
  return enterText(tester, find.byKey(ValueKey<String>(key)), text);
}

/// 匹配 key 以 [prefix] 开头的控件（用于带动态 stockUnitId 的 key）。
Finder findKeyStartingWith(String prefix) {
  return find.byWidgetPredicate((Widget widget) {
    final Key? key = widget.key;
    return key is ValueKey<String> && key.value.startsWith(prefix);
  });
}

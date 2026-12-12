import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

/// 初始化 Windows 桌面适配：窗口尺寸/位置记忆、托盘与全局快捷键。
///
/// 非 Windows 平台直接返回；初始化失败只记录日志，不阻塞应用启动。
Future<void> initializeWindowsDesktop() async {
  if (!Platform.isWindows) {
    return;
  }
  try {
    await _WindowsDesktopController().initialize();
  } catch (error, stackTrace) {
    debugPrint('Windows 桌面适配初始化失败：$error\n$stackTrace');
  }
}

/// 让 POS 窗口以桌面应用方式运行：关闭进托盘、记住窗口位置、
/// Ctrl+Alt+P 全局显示/隐藏。
class _WindowsDesktopController with WindowListener, TrayListener {
  static const String _windowStateRelativePath = 'desktop/window_state.json';
  static const Size _defaultSize = Size(1280, 800);
  static const Size _minimumSize = Size(1024, 640);
  static const String _showWindowMenuKey = 'show_window';
  static const String _exitAppMenuKey = 'exit_app';

  Timer? _saveBoundsTimer;

  Future<void> initialize() async {
    await windowManager.ensureInitialized();
    final Rect? savedBounds = await _readSavedBounds();
    final WindowOptions options = WindowOptions(
      size: savedBounds?.size ?? _defaultSize,
      minimumSize: _minimumSize,
      center: savedBounds == null,
      title: '旺铺通',
    );
    windowManager.addListener(this);
    await windowManager.setPreventClose(true);
    await windowManager.waitUntilReadyToShow(options);
    if (savedBounds != null) {
      await windowManager.setBounds(savedBounds);
    }
    await windowManager.show();
    await windowManager.focus();
    await _initializeTray();
    await _initializeGlobalHotKey();
  }

  Future<void> _initializeTray() async {
    trayManager.addListener(this);
    await trayManager.setIcon('assets/tray/app_icon.ico');
    await trayManager.setToolTip('旺铺通');
    await trayManager.setContextMenu(
      Menu(
        items: <MenuItem>[
          MenuItem(key: _showWindowMenuKey, label: '显示主窗口'),
          MenuItem.separator(),
          MenuItem(key: _exitAppMenuKey, label: '退出'),
        ],
      ),
    );
  }

  Future<void> _initializeGlobalHotKey() async {
    final HotKey hotKey = HotKey(
      key: PhysicalKeyboardKey.keyP,
      modifiers: <HotKeyModifier>[HotKeyModifier.control, HotKeyModifier.alt],
      scope: HotKeyScope.system,
    );
    await hotKeyManager.register(
      hotKey,
      keyDownHandler: (HotKey hotKey) => unawaited(_toggleWindow()),
    );
  }

  Future<void> _toggleWindow() async {
    if (await windowManager.isVisible()) {
      await windowManager.hide();
    } else {
      await _showWindow();
    }
  }

  Future<void> _showWindow() async {
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _exitApp() async {
    _saveBoundsTimer?.cancel();
    await windowManager.setPreventClose(false);
    await windowManager.close();
  }

  @override
  void onWindowClose() {
    // 关闭按钮进入托盘，保证收银窗口不会被误关；退出走托盘菜单。
    unawaited(windowManager.hide());
  }

  @override
  void onWindowMoved() {
    _scheduleBoundsSave();
  }

  @override
  void onWindowResized() {
    _scheduleBoundsSave();
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(_showWindow());
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(trayManager.popUpContextMenu());
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    if (menuItem.key == _showWindowMenuKey) {
      unawaited(_showWindow());
    } else if (menuItem.key == _exitAppMenuKey) {
      unawaited(_exitApp());
    }
  }

  void _scheduleBoundsSave() {
    _saveBoundsTimer?.cancel();
    _saveBoundsTimer = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(_saveBounds()),
    );
  }

  Future<void> _saveBounds() async {
    try {
      final Rect bounds = await windowManager.getBounds();
      final Directory directory = await getApplicationSupportDirectory();
      final File file = File('${directory.path}/$_windowStateRelativePath');
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode(<String, double>{
          'x': bounds.left,
          'y': bounds.top,
          'width': bounds.width,
          'height': bounds.height,
        }),
        flush: true,
      );
    } catch (error) {
      debugPrint('保存窗口位置失败：$error');
    }
  }

  Future<Rect?> _readSavedBounds() async {
    try {
      final Directory directory = await getApplicationSupportDirectory();
      final File file = File('${directory.path}/$_windowStateRelativePath');
      if (!await file.exists()) {
        return null;
      }
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, Object?>) {
        return null;
      }
      final double? x = (decoded['x'] as num?)?.toDouble();
      final double? y = (decoded['y'] as num?)?.toDouble();
      final double? width = (decoded['width'] as num?)?.toDouble();
      final double? height = (decoded['height'] as num?)?.toDouble();
      if (x == null || y == null || width == null || height == null) {
        return null;
      }
      if (width < _minimumSize.width || height < _minimumSize.height) {
        return null;
      }
      return Rect.fromLTWH(x, y, width, height);
    } on FormatException {
      return null;
    }
  }
}

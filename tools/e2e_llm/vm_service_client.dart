import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 最小 VM Service JSON-RPC 2.0 客户端：基于 dart:io WebSocket，无第三方依赖。
class VmServiceClient {
  VmServiceClient._(this._socket) {
    _subscription = _socket.listen(_onMessage);
  }

  final WebSocket _socket;
  late final StreamSubscription<dynamic> _subscription;
  final Map<int, Completer<Map<String, Object?>>> _pending =
      <int, Completer<Map<String, Object?>>>{};
  int _nextId = 1;
  bool _closed = false;

  static Future<VmServiceClient> connect(String wsUri) async {
    final WebSocket socket = await WebSocket.connect(wsUri);
    return VmServiceClient._(socket);
  }

  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?> params = const <String, Object?>{},
  ]) {
    if (_closed) {
      return Future<Map<String, Object?>>.error(StateError('VM Service 连接已关闭'));
    }
    final int id = _nextId++;
    final Completer<Map<String, Object?>> completer =
        Completer<Map<String, Object?>>();
    _pending[id] = completer;
    _socket.add(
      jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    return completer.future.timeout(
      const Duration(seconds: 120),
      onTimeout: () {
        _pending.remove(id);
        throw TimeoutException('VM Service 调用超时：$method');
      },
    );
  }

  void _onMessage(dynamic message) {
    if (message is! String) {
      return;
    }
    final Object? decoded = jsonDecode(message);
    if (decoded is! Map<String, Object?>) {
      return;
    }
    final Object? id = decoded['id'];
    if (id is! int) {
      return;
    }
    final Completer<Map<String, Object?>>? completer = _pending.remove(id);
    if (completer == null) {
      return;
    }
    final Object? error = decoded['error'];
    if (error != null) {
      completer.completeError(StateError('VM Service 错误：$error'));
      return;
    }
    final Object? result = decoded['result'];
    if (result is Map<String, Object?>) {
      completer.complete(result);
    } else {
      completer.complete(<String, Object?>{});
    }
  }

  Future<void> close() async {
    _closed = true;
    for (final Completer<Map<String, Object?>> completer
        in _pending.values.toList()) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('VM Service 连接已关闭'));
      }
    }
    _pending.clear();
    await _subscription.cancel();
    await _socket.close();
  }
}

/// 从 getIsolate 的 libraries 列表里找评估表达式用的库 id。
///
/// 默认优先使用应用自己的 `package:pos_app/app/shell/app_shell.dart`：
/// 它同时 import 了 flutter/material.dart 与 flutter/services.dart，
/// `evaluate` 在该库作用域里可以访问 WidgetsBinding、PointerDownEvent、
/// ServicesBinding、JSONMessageCodec 等符号。
String findEvaluationLibraryId(
  Map<String, Object?> isolate, {
  List<String> preferredUris = const <String>[
    'package:pos_app/app/shell/app_shell.dart',
  ],
}) {
  final Object? libraries = isolate['libraries'];
  if (libraries is! List<Object?>) {
    throw StateError('getIsolate 未返回 libraries');
  }
  final List<Map<String, Object?>> parsed = <Map<String, Object?>>[];
  for (final Object? item in libraries) {
    if (item is Map<String, Object?>) {
      parsed.add(item);
    }
  }
  for (final String preferred in preferredUris) {
    for (final Map<String, Object?> lib in parsed) {
      if (lib['uri'] == preferred) {
        final Object? id = lib['id'];
        if (id is String) {
          return id;
        }
      }
    }
  }
  for (final Map<String, Object?> lib in parsed) {
    final Object? uri = lib['uri'];
    final Object? id = lib['id'];
    if (uri is String && uri.startsWith('package:pos_app/') && id is String) {
      return id;
    }
  }
  throw StateError('未找到可用于 evaluate 的应用库');
}

/// 取 isolate 的 id（应用只有一个主 isolate）。
String firstIsolateId(Map<String, Object?> vm) {
  final Object? isolates = vm['isolates'];
  if (isolates is List<Object?>) {
    for (final Object? item in isolates) {
      if (item is Map<String, Object?>) {
        final Object? id = item['id'];
        if (id is String && id.isNotEmpty) {
          return id;
        }
      }
    }
  }
  throw StateError('getVM 未返回 isolate');
}

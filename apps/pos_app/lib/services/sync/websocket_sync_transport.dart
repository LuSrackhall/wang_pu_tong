import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ledger_core/ledger_core.dart';

/// 基于 WebSocket 文本帧的同步消息通道。
final class WebSocketSyncChannel implements SyncMessageChannel {
  WebSocketSyncChannel(this._socket) {
    _subscription = _socket.listen(
      _onData,
      onError: (Object error, StackTrace stackTrace) => _fail(error),
      onDone: () => _fail(
        const SyncException(
          SyncErrorCode.transportClosed,
          'connection closed by peer',
        ),
      ),
    );
  }

  final WebSocket _socket;
  late final StreamSubscription<dynamic> _subscription;
  final List<Map<String, Object?>> _buffer = <Map<String, Object?>>[];
  final List<Completer<Map<String, Object?>>> _waiters =
      <Completer<Map<String, Object?>>>[];
  Object? _failure;
  bool _closed = false;

  @override
  Future<void> send(Map<String, Object?> message) async {
    if (_closed) {
      throw const SyncException(
        SyncErrorCode.transportClosed,
        'connection is closed',
      );
    }
    _socket.add(jsonEncode(message));
  }

  @override
  Future<Map<String, Object?>> receive({Duration? timeout}) {
    if (_buffer.isNotEmpty) {
      return Future<Map<String, Object?>>.value(_buffer.removeAt(0));
    }
    final failure = _failure;
    if (failure != null) {
      return Future<Map<String, Object?>>.error(failure);
    }
    final completer = Completer<Map<String, Object?>>();
    _waiters.add(completer);
    if (timeout == null) {
      return completer.future;
    }
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _waiters.remove(completer);
        throw const SyncException(
          SyncErrorCode.transportClosed,
          'timed out waiting for sync message',
        );
      },
    );
  }

  void _onData(dynamic raw) {
    if (raw is! String) {
      _fail(
        const SyncException(
          SyncErrorCode.malformedMessage,
          'sync frame must be a text frame',
        ),
      );
      return;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      _fail(
        const SyncException(
          SyncErrorCode.malformedMessage,
          'sync frame is not valid JSON',
        ),
      );
      return;
    }
    if (decoded is! Map) {
      _fail(
        const SyncException(
          SyncErrorCode.malformedMessage,
          'sync frame must be a JSON object',
        ),
      );
      return;
    }
    final message = Map<String, Object?>.from(decoded);
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete(message);
    } else {
      _buffer.add(message);
    }
  }

  void _fail(Object error) {
    _failure = error;
    for (final waiter in _waiters) {
      if (!waiter.isCompleted) {
        waiter.completeError(error);
      }
    }
    _waiters.clear();
  }

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    await _subscription.cancel();
    await _socket.close();
  }
}

/// 建立到对端的 WebSocket 同步连接。
final class WebSocketSyncTransport {
  const WebSocketSyncTransport();

  Future<SyncMessageChannel> connect(
    SyncPeerAddress address, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final String host = address.host.contains(':')
        ? '[${address.host}]'
        : address.host;
    final socket = await WebSocket.connect(
      'ws://$host:${address.port}',
    ).timeout(timeout);
    return WebSocketSyncChannel(socket);
  }
}

/// 接受 WebSocket 同步连接的局域网服务端。
///
/// 每条连接创建独立的 [SyncServerSession]，多设备并发由传输层处理。
final class WebSocketSyncServer {
  WebSocketSyncServer({required this.sessionFactory, this.httpHandler});

  final SyncServerSession Function() sessionFactory;

  /// 非 WebSocket 的普通 HTTP 请求处理器；为空时返回 400。
  final Future<void> Function(HttpRequest request)? httpHandler;

  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;

  bool get isRunning => _server != null;

  int get port => _server?.port ?? 0;

  Future<int> start({int port = 8765}) async {
    if (_server != null) {
      return _server!.port;
    }
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv6, port);
    } on SocketException {
      // 部分平台不支持 IPv6 任意地址监听时回退 IPv4。
      server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    }
    _server = server;
    _subscription = server.listen(_handleRequest);
    return server.port;
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    await _server?.close(force: true);
    _server = null;
  }

  /// 对端可尝试连接的局域网 IPv4 地址。
  static Future<List<String>> localAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    return <String>[
      for (final interface in interfaces)
        for (final address in interface.addresses) address.address,
    ];
  }

  Future<void> _handleRequest(HttpRequest request) async {
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      final handler = httpHandler;
      if (handler != null) {
        await handler(request);
        return;
      }
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    final channel = WebSocketSyncChannel(socket);
    try {
      await sessionFactory().serve(channel);
    } finally {
      await channel.close();
    }
  }
}

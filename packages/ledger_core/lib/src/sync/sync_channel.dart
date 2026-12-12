/// 同步协议使用的双向消息通道。
///
/// 协议层只依赖本接口，不感知 WebSocket、进程内队列或其他传输实现；
/// 传输层负责连接、消息帧序列化与断线检测。消息体是 JSON 兼容的
/// `Map<String, Object?>`。
abstract interface class SyncMessageChannel {
  /// 发送一条消息。
  Future<void> send(Map<String, Object?> message);

  /// 接收下一条消息。
  ///
  /// [timeout] 超时后应抛出 [SyncException]（`transport_closed`），由
  /// 协议层统一处理。
  Future<Map<String, Object?>> receive({Duration? timeout});

  /// 关闭通道。
  Future<void> close();
}

/// 对端地址（局域网主机 + 端口）。
final class SyncPeerAddress {
  const SyncPeerAddress({required this.host, required this.port});

  final String host;
  final int port;

  @override
  String toString() => '$host:$port';
}

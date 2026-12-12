/// 纯 Dart 同步协议：Hello、版本向量差集、事件批次、Ack、快照回拉与
/// 断点续传。协议层与传输层（[SyncMessageChannel]）和存储层
/// （[SyncLedger]）解耦。
library;

export 'memory_sync_ledger.dart';
export 'sync_channel.dart';
export 'sync_client.dart';
export 'sync_ledger.dart';
export 'sync_protocol.dart';
export 'sync_server.dart';
export 'sync_vector.dart';

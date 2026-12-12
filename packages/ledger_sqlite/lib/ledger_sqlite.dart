/// 旺铺通 SQLite 事件存储与局域网同步原语。
library;

export 'src/database.dart';
export 'src/event.dart';
export 'src/event_store.dart';
export 'src/migrations.dart';
export 'src/projection_store.dart';
export 'src/sync/sync_client.dart';
export 'src/sync/sync_protocol.dart';
export 'src/sync/sync_server.dart';

/// 事件存储库版本。
const String ledgerSqliteVersion = '0.1.0';

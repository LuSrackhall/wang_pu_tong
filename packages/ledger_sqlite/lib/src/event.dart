/// 事件模型统一由 `ledger_core` 提供。
///
/// Phase 0 spike 曾在此定义过一套 `StoredEvent`/`Hlc` 原型；Phase 1 起
/// `ledger_sqlite` 只保留兼容别名，事件领域模型以 `ledger_core` 为准。
library;

import 'package:ledger_core/ledger_core.dart';

export 'package:ledger_core/ledger_core.dart';

/// 事件版本向量：设备 ID -> 已见最大 seq。
typedef VersionVector = Map<String, int>;

/// Phase 0 名称，等价于 [LedgerEvent]。
typedef StoredEvent = LedgerEvent;

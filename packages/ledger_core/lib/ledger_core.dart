/// 旺铺通事件账本核心库。
///
/// 事件模型、投影、同步协议与混合逻辑时钟（HLC）均为纯 Dart 实现，
/// 不依赖 Flutter。
library;

export 'src/event.dart';
export 'src/hlc.dart';
export 'src/projections/inventory_projection.dart';
export 'src/projections/ledger_projection.dart';
export 'src/projections/product_projection.dart';
export 'src/projections/projection_snapshot.dart';
export 'src/projections/sales_projection.dart';
export 'src/projections/shift_projection.dart';

/// 事件账本核心库版本。
const String ledgerCoreVersion = '0.1.0';

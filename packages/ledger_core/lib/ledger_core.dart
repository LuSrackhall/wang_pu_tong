/// 旺铺通事件账本核心库。
///
/// 事件模型、投影、同步协议与混合逻辑时钟（HLC）均为纯 Dart 实现，
/// 不依赖 Flutter。
library;

export 'src/device/device_identity.dart';
export 'src/device/paired_device.dart';
export 'src/device/pairing_invite.dart';
export 'src/device/peer_discovery.dart';
export 'src/event.dart';
export 'src/hlc.dart';
export 'src/import_export/backup_encryption.dart';
export 'src/import_export/export_manifest.dart';
export 'src/import_export/import_report.dart';
export 'src/import_export/ledger_export_bundle.dart';
export 'src/import_export/ledger_exporter.dart';
export 'src/import_export/ledger_importer.dart';
export 'src/money.dart';
export 'src/projections/inventory_projection.dart';
export 'src/projections/ledger_projection.dart';
export 'src/projections/product_projection.dart';
export 'src/projections/projection_snapshot.dart';
export 'src/projections/purchase_projection.dart';
export 'src/projections/sales_projection.dart';
export 'src/projections/shift_projection.dart';
export 'src/projections/stock_unit_projection.dart';
export 'src/projections/store_settings_projection.dart';
export 'src/simulation/deterministic_random.dart';
export 'src/simulation/event_id_generator.dart';
export 'src/simulation/network.dart';
export 'src/simulation/simulated_device.dart';
export 'src/simulation/simulated_ledger.dart';
export 'src/simulation/simulation.dart';
export 'src/simulation/simulation_plan.dart';
export 'src/simulation/simulation_report.dart';
export 'src/simulation/simulation_scheduler.dart';
export 'src/simulation/virtual_clock.dart';
export 'src/store_config.dart';
export 'src/sync/sync.dart';

/// 事件账本核心库版本。
const String ledgerCoreVersion = '0.1.0';

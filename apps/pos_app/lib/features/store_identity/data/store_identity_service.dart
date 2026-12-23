import 'package:ledger_sqlite/ledger_sqlite.dart';

/// 历史版本写入的占位店铺 ID。
///
/// 新装设备必须使用真实 UUIDv7 店铺 ID；该占位值只用于识别旧账本。
const String legacyStoreIdPlaceholder = 'local-store';

/// 店铺身份来源。
enum StoreIdentitySource {
  /// 本机首次运行自动建店或用户显式建店。
  created('created'),

  /// 通过店主机邀请加入已有店铺。
  joined('joined'),

  /// 旧版账本仅有 local-store 占位店铺 ID（历史数据不可重写）。
  legacyLocal('legacy-local');

  const StoreIdentitySource(this.wireName);

  /// 持久化到 `ledger_meta` 的字符串值。
  final String wireName;

  static StoreIdentitySource? tryParse(String? value) {
    for (final StoreIdentitySource source in values) {
      if (source.wireName == value) {
        return source;
      }
    }
    return null;
  }
}

/// 店铺身份业务错误。
final class StoreIdentityException implements Exception {
  StoreIdentityException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 店铺身份：店铺 ID、建立时间与来源。
final class StoreIdentity {
  const StoreIdentity({
    required this.storeId,
    required this.createdAt,
    required this.source,
  });

  final String storeId;
  final DateTime createdAt;
  final StoreIdentitySource source;

  /// 是否为旧版 local-store 占位账本。
  bool get isLegacyLocal => source == StoreIdentitySource.legacyLocal;

  /// 当前身份是否允许多机配对/同步。
  bool get isMultiDeviceAllowed =>
      !isLegacyLocal && isMultiDeviceAllowedStoreId(storeId);

  /// 店铺 ID 是否可用于多机拓扑（非空且不是 local-store 占位）。
  static bool isMultiDeviceAllowedStoreId(String? storeId) {
    final String? normalized = storeId?.trim();
    return normalized != null &&
        normalized.isNotEmpty &&
        normalized != legacyStoreIdPlaceholder;
  }

  /// 校验当前身份可用于多机配对/同步；不可用时抛出明确业务异常。
  void assertMultiDeviceAllowed() {
    assertMultiDeviceAllowedForStoreId(storeId, source: source);
  }

  /// 按店铺 ID（及已知来源）校验多机拓扑是否可用。
  static void assertMultiDeviceAllowedForStoreId(
    String? storeId, {
    StoreIdentitySource? source,
  }) {
    if (source == StoreIdentitySource.legacyLocal) {
      throw StoreIdentityException(
        '当前店铺数据为历史 local-store 数据，不能加入多机同步；请先导出备份并创建店铺',
      );
    }
    if (!isMultiDeviceAllowedStoreId(storeId)) {
      throw StoreIdentityException('尚未建立店铺身份，请先创建或加入店铺');
    }
  }
}

/// 店铺身份服务：首次建店、入店与多机拓扑门禁。
///
/// 身份持久化在 `ledger_meta` 的 `store_id`、`store_identity_source` 与
/// `store_created_at` 中，账本事件本身不做任何改写；已有 `local-store`
/// 历史事件时只标记 `legacy-local`，不允许再切换到多机拓扑。
final class StoreIdentityService {
  StoreIdentityService({
    DateTime Function()? clock,
    String Function()? idGenerator,
  }) : _clock = clock ?? DateTime.now,
       _idGenerator = idGenerator ?? newEventId;

  /// 店铺 ID 元数据键。
  static const String storeIdKey = 'store_id';

  /// 店铺身份来源元数据键。
  static const String sourceKey = 'store_identity_source';

  /// 店铺建立时间元数据键。
  static const String createdAtKey = 'store_created_at';

  final DateTime Function() _clock;
  final String Function() _idGenerator;
  SqliteEventStore? _eventStore;
  StoreIdentity? _identity;

  /// 最近一次初始化的店铺身份；未初始化时为 null。
  StoreIdentity? get identity => _identity;

  /// 确保事件存储具备店铺身份，重复调用幂等。
  StoreIdentity ensureInitialized(SqliteEventStore eventStore) {
    _eventStore = eventStore;
    final String? rawStoreId = eventStore.meta(storeIdKey);
    final DateTime createdAt =
        _parseDate(eventStore.meta(createdAtKey)) ?? _clock().toUtc();
    final StoreIdentitySource? persistedSource = StoreIdentitySource.tryParse(
      eventStore.meta(sourceKey),
    );
    if (StoreIdentity.isMultiDeviceAllowedStoreId(rawStoreId)) {
      final StoreIdentity identity = StoreIdentity(
        storeId: rawStoreId!.trim(),
        createdAt: createdAt,
        source: persistedSource ?? StoreIdentitySource.created,
      );
      _persist(eventStore, identity);
      _identity = identity;
      return identity;
    }
    if (eventStore.count() == 0) {
      final StoreIdentity identity = StoreIdentity(
        storeId: _idGenerator(),
        createdAt: _clock().toUtc(),
        source: StoreIdentitySource.created,
      );
      _persist(eventStore, identity);
      _identity = identity;
      return identity;
    }
    final StoreIdentity legacy = StoreIdentity(
      storeId: legacyStoreIdPlaceholder,
      createdAt: createdAt,
      source: StoreIdentitySource.legacyLocal,
    );
    _persist(eventStore, legacy);
    _identity = legacy;
    return legacy;
  }

  /// 显式建店：仅允许空账本，生成并持久化新的 UUIDv7 店铺 ID。
  StoreIdentity createStore() {
    final SqliteEventStore eventStore = _requireEventStore();
    if (eventStore.count() > 0) {
      throw StoreIdentityException('店铺数据已有记录，不能重新创建店铺；请先导出备份');
    }
    final StoreIdentity identity = StoreIdentity(
      storeId: _idGenerator(),
      createdAt: _clock().toUtc(),
      source: StoreIdentitySource.created,
    );
    _persist(eventStore, identity);
    _identity = identity;
    return identity;
  }

  /// 加入已有店铺：仅允许空账本，持久化店主机提供的店铺 ID。
  StoreIdentity joinStore(String storeId) {
    final SqliteEventStore eventStore = _requireEventStore();
    final String normalized = storeId.trim();
    if (!StoreIdentity.isMultiDeviceAllowedStoreId(normalized)) {
      throw StoreIdentityException('店铺 ID 无效：$storeId');
    }
    if (eventStore.count() > 0) {
      throw StoreIdentityException('店铺数据已有记录，不能加入其他店铺；请先导出备份');
    }
    final StoreIdentity identity = StoreIdentity(
      storeId: normalized,
      createdAt: _clock().toUtc(),
      source: StoreIdentitySource.joined,
    );
    _persist(eventStore, identity);
    _identity = identity;
    return identity;
  }

  /// 校验当前店铺身份可以切换到多机拓扑。
  void assertMultiDeviceAllowed() {
    final SqliteEventStore eventStore = _requireEventStore();
    StoreIdentity.assertMultiDeviceAllowedForStoreId(
      eventStore.meta(storeIdKey),
      source: StoreIdentitySource.tryParse(eventStore.meta(sourceKey)),
    );
  }

  SqliteEventStore _requireEventStore() {
    final SqliteEventStore? eventStore = _eventStore;
    if (eventStore == null) {
      throw StoreIdentityException('店铺身份尚未初始化');
    }
    return eventStore;
  }

  void _persist(SqliteEventStore eventStore, StoreIdentity identity) {
    _setMetaIfChanged(eventStore, storeIdKey, identity.storeId);
    _setMetaIfChanged(eventStore, sourceKey, identity.source.wireName);
    _setMetaIfChanged(
      eventStore,
      createdAtKey,
      identity.createdAt.toUtc().toIso8601String(),
    );
  }

  void _setMetaIfChanged(
    SqliteEventStore eventStore,
    String key,
    String value,
  ) {
    if (eventStore.meta(key) != value) {
      eventStore.setMeta(key, value);
    }
  }

  static DateTime? _parseDate(String? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw)?.toUtc();
  }
}

/// 便捷入口：为事件存储确保真实店铺身份。
StoreIdentity ensureStoreIdentity(SqliteEventStore eventStore) {
  return StoreIdentityService().ensureInitialized(eventStore);
}

/// 账本设备 ID 元数据键。
const String deviceIdKey = 'device_id';

/// 确保账本有本机设备 ID：首次使用时生成并持久化到账本元数据。
///
/// device_id 是事件 device_id 与同步身份的基础，空账本首次进入店主机角色、
/// 设备配对等页面时也必须可用。
String ensureDeviceId(SqliteEventStore eventStore) {
  final String? existing = eventStore.meta(deviceIdKey);
  if (existing != null && existing.isNotEmpty) {
    return existing;
  }
  final String deviceId = newEventId();
  eventStore.setMeta(deviceIdKey, deviceId);
  return deviceId;
}

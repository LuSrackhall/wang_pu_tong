import 'package:uuid/uuid.dart';

import 'hlc.dart';

/// 本构建支持的最高事件 schema 版本。
///
/// 收到高于该版本的事件时应拒绝解码，避免以旧代码误读新字段语义。
const int supportedEventSchemaVersion = 1;

const Uuid _uuid = Uuid();

/// 生成 UUIDv7 事件 ID。
///
/// UUIDv7 包含时间前缀，全局唯一且按时间基本有序，适合作为事件主键。
String newEventId() => _uuid.v7();

/// 第一版支持的事件类型及其 payload schema 版本。
enum LedgerEventType {
  saleCommitted('sale.committed', 1),
  saleVoided('sale.voided', 1),
  returnCommitted('return.committed', 1),
  stockMoved('stock.moved', 1),
  productCreated('product.created', 1),
  productUpdated('product.updated', 1),
  priceChanged('price.changed', 1),
  shiftOpened('shift.opened', 1),
  shiftClosed('shift.closed', 1),
  storeSettingsUpdated('store.settings_updated', 1),
  packagingFormCreated('packaging.form.created', 1),
  packagingFormUpdated('packaging.form.updated', 1),
  packagingFormDeactivated('packaging.form.deactivated', 1),
  packagingEdgeCreated('packaging.edge.created', 1),
  packagingEdgeUpdated('packaging.edge.updated', 1),
  packagingEdgeRemoved('packaging.edge.removed', 1),
  barcodeBindingCreated('barcode.binding.created', 1),
  barcodeBindingRemoved('barcode.binding.removed', 1);

  const LedgerEventType(this.wireName, this.schemaVersion);

  /// 事件在线路/JSON 中的类型名，如 `sale.committed`。
  final String wireName;

  /// 该事件类型当前发布的 payload schema 版本。
  final int schemaVersion;

  /// 事件领域，如 `sale`、`return`、`stock`、`product`、`price`、`shift`。
  String get category => wireName.substring(0, wireName.indexOf('.'));

  /// 按线路类型名查找事件类型，未知类型返回 null。
  static LedgerEventType? tryParse(String wireName) {
    for (final type in values) {
      if (type.wireName == wireName) {
        return type;
      }
    }
    return null;
  }

  /// 按线路类型名查找事件类型，未知类型抛出 [UnknownEventTypeException]。
  static LedgerEventType parse(String wireName) {
    final type = tryParse(wireName);
    if (type == null) {
      throw UnknownEventTypeException(wireName);
    }
    return type;
  }
}

/// 事件类型不在本构建的已知类型表内。
final class UnknownEventTypeException extends FormatException {
  UnknownEventTypeException(this.type) : super('unsupported event type: $type');

  final String type;
}

/// 事件的 schema 版本高于本构建支持的版本。
final class UnsupportedEventSchemaVersionException extends FormatException {
  UnsupportedEventSchemaVersionException(this.version, this.supported)
    : super(
        'unsupported event schema_version $version (supported: 1..$supported)',
      );

  final int version;
  final int supported;
}

/// payload 字段的期望类型。
enum PayloadFieldKind { string, integer, number, boolean, map, list, any }

/// 单个 payload 字段的 schema 定义。
final class PayloadField {
  const PayloadField(
    this.kind, {
    this.required = true,
    this.allowedValues,
    this.listElementFields = const <String, PayloadFieldKind>{},
    this.listElementOptionalFields = const <String>{},
  });

  final PayloadFieldKind kind;
  final bool required;

  /// 当 [kind] 为 [PayloadFieldKind.string] 时允许的枚举值。
  final Set<String>? allowedValues;

  /// 当 [kind] 为 [PayloadFieldKind.list] 且元素为对象时的各字段类型。
  ///
  /// 默认所有列出的字段都是必填；列在 [listElementOptionalFields] 中的
  /// 字段可省略（用于只增不改的向后兼容演进）。
  final Map<String, PayloadFieldKind> listElementFields;

  /// [listElementFields] 中允许省略的字段名。
  final Set<String> listElementOptionalFields;
}

/// 某一种事件类型的 payload schema。
final class EventPayloadSchema {
  const EventPayloadSchema({required this.eventType, required this.fields});

  final LedgerEventType eventType;
  final Map<String, PayloadField> fields;

  /// 校验 payload 是否满足 schema。
  ///
  /// 必填字段缺失、为 null 或类型不符时抛出 [FormatException]。未知字段
  /// 不报错且原样保留，以支持 schema 只增不改的向后兼容演进。
  void validate(Map<String, Object?> payload) {
    for (final entry in fields.entries) {
      final name = entry.key;
      final field = entry.value;
      if (!payload.containsKey(name)) {
        if (field.required) {
          throw FormatException(
            '${eventType.wireName} payload is missing required field "$name"',
          );
        }
        continue;
      }
      final value = payload[name];
      if (value == null) {
        if (field.required) {
          throw FormatException(
            '${eventType.wireName} payload field "$name" must not be null',
          );
        }
        continue;
      }
      _validateValue(name, field, value);
    }
  }

  void _validateValue(String name, PayloadField field, Object value) {
    switch (field.kind) {
      case PayloadFieldKind.any:
        return;
      case PayloadFieldKind.string:
        if (value is! String) {
          throw _typeError(name, 'string', value);
        }
        final allowedValues = field.allowedValues;
        if (allowedValues != null && !allowedValues.contains(value)) {
          throw FormatException(
            '${eventType.wireName} payload field "$name" must be one of '
            '${allowedValues.toList()..sort()}, got "$value"',
          );
        }
        return;
      case PayloadFieldKind.integer:
        if (value is! int) {
          throw _typeError(name, 'integer', value);
        }
        return;
      case PayloadFieldKind.number:
        if (value is! num) {
          throw _typeError(name, 'number', value);
        }
        return;
      case PayloadFieldKind.boolean:
        if (value is! bool) {
          throw _typeError(name, 'boolean', value);
        }
        return;
      case PayloadFieldKind.map:
        if (value is! Map) {
          throw _typeError(name, 'map', value);
        }
        return;
      case PayloadFieldKind.list:
        if (value is! List) {
          throw _typeError(name, 'list', value);
        }
        if (field.listElementFields.isEmpty) {
          return;
        }
        for (var index = 0; index < value.length; index++) {
          final element = value[index];
          if (element is! Map) {
            throw FormatException(
              '${eventType.wireName} payload field "$name" element $index '
              'must be a map, got ${element.runtimeType}',
            );
          }
          for (final elementField in field.listElementFields.entries) {
            final elementName = '$name[$index].${elementField.key}';
            if (!element.containsKey(elementField.key) ||
                element[elementField.key] == null) {
              if (field.listElementOptionalFields.contains(elementField.key)) {
                continue;
              }
              throw FormatException(
                '${eventType.wireName} payload is missing required field '
                '"$elementName"',
              );
            }
            _validateKind(
              elementName,
              elementField.value,
              element[elementField.key] as Object,
            );
          }
        }
        return;
    }
  }

  void _validateKind(String name, PayloadFieldKind kind, Object value) {
    final valid = switch (kind) {
      PayloadFieldKind.any => true,
      PayloadFieldKind.string => value is String,
      PayloadFieldKind.integer => value is int,
      PayloadFieldKind.number => value is num,
      PayloadFieldKind.boolean => value is bool,
      PayloadFieldKind.map => value is Map,
      PayloadFieldKind.list => value is List,
    };
    if (!valid) {
      throw _typeError(name, kind.name, value);
    }
  }

  FormatException _typeError(String name, String expected, Object value) {
    return FormatException(
      '${eventType.wireName} payload field "$name" must be $expected, '
      'got ${value.runtimeType}',
    );
  }
}

/// 第一版全部事件类型的 payload schema 注册表。
abstract final class EventSchemaRegistry {
  /// 按事件类型索引的 payload schema。
  static const Map<LedgerEventType, EventPayloadSchema>
  schemas = <LedgerEventType, EventPayloadSchema>{
    LedgerEventType.saleCommitted: EventPayloadSchema(
      eventType: LedgerEventType.saleCommitted,
      fields: <String, PayloadField>{
        'sale_id': PayloadField(PayloadFieldKind.string),
        'lines': PayloadField(
          PayloadFieldKind.list,
          listElementFields: <String, PayloadFieldKind>{
            'line_id': PayloadFieldKind.string,
            'product_id': PayloadFieldKind.string,
            'sku': PayloadFieldKind.string,
            'name': PayloadFieldKind.string,
            'qty': PayloadFieldKind.number,
            'unit_price': PayloadFieldKind.number,
            'unit_price_cents': PayloadFieldKind.integer,
            'discount': PayloadFieldKind.number,
            'discount_cents': PayloadFieldKind.integer,
            'form_id': PayloadFieldKind.string,
            'form_name_snapshot': PayloadFieldKind.string,
            'form_path_snapshot': PayloadFieldKind.list,
            'leaf_qty_snapshot': PayloadFieldKind.integer,
            'leaf_qty': PayloadFieldKind.number,
          },
          listElementOptionalFields: <String>{
            'line_id',
            'unit_price_cents',
            'discount_cents',
            'form_id',
            'form_name_snapshot',
            'form_path_snapshot',
            'leaf_qty_snapshot',
            'leaf_qty',
          },
        ),
        'payments': PayloadField(
          PayloadFieldKind.list,
          listElementFields: <String, PayloadFieldKind>{
            'method': PayloadFieldKind.string,
            'amount': PayloadFieldKind.number,
            'amount_cents': PayloadFieldKind.integer,
          },
          listElementOptionalFields: <String>{'amount_cents'},
        ),
        'total': PayloadField(PayloadFieldKind.number),
        'total_cents': PayloadField(PayloadFieldKind.integer, required: false),
        'operator_id': PayloadField(PayloadFieldKind.string),
        'shift_id': PayloadField(PayloadFieldKind.string),
      },
    ),
    LedgerEventType.saleVoided: EventPayloadSchema(
      eventType: LedgerEventType.saleVoided,
      fields: <String, PayloadField>{
        'sale_id': PayloadField(PayloadFieldKind.string),
        'reason': PayloadField(PayloadFieldKind.string),
        'operator_id': PayloadField(PayloadFieldKind.string),
      },
    ),
    LedgerEventType.returnCommitted: EventPayloadSchema(
      eventType: LedgerEventType.returnCommitted,
      fields: <String, PayloadField>{
        'return_id': PayloadField(PayloadFieldKind.string),
        'original_sale_id': PayloadField(PayloadFieldKind.string),
        'lines': PayloadField(
          PayloadFieldKind.list,
          listElementFields: <String, PayloadFieldKind>{
            'line_id': PayloadFieldKind.string,
            'product_id': PayloadFieldKind.string,
            'sku': PayloadFieldKind.string,
            'name': PayloadFieldKind.string,
            'qty': PayloadFieldKind.number,
            'unit_price': PayloadFieldKind.number,
            'unit_price_cents': PayloadFieldKind.integer,
            'discount': PayloadFieldKind.number,
            'discount_cents': PayloadFieldKind.integer,
            'form_id': PayloadFieldKind.string,
            'form_name_snapshot': PayloadFieldKind.string,
            'form_path_snapshot': PayloadFieldKind.list,
            'leaf_qty_snapshot': PayloadFieldKind.integer,
            'leaf_qty': PayloadFieldKind.number,
          },
          listElementOptionalFields: <String>{
            'line_id',
            'unit_price_cents',
            'discount_cents',
            'form_id',
            'form_name_snapshot',
            'form_path_snapshot',
            'leaf_qty_snapshot',
            'leaf_qty',
          },
        ),
        'refund_method': PayloadField(PayloadFieldKind.string),
        'operator_id': PayloadField(PayloadFieldKind.string),
      },
    ),
    LedgerEventType.stockMoved: EventPayloadSchema(
      eventType: LedgerEventType.stockMoved,
      fields: <String, PayloadField>{
        'movement_id': PayloadField(PayloadFieldKind.string),
        'product_id': PayloadField(PayloadFieldKind.string),
        'direction': PayloadField(
          PayloadFieldKind.string,
          allowedValues: <String>{'in', 'out', 'adjust'},
        ),
        'qty': PayloadField(PayloadFieldKind.number),
        'delta': PayloadField(PayloadFieldKind.number, required: false),
        'reason': PayloadField(PayloadFieldKind.string),
        'reference': PayloadField(PayloadFieldKind.string),
        'operator_id': PayloadField(PayloadFieldKind.string, required: false),
        'authorized_by': PayloadField(PayloadFieldKind.string, required: false),
        'form_id': PayloadField(PayloadFieldKind.string, required: false),
        'form_name_snapshot': PayloadField(
          PayloadFieldKind.string,
          required: false,
        ),
        'form_path_snapshot': PayloadField(
          PayloadFieldKind.list,
          required: false,
        ),
        'leaf_qty_snapshot': PayloadField(
          PayloadFieldKind.integer,
          required: false,
        ),
        'leaf_qty': PayloadField(PayloadFieldKind.number, required: false),
      },
    ),
    LedgerEventType.productCreated: EventPayloadSchema(
      eventType: LedgerEventType.productCreated,
      fields: <String, PayloadField>{
        'product_id': PayloadField(PayloadFieldKind.string),
        'sku': PayloadField(PayloadFieldKind.string),
        'name': PayloadField(PayloadFieldKind.string),
        'category': PayloadField(PayloadFieldKind.string),
        'unit': PayloadField(PayloadFieldKind.string),
        'initial_price': PayloadField(PayloadFieldKind.number),
        'initial_price_cents': PayloadField(
          PayloadFieldKind.integer,
          required: false,
        ),
      },
    ),
    LedgerEventType.productUpdated: EventPayloadSchema(
      eventType: LedgerEventType.productUpdated,
      fields: <String, PayloadField>{
        'product_id': PayloadField(PayloadFieldKind.string),
        'changed_fields': PayloadField(PayloadFieldKind.list),
        'old_values': PayloadField(PayloadFieldKind.map),
      },
    ),
    LedgerEventType.priceChanged: EventPayloadSchema(
      eventType: LedgerEventType.priceChanged,
      fields: <String, PayloadField>{
        'product_id': PayloadField(PayloadFieldKind.string),
        'old_price': PayloadField(PayloadFieldKind.number),
        'old_price_cents': PayloadField(
          PayloadFieldKind.integer,
          required: false,
        ),
        'new_price': PayloadField(PayloadFieldKind.number),
        'new_price_cents': PayloadField(
          PayloadFieldKind.integer,
          required: false,
        ),
        'effective_at': PayloadField(PayloadFieldKind.string),
        'operator_id': PayloadField(PayloadFieldKind.string),
        'form_id': PayloadField(PayloadFieldKind.string, required: false),
      },
    ),
    LedgerEventType.shiftOpened: EventPayloadSchema(
      eventType: LedgerEventType.shiftOpened,
      fields: <String, PayloadField>{
        'shift_id': PayloadField(PayloadFieldKind.string),
        'operator_id': PayloadField(PayloadFieldKind.string),
        'opening_cash': PayloadField(PayloadFieldKind.number),
        'opening_cash_cents': PayloadField(
          PayloadFieldKind.integer,
          required: false,
        ),
      },
    ),
    LedgerEventType.shiftClosed: EventPayloadSchema(
      eventType: LedgerEventType.shiftClosed,
      fields: <String, PayloadField>{
        'shift_id': PayloadField(PayloadFieldKind.string),
        'closing_cash': PayloadField(PayloadFieldKind.number),
        'closing_cash_cents': PayloadField(
          PayloadFieldKind.integer,
          required: false,
        ),
        'expected_cash': PayloadField(PayloadFieldKind.number),
        'expected_cash_cents': PayloadField(
          PayloadFieldKind.integer,
          required: false,
        ),
        'variance': PayloadField(PayloadFieldKind.number),
        'variance_cents': PayloadField(
          PayloadFieldKind.integer,
          required: false,
        ),
        'variance_reason': PayloadField(
          PayloadFieldKind.string,
          required: false,
        ),
      },
    ),
    LedgerEventType.storeSettingsUpdated: EventPayloadSchema(
      eventType: LedgerEventType.storeSettingsUpdated,
      fields: <String, PayloadField>{
        'key': PayloadField(PayloadFieldKind.string),
        'value': PayloadField(PayloadFieldKind.any),
        'operator_id': PayloadField(PayloadFieldKind.string),
      },
    ),
    LedgerEventType.packagingFormCreated: EventPayloadSchema(
      eventType: LedgerEventType.packagingFormCreated,
      fields: <String, PayloadField>{
        'form_id': PayloadField(PayloadFieldKind.string),
        'product_id': PayloadField(PayloadFieldKind.string),
        'name': PayloadField(PayloadFieldKind.string),
        'initial_price': PayloadField(PayloadFieldKind.number),
        'initial_price_cents': PayloadField(
          PayloadFieldKind.integer,
          required: false,
        ),
        'active': PayloadField(PayloadFieldKind.boolean, required: false),
        'operator_id': PayloadField(PayloadFieldKind.string, required: false),
      },
    ),
    LedgerEventType.packagingFormUpdated: EventPayloadSchema(
      eventType: LedgerEventType.packagingFormUpdated,
      fields: <String, PayloadField>{
        'form_id': PayloadField(PayloadFieldKind.string),
        'changed_fields': PayloadField(PayloadFieldKind.list),
        'old_values': PayloadField(PayloadFieldKind.map),
        'operator_id': PayloadField(PayloadFieldKind.string, required: false),
      },
    ),
    LedgerEventType.packagingFormDeactivated: EventPayloadSchema(
      eventType: LedgerEventType.packagingFormDeactivated,
      fields: <String, PayloadField>{
        'form_id': PayloadField(PayloadFieldKind.string),
        'reason': PayloadField(PayloadFieldKind.string, required: false),
        'operator_id': PayloadField(PayloadFieldKind.string, required: false),
      },
    ),
    LedgerEventType.packagingEdgeCreated: EventPayloadSchema(
      eventType: LedgerEventType.packagingEdgeCreated,
      fields: <String, PayloadField>{
        'edge_id': PayloadField(PayloadFieldKind.string),
        'parent_form_id': PayloadField(PayloadFieldKind.string),
        'child_form_id': PayloadField(PayloadFieldKind.string),
        'qty': PayloadField(PayloadFieldKind.integer),
        'operator_id': PayloadField(PayloadFieldKind.string, required: false),
      },
    ),
    LedgerEventType.packagingEdgeUpdated: EventPayloadSchema(
      eventType: LedgerEventType.packagingEdgeUpdated,
      fields: <String, PayloadField>{
        'edge_id': PayloadField(PayloadFieldKind.string),
        'changed_fields': PayloadField(PayloadFieldKind.list),
        'old_values': PayloadField(PayloadFieldKind.map),
        'operator_id': PayloadField(PayloadFieldKind.string, required: false),
      },
    ),
    LedgerEventType.packagingEdgeRemoved: EventPayloadSchema(
      eventType: LedgerEventType.packagingEdgeRemoved,
      fields: <String, PayloadField>{
        'edge_id': PayloadField(PayloadFieldKind.string),
        'reason': PayloadField(PayloadFieldKind.string, required: false),
        'operator_id': PayloadField(PayloadFieldKind.string, required: false),
      },
    ),
    LedgerEventType.barcodeBindingCreated: EventPayloadSchema(
      eventType: LedgerEventType.barcodeBindingCreated,
      fields: <String, PayloadField>{
        'binding_id': PayloadField(PayloadFieldKind.string),
        'barcode': PayloadField(PayloadFieldKind.string),
        'form_id': PayloadField(PayloadFieldKind.string),
        'operator_id': PayloadField(PayloadFieldKind.string, required: false),
      },
    ),
    LedgerEventType.barcodeBindingRemoved: EventPayloadSchema(
      eventType: LedgerEventType.barcodeBindingRemoved,
      fields: <String, PayloadField>{
        'binding_id': PayloadField(PayloadFieldKind.string),
        'reason': PayloadField(PayloadFieldKind.string, required: false),
        'operator_id': PayloadField(PayloadFieldKind.string, required: false),
      },
    ),
  };

  /// 返回指定事件类型的 payload schema。
  static EventPayloadSchema schemaFor(LedgerEventType type) => schemas[type]!;

  /// 判断 schema 版本是否可被本构建解码。
  static bool isSupportedSchemaVersion(int version) =>
      version >= 1 && version <= supportedEventSchemaVersion;

  /// 校验 payload 是否满足指定事件类型的 schema。
  static void validatePayload(
    LedgerEventType type,
    Map<String, Object?> payload,
  ) {
    schemaFor(type).validate(payload);
  }
}

/// 领域事件通用接口。
abstract class DomainEvent {
  const DomainEvent();

  String get eventId;
  String get storeId;
  String get deviceId;
  int get seq;
  String get type;
  int get schemaVersion;
  Hlc get hlc;
  DateTime get occurredAt;
  DateTime get receivedAt;
  Map<String, Object?> get payload;
}

/// 不可变、只增不删的事件账本记录。
final class LedgerEvent extends DomainEvent {
  LedgerEvent._({
    required this.eventId,
    required this.storeId,
    required this.deviceId,
    required this.seq,
    required this.type,
    required this.schemaVersion,
    required this.hlc,
    required this.occurredAt,
    required this.receivedAt,
    required this.payload,
  });

  /// 创建新事件。
  ///
  /// [now] 仅用于确定性测试；生产调用应省略。传入 [eventId] 或 [hlc] 时
  /// 会按相同规则校验，便于导入/测试构造固定值。
  factory LedgerEvent.create({
    required String storeId,
    required String deviceId,
    required int seq,
    required String type,
    required Map<String, Object?> payload,
    int? schemaVersion,
    String? eventId,
    Hlc? hlc,
    DateTime? occurredAt,
    DateTime? receivedAt,
    DateTime? now,
  }) {
    _validateIdentity(storeId, deviceId, seq);
    final eventType = LedgerEventType.parse(type);
    final resolvedSchemaVersion = schemaVersion ?? eventType.schemaVersion;
    if (!EventSchemaRegistry.isSupportedSchemaVersion(resolvedSchemaVersion)) {
      throw UnsupportedEventSchemaVersionException(
        resolvedSchemaVersion,
        supportedEventSchemaVersion,
      );
    }
    EventSchemaRegistry.validatePayload(eventType, payload);

    final timestamp = (now ?? DateTime.now()).toUtc();
    final resolvedEventId = eventId ?? newEventId();
    validateEventId(resolvedEventId);
    final resolvedHlc = hlc ?? Hlc.now(deviceId: deviceId, now: timestamp);

    return LedgerEvent._(
      eventId: resolvedEventId,
      storeId: storeId,
      deviceId: deviceId,
      seq: seq,
      type: eventType.wireName,
      schemaVersion: resolvedSchemaVersion,
      hlc: resolvedHlc,
      occurredAt: (occurredAt ?? timestamp).toUtc(),
      receivedAt: (receivedAt ?? timestamp).toUtc(),
      payload: Map<String, Object?>.unmodifiable(payload),
    );
  }

  /// 从 JSON 映射反序列化事件。
  factory LedgerEvent.fromJson(Map<String, Object?> json) {
    final eventId = _requireString(json, 'event_id');
    validateEventId(eventId);
    final storeId = _requireString(json, 'store_id');
    final deviceId = _requireString(json, 'device_id');
    final seq = _requireInt(json, 'seq');
    _validateIdentity(storeId, deviceId, seq);

    final type = LedgerEventType.parse(_requireString(json, 'type'));
    final schemaVersion = _requireInt(json, 'schema_version');
    if (!EventSchemaRegistry.isSupportedSchemaVersion(schemaVersion)) {
      throw UnsupportedEventSchemaVersionException(
        schemaVersion,
        supportedEventSchemaVersion,
      );
    }

    final hlcJson = json['hlc'];
    if (hlcJson is! Map) {
      throw const FormatException('hlc must be a map');
    }
    final hlc = Hlc.fromJson(Map<String, Object?>.from(hlcJson));

    final payloadJson = json['payload'];
    if (payloadJson is! Map) {
      throw const FormatException('payload must be a map');
    }
    final payload = Map<String, Object?>.from(payloadJson);
    EventSchemaRegistry.validatePayload(type, payload);

    return LedgerEvent._(
      eventId: eventId,
      storeId: storeId,
      deviceId: deviceId,
      seq: seq,
      type: type.wireName,
      schemaVersion: schemaVersion,
      hlc: hlc,
      occurredAt: _requireDateTime(json, 'occurred_at'),
      receivedAt: _requireDateTime(json, 'received_at'),
      payload: Map<String, Object?>.unmodifiable(payload),
    );
  }

  @override
  final String eventId;

  @override
  final String storeId;

  @override
  final String deviceId;

  @override
  final int seq;

  @override
  final String type;

  @override
  final int schemaVersion;

  @override
  final Hlc hlc;

  @override
  final DateTime occurredAt;

  @override
  final DateTime receivedAt;

  @override
  final Map<String, Object?> payload;

  /// 只替换本地入库时间，用于同步/导入接收方标记 received_at。
  LedgerEvent copyWithReceivedAt(DateTime receivedAt) {
    return LedgerEvent._(
      eventId: eventId,
      storeId: storeId,
      deviceId: deviceId,
      seq: seq,
      type: type,
      schemaVersion: schemaVersion,
      hlc: hlc,
      occurredAt: occurredAt,
      receivedAt: receivedAt.toUtc(),
      payload: payload,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'event_id': eventId,
    'store_id': storeId,
    'device_id': deviceId,
    'seq': seq,
    'type': type,
    'schema_version': schemaVersion,
    'hlc': hlc.toJson(),
    'occurred_at': occurredAt.toUtc().toIso8601String(),
    'received_at': receivedAt.toUtc().toIso8601String(),
    'payload': payload,
  };

  @override
  String toString() => 'LedgerEvent($type, $deviceId:$seq, $eventId)';
}

/// 为单台设备分配单调递增的 seq。
///
/// 事件存储可用它维护本地序列；[observe] 用于导入/同步时把水位推进到
/// 已见的最大 seq，避免本地新事件与远端序列冲突。
final class DeviceSeqAllocator {
  DeviceSeqAllocator({int lastSeq = 0}) : _lastSeq = _validateLastSeq(lastSeq);

  int _lastSeq;

  /// 已分配/已观察到的最大 seq。
  int get lastSeq => _lastSeq;

  /// 分配下一个 seq，保证严格递增。
  int next() => ++_lastSeq;

  /// 观察到一个外部 seq，将水位推进到不小于该值。
  void observe(int seq) {
    if (seq < 1) {
      throw ArgumentError.value(seq, 'seq', 'must be positive');
    }
    if (seq > _lastSeq) {
      _lastSeq = seq;
    }
  }
}

final RegExp _uuidV7Pattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-7[0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
);

/// 判断字符串是否为合法的 UUIDv7。
bool isValidEventId(String value) => _uuidV7Pattern.hasMatch(value);

/// 校验事件 ID 必须是 UUIDv7，否则抛出 [FormatException]。
void validateEventId(String value) {
  if (!isValidEventId(value)) {
    throw FormatException('event_id must be a UUIDv7 string, got "$value"');
  }
}

void _validateIdentity(String storeId, String deviceId, int seq) {
  if (storeId.trim().isEmpty) {
    throw const FormatException('store_id must not be empty');
  }
  if (deviceId.trim().isEmpty) {
    throw const FormatException('device_id must not be empty');
  }
  if (seq < 1) {
    throw FormatException('seq must be positive, got $seq');
  }
}

int _validateLastSeq(int value) {
  if (value < 0) {
    throw ArgumentError.value(value, 'lastSeq', 'must be non-negative');
  }
  return value;
}

String _requireString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$key must be a non-empty string');
  }
  return value;
}

int _requireInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int) {
    throw FormatException('$key must be an integer');
  }
  return value;
}

DateTime _requireDateTime(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$key must be an ISO-8601 string');
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    throw FormatException('$key must be an ISO-8601 string, got "$value"');
  }
  return parsed.toUtc();
}

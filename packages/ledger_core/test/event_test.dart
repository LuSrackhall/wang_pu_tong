import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('事件 ID', () {
    test('newEventId 生成 UUIDv7 且大量生成不重复', () {
      final ids = <String>{
        for (var index = 0; index < 2000; index++) newEventId(),
      };

      expect(ids, hasLength(2000));
      for (final id in ids) {
        expect(isValidEventId(id), isTrue, reason: id);
        expect(id[14], '7');
      }
    });

    test('validateEventId 拒绝非 UUIDv7 与非法字符串', () {
      expect(
        () => validateEventId('123e4567-e89b-42d3-a456-426614174000'),
        throwsFormatException,
      );
      expect(() => validateEventId('not-a-uuid'), throwsFormatException);
      expect(() => validateEventId(''), throwsFormatException);
    });
  });

  group('LedgerEvent 创建', () {
    final now = DateTime.utc(2026, 1, 2, 3, 4, 5, 600);

    test('自动填充 event_id、HLC 与时间戳', () {
      final event = LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-a',
        seq: 1,
        type: 'shift.opened',
        payload: _validPayloads['shift.opened']!,
        now: now,
      );

      expect(isValidEventId(event.eventId), isTrue);
      expect(event.hlc.physical, now.millisecondsSinceEpoch);
      expect(event.hlc.logical, 0);
      expect(event.hlc.deviceId, 'device-a');
      expect(event.occurredAt, now);
      expect(event.receivedAt, now);
      expect(event.schemaVersion, 1);
    });

    test('拒绝空 store_id、空 device_id 与非正 seq', () {
      Map<String, Object?> payload() => _validPayloads['shift.opened']!;
      expect(
        () => LedgerEvent.create(
          storeId: ' ',
          deviceId: 'device-a',
          seq: 1,
          type: 'shift.opened',
          payload: payload(),
        ),
        throwsFormatException,
      );
      expect(
        () => LedgerEvent.create(
          storeId: 'store-1',
          deviceId: '',
          seq: 1,
          type: 'shift.opened',
          payload: payload(),
        ),
        throwsFormatException,
      );
      expect(
        () => LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 0,
          type: 'shift.opened',
          payload: payload(),
        ),
        throwsFormatException,
      );
    });

    test('拒绝非法事件 ID', () {
      expect(
        () => LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 1,
          type: 'shift.opened',
          payload: _validPayloads['shift.opened']!,
          eventId: 'not-a-uuid',
        ),
        throwsFormatException,
      );
    });
  });

  group('payload schema', () {
    test('第一版全部事件类型均有 schema 与版本', () {
      expect(
        EventSchemaRegistry.schemas.keys.toSet(),
        LedgerEventType.values.toSet(),
      );
      for (final type in LedgerEventType.values) {
        expect(type.schemaVersion, greaterThanOrEqualTo(1));
        expect(type.category, isNotEmpty);
        expect(EventSchemaRegistry.schemaFor(type).fields, isNotEmpty);
      }
    });

    test('每种事件的合法 payload 都能通过校验', () {
      for (final type in LedgerEventType.values) {
        final payload = _validPayloads[type.wireName];
        expect(payload, isNotNull, reason: type.wireName);
        expect(
          () => EventSchemaRegistry.validatePayload(type, payload!),
          returnsNormally,
          reason: type.wireName,
        );
      }
    });

    test('缺少任一必填字段时抛出 FormatException', () {
      for (final type in LedgerEventType.values) {
        final schema = EventSchemaRegistry.schemaFor(type);
        final requiredField = schema.fields.entries
            .firstWhere((entry) => entry.value.required)
            .key;
        final payload = Map<String, Object?>.from(
          _validPayloads[type.wireName]!,
        )..remove(requiredField);

        expect(
          () => EventSchemaRegistry.validatePayload(type, payload),
          throwsFormatException,
          reason: '${type.wireName} 缺少 $requiredField',
        );
      }
    });

    test('字段类型不符时抛出 FormatException', () {
      expect(
        () => LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 1,
          type: 'sale.committed',
          payload: <String, Object?>{
            ..._validPayloads['sale.committed']!,
            'total': '11.0',
          },
        ),
        throwsFormatException,
      );
    });

    test('stock.moved 的 direction 只允许 in/out/adjust', () {
      expect(
        () => LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 1,
          type: 'stock.moved',
          payload: <String, Object?>{
            ..._validPayloads['stock.moved']!,
            'direction': 'sideways',
          },
        ),
        throwsFormatException,
      );
    });

    test('sale.committed 的 lines 元素缺少嵌套字段时抛出 FormatException', () {
      final payload = <String, Object?>{
        ..._validPayloads['sale.committed']!,
        'lines': <Object?>[
          <String, Object?>{
            'stock_unit_id': 'su-1',
            'sku': 'SKU-1',
            'name': '牛奶',
            'qty': 1,
            'unit_price': 5.0,
          },
        ],
      };

      expect(
        () => EventSchemaRegistry.validatePayload(
          LedgerEventType.saleCommitted,
          payload,
        ),
        throwsFormatException,
      );
    });

    test('stock.unit.deleted 的 wireName 与 schema v1 三必填字段校验', () {
      expect(LedgerEventType.stockUnitDeleted.wireName, 'stock.unit.deleted');
      expect(LedgerEventType.stockUnitDeleted.schemaVersion, 1);
      expect(
        EventSchemaRegistry.schemaFor(
          LedgerEventType.stockUnitDeleted,
        ).fields.keys,
        containsAll(<String>['stock_unit_id', 'reason', 'operator_id']),
      );

      final valid = <String, Object?>{
        'stock_unit_id': 'su-1',
        'reason': '误建/录入错误',
        'operator_id': 'op-1',
      };
      expect(
        () => EventSchemaRegistry.validatePayload(
          LedgerEventType.stockUnitDeleted,
          valid,
        ),
        returnsNormally,
      );
      for (final field in <String>['stock_unit_id', 'reason', 'operator_id']) {
        final missing = Map<String, Object?>.from(valid)..remove(field);
        expect(
          () => EventSchemaRegistry.validatePayload(
            LedgerEventType.stockUnitDeleted,
            missing,
          ),
          throwsFormatException,
          reason: '缺少 $field',
        );
      }
    });

    test('product.deleted 不是已知事件类型', () {
      expect(LedgerEventType.tryParse('product.deleted'), isNull);
      expect(
        () => LedgerEventType.parse('product.deleted'),
        throwsA(isA<UnknownEventTypeException>()),
      );
    });
  });

  group('LedgerEvent 序列化', () {
    final now = DateTime.utc(2026, 1, 2, 3, 4, 5, 600);

    test('全部事件类型 JSON 往返一致', () {
      for (final type in LedgerEventType.values) {
        final event = LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 7,
          type: type.wireName,
          payload: _validPayloads[type.wireName]!,
          now: now,
        );

        final decoded = LedgerEvent.fromJson(event.toJson());

        expect(decoded.eventId, event.eventId, reason: type.wireName);
        expect(decoded.storeId, event.storeId);
        expect(decoded.deviceId, event.deviceId);
        expect(decoded.seq, event.seq);
        expect(decoded.type, event.type);
        expect(decoded.schemaVersion, event.schemaVersion);
        expect(decoded.hlc, event.hlc);
        expect(decoded.occurredAt, event.occurredAt);
        expect(decoded.receivedAt, event.receivedAt);
        expect(decoded.payload, equals(event.payload), reason: type.wireName);
        expect(decoded.toJson(), equals(event.toJson()));
      }
    });

    test('未知 payload 字段保留以支持向后兼容演进', () {
      final payload = <String, Object?>{
        ..._validPayloads['shift.opened']!,
        'future_field': <String, Object?>{'nested': true},
      };
      final event = LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-a',
        seq: 1,
        type: 'shift.opened',
        payload: payload,
        now: now,
      );

      final decoded = LedgerEvent.fromJson(event.toJson());

      expect(
        decoded.payload['future_field'],
        equals(<String, Object?>{'nested': true}),
      );
    });

    test('未来 schema_version 被拒绝', () {
      final event = LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-a',
        seq: 1,
        type: 'shift.opened',
        payload: _validPayloads['shift.opened']!,
        now: now,
      );
      final json = event.toJson()
        ..['schema_version'] = supportedEventSchemaVersion + 1;

      expect(
        () => LedgerEvent.fromJson(json),
        throwsA(isA<UnsupportedEventSchemaVersionException>()),
      );
      expect(
        () => LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 1,
          type: 'shift.opened',
          payload: _validPayloads['shift.opened']!,
          schemaVersion: supportedEventSchemaVersion + 1,
        ),
        throwsA(isA<UnsupportedEventSchemaVersionException>()),
      );
    });

    test('事件 schema 版本策略：三类变更事件升 2、其余保持 1', () {
      expect(supportedEventSchemaVersion, 2);
      const changedTypes = <LedgerEventType>{
        LedgerEventType.saleCommitted,
        LedgerEventType.returnCommitted,
        LedgerEventType.stockUnitCreated,
      };
      for (final type in LedgerEventType.values) {
        expect(
          type.schemaVersion,
          changedTypes.contains(type) ? 2 : 1,
          reason: type.wireName,
        );
      }
      expect(LedgerEventType.saleCommitted.schemaVersion, 2);
      expect(LedgerEventType.returnCommitted.schemaVersion, 2);
      expect(LedgerEventType.stockUnitCreated.schemaVersion, 2);
    });

    test('schemaVersion=1 的变更事件被拒绝解码且不兼容读取', () {
      for (final type in <String>[
        'sale.committed',
        'return.committed',
        'stock.unit.created',
      ]) {
        final event = LedgerEvent.create(
          storeId: 'store-1',
          deviceId: 'device-a',
          seq: 1,
          type: type,
          payload: _validPayloads[type]!,
          now: now,
        );
        expect(event.schemaVersion, 2, reason: type);
        final legacyJson = event.toJson()..['schema_version'] = 1;

        expect(
          () => LedgerEvent.fromJson(legacyJson),
          throwsA(isA<UnsupportedEventSchemaVersionException>()),
          reason: '$type v1',
        );
        expect(
          () => LedgerEvent.create(
            storeId: 'store-1',
            deviceId: 'device-a',
            seq: 1,
            type: type,
            payload: _validPayloads[type]!,
            schemaVersion: 1,
            now: now,
          ),
          throwsA(isA<UnsupportedEventSchemaVersionException>()),
          reason: '$type create v1',
        );
      }
    });

    test('未变更事件类型不接受 schemaVersion=2', () {
      final event = LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-a',
        seq: 1,
        type: 'stock.unpacked',
        payload: _validPayloads['stock.unpacked']!,
        now: now,
      );
      final json = event.toJson()..['schema_version'] = 2;

      expect(
        () => LedgerEvent.fromJson(json),
        throwsA(isA<UnsupportedEventSchemaVersionException>()),
      );
    });

    test('未知事件类型被拒绝', () {
      final event = LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-a',
        seq: 1,
        type: 'shift.opened',
        payload: _validPayloads['shift.opened']!,
        now: now,
      );
      final json = event.toJson()..['type'] = 'unknown.event';

      expect(
        () => LedgerEvent.fromJson(json),
        throwsA(isA<UnknownEventTypeException>()),
      );
    });

    test('缺少信封字段或字段类型错误时抛出 FormatException', () {
      final event = LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-a',
        seq: 1,
        type: 'shift.opened',
        payload: _validPayloads['shift.opened']!,
        now: now,
      );

      for (final key in <String>[
        'event_id',
        'store_id',
        'device_id',
        'seq',
        'type',
        'schema_version',
        'hlc',
        'occurred_at',
        'received_at',
        'payload',
      ]) {
        final json = Map<String, Object?>.from(event.toJson())..remove(key);
        expect(
          () => LedgerEvent.fromJson(json),
          throwsFormatException,
          reason: '缺少 $key',
        );
      }

      final badSeq = event.toJson()..['seq'] = '1';
      expect(() => LedgerEvent.fromJson(badSeq), throwsFormatException);

      final badPayload = event.toJson()..['payload'] = <Object?>[];
      expect(() => LedgerEvent.fromJson(badPayload), throwsFormatException);
    });

    test('copyWithReceivedAt 只替换入库时间', () {
      final event = LedgerEvent.create(
        storeId: 'store-1',
        deviceId: 'device-a',
        seq: 1,
        type: 'shift.opened',
        payload: _validPayloads['shift.opened']!,
        now: now,
      );
      final receivedAt = now.add(const Duration(minutes: 5));
      final copy = event.copyWithReceivedAt(receivedAt);

      expect(copy.receivedAt, receivedAt);
      expect(copy.occurredAt, event.occurredAt);
      expect(copy.eventId, event.eventId);
      expect(copy.payload, equals(event.payload));
    });
  });

  group('DeviceSeqAllocator', () {
    test('next 严格单调递增', () {
      final allocator = DeviceSeqAllocator();

      expect(allocator.next(), 1);
      expect(allocator.next(), 2);
      expect(allocator.next(), 3);
      expect(allocator.lastSeq, 3);
    });

    test('observe 只会推进水位', () {
      final allocator = DeviceSeqAllocator(lastSeq: 2);

      allocator.observe(10);
      expect(allocator.lastSeq, 10);
      allocator.observe(4);
      expect(allocator.lastSeq, 10);
      expect(allocator.next(), 11);
    });

    test('初始值与 observe 参数必须非负/正数', () {
      expect(() => DeviceSeqAllocator(lastSeq: -1), throwsArgumentError);
      expect(() => DeviceSeqAllocator().observe(0), throwsArgumentError);
    });
  });
}

const Map<String, Map<String, Object?>> _validPayloads =
    <String, Map<String, Object?>>{
      'sale.committed': <String, Object?>{
        'sale_id': 'sale-1',
        'lines': <Object?>[
          <String, Object?>{
            'stock_unit_id': 'stock-unit-1',
            'sku': 'SKU-1',
            'name': '牛奶',
            'qty': 2,
            'unit_price': 5.5,
            'discount': 0,
          },
        ],
        'payments': <Object?>[
          <String, Object?>{'method': 'cash', 'amount': 11.0},
        ],
        'total': 11.0,
        'operator_id': 'operator-1',
        'shift_id': 'shift-1',
      },
      'sale.voided': <String, Object?>{
        'sale_id': 'sale-1',
        'reason': 'customer-request',
        'operator_id': 'operator-1',
      },
      'return.committed': <String, Object?>{
        'return_id': 'return-1',
        'original_sale_id': 'sale-1',
        'lines': <Object?>[
          <String, Object?>{
            'stock_unit_id': 'stock-unit-1',
            'sku': 'SKU-1',
            'name': '牛奶',
            'qty': 1,
            'unit_price': 5.5,
            'discount': 0,
          },
        ],
        'refund_method': 'cash',
        'operator_id': 'operator-1',
      },
      'stock.moved': <String, Object?>{
        'movement_id': 'movement-1',
        'stock_unit_id': 'product-1',
        'direction': 'in',
        'qty': 24,
        'reason': 'restock',
        'reference': 'po-1',
      },
      'stock.unpacked': <String, Object?>{
        'unpack_id': 'unpack-1',
        'source_stock_unit_id': 'stock-unit-1',
        'target_stock_unit_id': 'stock-unit-2',
        'actual_qty': 12,
        'operator_id': 'operator-1',
        'authorized_by': 'manager-1',
        'note': '',
      },
      'purchase.received': <String, Object?>{
        'purchase_id': 'purchase-1',
        'lines': <Object?>[
          <String, Object?>{'stock_unit_id': 'stock-unit-1', 'qty': 12},
        ],
        'total_paid_cents': 12345,
        'note': '进货单',
        'operator_id': 'operator-1',
        'authorized_by': 'manager-1',
      },
      'stock.unit.created': <String, Object?>{
        'stock_unit_id': 'stock-unit-1',
        'name': '牛奶',
        'category': '乳制品',
        'barcode': '6901234567890',
        'unit': '瓶',
        'price_cents': 550,
        'operator_id': 'operator-1',
      },
      'stock.unit.updated': <String, Object?>{
        'stock_unit_id': 'stock-unit-1',
        'changed_fields': <Object?>[
          <String, Object?>{'price_cents': 600},
        ],
        'old_values': <String, Object?>{'price_cents': 550},
      },
      'stock.unit.deactivated': <String, Object?>{
        'stock_unit_id': 'stock-unit-1',
        'reason': '不再销售',
      },
      'stock.unit.deleted': <String, Object?>{
        'stock_unit_id': 'stock-unit-1',
        'reason': '误建/录入错误',
        'operator_id': 'operator-1',
      },
      'stock.unit.pair.created': <String, Object?>{
        'pair_id': 'pair-1',
        'source_stock_unit_id': 'stock-unit-1',
        'target_stock_unit_id': 'stock-unit-2',
        'operator_id': 'operator-1',
      },
      'stock.unit.pair.removed': <String, Object?>{
        'pair_id': 'pair-1',
        'reason': '取消配对',
      },
      'stock.unit.group.joined': <String, Object?>{
        'stock_unit_id': 'stock-unit-1',
        'group_id': 'group-1',
        'operator_id': 'operator-1',
      },
      'stock.unit.group.left': <String, Object?>{
        'stock_unit_id': 'stock-unit-1',
        'group_id': 'group-1',
        'operator_id': 'operator-1',
      },
      'stock.unit.reactivated': <String, Object?>{
        'stock_unit_id': 'stock-unit-1',
      },
      'shift.opened': <String, Object?>{
        'shift_id': 'shift-1',
        'operator_id': 'operator-1',
        'opening_cash': 200.0,
      },
      'shift.closed': <String, Object?>{
        'shift_id': 'shift-1',
        'closing_cash': 880.0,
        'expected_cash': 890.0,
        'variance': -10.0,
      },
      'store.settings_updated': <String, Object?>{
        'key': 'store.name',
        'value': '旺铺通测试店',
        'operator_id': 'operator-1',
      },
    };

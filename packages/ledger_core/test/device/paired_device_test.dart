import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  PairedDevice buildDevice(String id, {DateTime? pairedAt}) {
    return PairedDevice(
      deviceId: id,
      displayName: '设备 $id',
      publicKey: 'public-key-$id',
      storeId: 'store-1',
      addresses: const <String>['192.168.1.10:8765'],
      pairedAt: pairedAt ?? DateTime.utc(2026, 12, 13, 1, 0, 0),
    );
  }

  group('PairedDevice', () {
    test('JSON 往返保持字段不变', () {
      final PairedDevice device = buildDevice('device-a');
      final PairedDevice restored = PairedDevice.fromJson(device.toJson());

      expect(restored.deviceId, device.deviceId);
      expect(restored.displayName, device.displayName);
      expect(restored.publicKey, device.publicKey);
      expect(restored.storeId, device.storeId);
      expect(restored.addresses, device.addresses);
      expect(restored.pairedAt, device.pairedAt);
      expect(restored.lastSeenAt, isNull);
    });

    test('copyWith 更新地址与最近发现时间', () {
      final PairedDevice device = buildDevice('device-a');
      final PairedDevice updated = device.copyWith(
        addresses: const <String>['10.0.0.5:8765'],
        lastSeenAt: DateTime.utc(2026, 12, 13, 2, 0, 0),
      );

      expect(updated.addresses, <String>['10.0.0.5:8765']);
      expect(updated.lastSeenAt, DateTime.utc(2026, 12, 13, 2, 0, 0));
      expect(updated.deviceId, device.deviceId);
    });
  });

  group('PairingRegistry', () {
    test('新增、更新与解除配对', () {
      final PairingRegistry registry = PairingRegistry();
      final PairedDevice device = buildDevice('device-a');

      expect(registry.pair(device), isTrue);
      expect(registry.pair(device), isFalse);
      expect(registry.devices, hasLength(1));
      expect(registry.find('device-a')?.displayName, '设备 device-a');

      final PairedDevice? updated = registry.update(
        'device-a',
        displayName: '新名称',
        addresses: const <String>['10.0.0.9:8765'],
      );
      expect(updated?.displayName, '新名称');
      expect(updated?.addresses, <String>['10.0.0.9:8765']);

      expect(registry.unpair('device-a'), isTrue);
      expect(registry.unpair('device-a'), isFalse);
      expect(registry.devices, isEmpty);
    });

    test('设备按配对时间倒序排列', () {
      final PairingRegistry registry = PairingRegistry(<PairedDevice>[
        buildDevice('older', pairedAt: DateTime.utc(2026, 12, 13, 1)),
        buildDevice('newer', pairedAt: DateTime.utc(2026, 12, 13, 2)),
      ]);

      expect(
        registry.devices.map((PairedDevice device) => device.deviceId).toList(),
        <String>['newer', 'older'],
      );
    });

    test('JSON 往返保持注册表不变', () {
      final PairingRegistry registry = PairingRegistry(<PairedDevice>[
        buildDevice('device-a'),
        buildDevice('device-b'),
      ]);
      final PairingRegistry restored = PairingRegistry.fromJson(
        registry.toJson(),
      );

      expect(
        restored.devices.map((PairedDevice device) => device.deviceId).toSet(),
        <String>{'device-a', 'device-b'},
      );
      expect(restored.find('device-a')?.publicKey, 'public-key-device-a');
    });

    test('缺少 devices 字段视为空注册表', () {
      expect(PairingRegistry.fromJson(null).devices, isEmpty);
      expect(PairingRegistry.fromJson(<String, Object?>{}).devices, isEmpty);
    });
  });
}

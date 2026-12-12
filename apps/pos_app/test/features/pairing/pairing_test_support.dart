import 'dart:async';

import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/pairing/data/pairing_local_store.dart';
import 'package:pos_app/features/pairing/data/peer_discovery_service.dart';

/// 内存版配对存储，便于测试身份生成与持久化行为。
class InMemoryPairingLocalStore implements PairingLocalStore {
  String? content;
  int writeCount = 0;

  @override
  Future<String?> read() async => content;

  @override
  Future<void> write(String value) async {
    content = value;
    writeCount++;
  }
}

/// 可控的发现服务替身。
class FakePeerDiscoveryService implements PeerDiscoveryService {
  final StreamController<DiscoveredPeer> _controller =
      StreamController<DiscoveredPeer>.broadcast();
  bool started = false;

  /// 最近一次启动时本机广播的角色。
  StoreRole lastRole = StoreRole.terminal;

  @override
  Stream<DiscoveredPeer> get peers => _controller.stream;

  @override
  Future<void> start({
    required DeviceIdentity identity,
    required String storeId,
    required List<String> addresses,
    StoreRole role = StoreRole.terminal,
  }) async {
    started = true;
    lastRole = role;
  }

  @override
  Future<void> stop() async {
    started = false;
  }

  void emit(DiscoveredPeer peer) {
    _controller.add(peer);
  }

  Future<void> dispose() async {
    await _controller.close();
  }
}

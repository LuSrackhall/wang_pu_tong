import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/settings/data/store_config_local_store.dart';
import 'package:pos_app/features/settings/data/store_host_presence_server.dart';
import 'package:pos_app/features/settings/data/store_hub_reachability_probe.dart';

/// 内存版店铺配置存储。
class InMemoryStoreConfigLocalStore implements StoreConfigLocalStore {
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

/// 可控的店主机可达性探测。
class FakeStoreHubReachabilityProbe implements StoreHubReachabilityProbe {
  FakeStoreHubReachabilityProbe({this.reachable = true});

  bool reachable;
  final List<StoreHubEndpoint> probed = <StoreHubEndpoint>[];

  @override
  Future<bool> canConnect(
    StoreHubEndpoint endpoint, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    probed.add(endpoint);
    return reachable;
  }
}

/// 内存版店主机在线应答服务。
class FakeStoreHostPresenceServer implements StoreHostPresenceServer {
  bool running = false;
  StoreConfig? lastConfig;

  @override
  bool get isRunning => running;

  @override
  int get port => running ? ManualPeerAddress.defaultPort : 0;

  @override
  Future<void> start({
    required StoreConfig config,
    int port = ManualPeerAddress.defaultPort,
  }) async {
    running = true;
    lastConfig = config;
  }

  @override
  Future<void> stop() async {
    running = false;
  }
}

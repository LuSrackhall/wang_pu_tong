import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/src/framework.dart' show Override;
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/app/router.dart';
import 'package:pos_app/features/checkout/checkout_page.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/pairing/application/pairing_controller.dart';
import 'package:pos_app/features/pairing/data/pairing_repository.dart';
import 'package:pos_app/features/pairing/pairing_scan_page.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/products/product_editor_page.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/scanner/barcode_scan_dialog.dart';
import 'package:pos_app/features/scanner/barcode_scan_session.dart';
import 'package:pos_app/features/shifts/data/shift_repository.dart';
import 'package:pos_app/features/shifts/data/shift_repository_provider.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/platform/hardware_providers.dart';
import 'package:pos_app/platform/hardware_settings.dart';

import '../pairing/pairing_test_support.dart';

const String _alreadyRunningText =
    'The MobileScannerController is already running. '
    'Stop it before starting again.';

/// 镜像原生 MethodChannelMobileScanner 的单会话行为：平台只保留一个
/// texture/session，第二次 start 会抛 controllerAlreadyInitialized。
class SingleSessionMobileScannerPlatform extends MobileScannerPlatform {
  bool _hasSession = false;
  int startCalls = 0;
  int stopCalls = 0;
  final List<String> events = <String>[];
  Object? startError;
  Object? stopError;

  bool get hasSession => _hasSession;

  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();

  @override
  Stream<TorchState> get torchStateStream =>
      Stream.value(TorchState.unavailable);

  @override
  Stream<double> get zoomScaleStateStream => Stream.value(1);

  @override
  Widget buildCameraView() => const SizedBox.shrink();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    startCalls++;
    events.add('start:$startCalls');
    final Object? error = startError;
    if (error != null) {
      startError = null;
      throw error;
    }
    if (_hasSession) {
      throw const MobileScannerException(
        errorCode: MobileScannerErrorCode.controllerAlreadyInitialized,
        errorDetails: MobileScannerErrorDetails(message: _alreadyRunningText),
      );
    }
    _hasSession = true;
    events.add('started:$startCalls');
    return MobileScannerViewAttributes(
      cameraDirection: startOptions.cameraDirection,
      currentTorchMode: TorchState.unavailable,
      size: const Size(200, 200),
      numberOfCameras: 2,
      initialDeviceOrientation: DeviceOrientation.portraitUp,
    );
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    events.add('stop:$stopCalls');
    _hasSession = false;
    events.add('stopped:$stopCalls');
    final Object? error = stopError;
    if (error != null) {
      stopError = null;
      throw error;
    }
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> dispose() async {
    _hasSession = false;
  }
}

MobileScannerController _attachedController() {
  final MobileScannerController controller = MobileScannerController(
    autoStart: false,
  );
  // ignore: invalid_use_of_internal_member
  controller.attach();
  return controller;
}

void _useLargeSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SqliteEventStore store;
  late ProductRepository productRepository;
  late CheckoutRepository checkoutRepository;
  late ShiftRepository shiftRepository;
  late StockRepository stockRepository;
  late SingleSessionMobileScannerPlatform platform;
  late InMemoryPairingLocalStore pairingLocalStore;
  late FakePeerDiscoveryService discovery;
  late PairingRepository pairingRepository;

  setUp(() {
    platform = SingleSessionMobileScannerPlatform();
    MobileScannerPlatform.instance = platform;
    MobileScannerController.resetPlatformSessionOwner();

    store = SqliteEventStore(openInMemoryLedgerDatabase());
    productRepository = ProductRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    checkoutRepository = CheckoutRepository(
      eventStore: store,
      localStore: CheckoutLocalStore(store.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    shiftRepository = ShiftRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    stockRepository = StockRepository(
      eventStore: store,
      projectionStore: SqliteProjectionStore(store),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    pairingLocalStore = InMemoryPairingLocalStore();
    discovery = FakePeerDiscoveryService();
    pairingRepository = PairingRepository(
      localStore: pairingLocalStore,
      storeId: 'store-test',
      ledgerDeviceId: 'device-test',
      defaultDisplayName: '测试设备',
    );
  });

  tearDown(() async {
    await discovery.dispose();
    store.database.dispose();
  });

  List<Override> appOverrides({BarcodeScanPlatform? scanPlatform}) {
    return <Override>[
      eventStoreProvider.overrideWith((Ref ref) async => store),
      checkoutRepositoryProvider.overrideWith(
        (Ref ref) async => checkoutRepository,
      ),
      shiftRepositoryProvider.overrideWith((Ref ref) async => shiftRepository),
      productRepositoryProvider.overrideWith(
        (Ref ref) async => productRepository,
      ),
      stockRepositoryProvider.overrideWith((Ref ref) async => stockRepository),
      barcodeScanPlatformProvider.overrideWithValue(
        scanPlatform ?? const BarcodeScanPlatform(isAndroid: true),
      ),
      initialHardwareSettingsProvider.overrideWithValue(
        const HardwareSettings(),
      ),
      pairingRepositoryProvider.overrideWith(
        (Ref ref) async => pairingRepository,
      ),
      peerDiscoveryServiceProvider.overrideWithValue(discovery),
      localAddressesProvider.overrideWith(
        (Ref ref) async => <String>['192.168.1.10:8765'],
      ),
    ];
  }

  Future<void> pumpCheckout(
    WidgetTester tester, {
    BarcodeScanPlatform scanPlatform = const BarcodeScanPlatform(
      isAndroid: true,
    ),
  }) async {
    _useLargeSurface(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: appOverrides(scanPlatform: scanPlatform),
        child: const MaterialApp(home: CheckoutPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpProductEditor(WidgetTester tester) async {
    _useLargeSurface(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: appOverrides(),
        child: const MaterialApp(home: ProductEditorPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapCheckoutScanToggle(WidgetTester tester) async {
    await tester.tap(
      find.byKey(const ValueKey<String>('checkout-scan-toggle')),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pushProductEditor(WidgetTester tester) async {
    final NavigatorState navigator = tester.state<NavigatorState>(
      find.byType(Navigator),
    );
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(builder: (_) => const ProductEditorPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pushPairingScanPage(WidgetTester tester) async {
    final NavigatorState navigator = tester.state<NavigatorState>(
      find.byType(Navigator),
    );
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PairingScanPage(
            scannerBuilder:
                (BuildContext context, ValueChanged<String> onCode) => SizedBox(
                  height: 240,
                  child: BarcodeScanView(
                    onScan: (BarcodeScanResult result) =>
                        onCode(result.rawValue),
                  ),
                ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapProductSkuScanButton(WidgetTester tester) async {
    final Finder button = find
        .byKey(const ValueKey<String>('product-sku-scan-button'))
        .first;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('① 收银扫码区未关 → 商品编辑 SKU 扫码全流程不报 controller already running', (
    WidgetTester tester,
  ) async {
    await pumpCheckout(tester);
    await tapCheckoutScanToggle(tester);

    expect(platform.startCalls, 1);
    expect(platform.hasSession, isTrue);
    expect(find.byType(BarcodeScanView), findsOneWidget);

    await pushProductEditor(tester);
    expect(find.byType(ProductEditorPage), findsOneWidget);

    await tapProductSkuScanButton(tester);

    expect(find.text('扫描条码'), findsOneWidget);
    expect(
      find.textContaining('The MobileScannerController is already running'),
      findsNothing,
    );
    expect(find.textContaining('扫码失败'), findsNothing);
    expect(platform.startCalls, 2);
    expect(platform.hasSession, isTrue);
  });

  testWidgets('② 两个 BarcodeScanView 同屏不报错', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              SizedBox(
                height: 200,
                child: BarcodeScanView(onScan: (BarcodeScanResult result) {}),
              ),
              SizedBox(
                height: 200,
                child: BarcodeScanView(onScan: (BarcodeScanResult result) {}),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(BarcodeScanView), findsNWidgets(2));
    expect(
      find.textContaining('The MobileScannerController is already running'),
      findsNothing,
    );
    expect(find.textContaining('扫码失败'), findsNothing);
    expect(platform.startCalls, 2);
    expect(platform.hasSession, isTrue);
  });

  testWidgets(
    '③ createAppRouter 从 / 切 /products 后 _scannerOpen 已 false、旧 controller 已 stop',
    (WidgetTester tester) async {
      final GoRouter router = createAppRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: appOverrides(),
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tapCheckoutScanToggle(tester);
      expect(platform.startCalls, 1);
      expect(platform.hasSession, isTrue);
      expect(find.byType(BarcodeScanView, skipOffstage: false), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('nav-products')));
      await tester.pumpAndSettle();

      expect(router.routeInformationProvider.value.uri.path, '/products');
      expect(find.byType(BarcodeScanView, skipOffstage: false), findsNothing);
      expect(platform.hasSession, isFalse);
      expect(platform.stopCalls, 1);
    },
  );

  testWidgets('④ 入口组合：收银扫码 + 商品编辑扫码不冲突', (WidgetTester tester) async {
    await pumpCheckout(tester);
    await tapCheckoutScanToggle(tester);
    expect(platform.startCalls, 1);

    await pushProductEditor(tester);
    await tapProductSkuScanButton(tester);

    expect(
      find.textContaining('The MobileScannerController is already running'),
      findsNothing,
    );
    expect(find.textContaining('扫码失败'), findsNothing);
    expect(platform.startCalls, 2);
    expect(platform.hasSession, isTrue);
  });

  testWidgets('④ 入口组合：收银扫码 + 扫码配对不冲突', (WidgetTester tester) async {
    await pumpCheckout(tester);
    await tapCheckoutScanToggle(tester);
    expect(platform.startCalls, 1);

    await pushPairingScanPage(tester);

    expect(find.text('扫码配对'), findsOneWidget);
    expect(
      find.textContaining('The MobileScannerController is already running'),
      findsNothing,
    );
    expect(find.textContaining('扫码失败'), findsNothing);
    expect(platform.startCalls, 2);
    expect(platform.hasSession, isTrue);
  });

  testWidgets('④ 入口组合：商品编辑扫码 + 扫码配对不冲突', (WidgetTester tester) async {
    await pumpProductEditor(tester);
    await tapProductSkuScanButton(tester);
    expect(find.text('扫描条码'), findsOneWidget);
    expect(platform.startCalls, 1);

    await pushPairingScanPage(tester);

    expect(find.text('扫码配对'), findsOneWidget);
    expect(
      find.textContaining('The MobileScannerController is already running'),
      findsNothing,
    );
    expect(find.textContaining('扫码失败'), findsNothing);
    expect(platform.startCalls, 2);
    expect(platform.hasSession, isTrue);
  });

  testWidgets('负向：start 抛异常经 value.error → errorBuilder 显示，队列恢复后仍能扫码', (
    WidgetTester tester,
  ) async {
    platform.startError = const MobileScannerException(
      errorCode: MobileScannerErrorCode.genericError,
      errorDetails: MobileScannerErrorDetails(message: 'camera denied'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 200,
            child: BarcodeScanView(onScan: (BarcodeScanResult result) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('扫码失败：camera denied'), findsOneWidget);
    expect(platform.startCalls, 1);
    expect(platform.hasSession, isFalse);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 200,
            child: BarcodeScanView(onScan: (BarcodeScanResult result) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('扫码失败'), findsNothing);
    expect(platform.startCalls, 2);
    expect(platform.hasSession, isTrue);
  });

  test('负向：stop 抛异常后队列恢复，后续 acquire 正常执行', () async {
    final MobileScannerController first = _attachedController();
    final Object ownerA = Object();
    final Object ownerB = Object();

    await BarcodeScanSession.instance.acquire(
      ownerA,
      stop: () => first.stop(),
      start: () => first.start(),
    );
    expect(platform.startCalls, 1);

    platform.stopError = StateError('stop failed');
    await expectLater(
      BarcodeScanSession.instance.suspendActive(),
      throwsA(isA<StateError>()),
    );

    final MobileScannerController second = _attachedController();
    await BarcodeScanSession.instance.acquire(
      ownerB,
      stop: () => second.stop(),
      start: () => second.start(),
    );

    expect(second.value.isRunning, isTrue);
    expect(second.value.error, isNull);
    expect(platform.startCalls, 2);
    expect(platform.hasSession, isTrue);

    await BarcodeScanSession.instance.suspendActive();
    await first.dispose();
    await second.dispose();
  });
}

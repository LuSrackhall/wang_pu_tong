import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';
import 'package:pos_app/app/app.dart';
import 'package:pos_app/app/ledger/ledger_providers.dart';
import 'package:pos_app/features/checkout/application/checkout_controller.dart';
import 'package:pos_app/features/checkout/data/checkout_local_store.dart';
import 'package:pos_app/features/checkout/data/checkout_repository.dart';
import 'package:pos_app/features/checkout/data/checkout_repository_provider.dart';
import 'package:pos_app/features/checkout/domain/checkout_models.dart';
import 'package:pos_app/features/checkout/domain/checkout_permissions.dart';
import 'package:pos_app/features/products/data/product_repository.dart';
import 'package:pos_app/features/products/data/product_repository_provider.dart';
import 'package:pos_app/features/scanner/barcode_scan_capability.dart';
import 'package:pos_app/features/stock/data/stock_repository.dart';
import 'package:pos_app/features/stock/data/stock_repository_provider.dart';
import 'package:pos_app/features/sync/application/sync_status_controller.dart';
import 'package:pos_app/features/updates/application/update_backup_guard.dart';
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/application/update_check_scheduler.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/application/update_download_controller.dart';
import 'package:pos_app/features/updates/application/update_install_controller.dart';
import 'package:pos_app/features/updates/application/update_notice_controller.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/application/update_signature_verifier.dart';
import 'package:pos_app/features/updates/data/github_release_source.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';
import 'package:pos_app/features/updates/platform/android_update_bridge.dart';
import 'package:pos_app/features/updates/update_page.dart';

const String _tag = 'edge-20270102-0900-eeeeeee';
const String _assetName = 'app-arm64-v8a-release.apk';
const String _certSha =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
final List<int> _apkBytes = utf8.encode('signed-apk-binary');
final String _apkDigest = sha256.convert(_apkBytes).toString();

DateTime _fixedNow() => DateTime.utc(2027, 1, 2, 10, 0);

ReleaseInfo _flowRelease() {
  return ReleaseInfo(
    tagName: _tag,
    name: 'edge',
    prerelease: true,
    publishedAt: DateTime.utc(2027, 1, 2, 9),
    body: '自动更新端到端测试版本',
    assets: const <ReleaseAsset>[
      ReleaseAsset(
        name: _assetName,
        downloadUrl:
            'https://relay.example/v1/android/download/app-arm64-v8a-release.apk',
      ),
    ],
  );
}

class _MemorySettingsStore implements UpdateSettingsStore {
  _MemorySettingsStore(this.settings);

  UpdateSettings settings;
  int writeCount = 0;

  @override
  Future<UpdateSettings> read() async => settings;

  @override
  Future<void> write(UpdateSettings value) async {
    settings = value;
    writeCount += 1;
  }
}

class _FlowReleaseSource implements ReleaseSource {
  _FlowReleaseSource({required this.checksums});

  Map<String, String> checksums;
  int fetchReleasesCalls = 0;

  @override
  Future<List<ReleaseInfo>> fetchReleases() async {
    fetchReleasesCalls += 1;
    return <ReleaseInfo>[_flowRelease()];
  }

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async =>
      checksums;
}

/// 同步写文件的 UpdateService 替身：保留强制 SHA-256 比对与失败删除语义，
/// 避免 widget 测试伪异步 zone 里真实文件 IO 挂起。
class _FlowUpdateService extends UpdateService {
  _FlowUpdateService({
    required _FlowReleaseSource source,
    required super.settingsStore,
    required this.tempDirectory,
    required this.bytes,
  }) : _flowSource = source,
       super(source: source, tempDirectoryProvider: () async => tempDirectory);

  final _FlowReleaseSource _flowSource;
  final Directory tempDirectory;
  final List<int> bytes;
  int downloadCalls = 0;

  @override
  Future<AndroidDownloadResult> downloadAndroidInstaller(
    ReleaseInfo release,
    ReleaseAsset asset, {
    void Function(double progress)? onProgress,
  }) async {
    downloadCalls += 1;
    final File installer = File('${tempDirectory.path}/updates/${asset.name}');
    installer.parent.createSync(recursive: true);
    installer.writeAsBytesSync(bytes, flush: true);
    onProgress?.call(0.5);
    final Map<String, String> checksums;
    try {
      checksums = await _flowSource.fetchChecksums(release);
    } on UpdateSourceException catch (error) {
      _remove(installer);
      throw UpdateException('获取 SHA256SUMS 失败，拒绝安装：${error.message}');
    }
    final String? expected = checksums[asset.name]?.trim();
    if (expected == null || expected.isEmpty) {
      _remove(installer);
      throw UpdateException('SHA256SUMS 缺少 ${asset.name} 的校验和，拒绝安装');
    }
    final String digest = sha256
        .convert(installer.readAsBytesSync())
        .toString();
    if (digest.toLowerCase() != expected.toLowerCase()) {
      _remove(installer);
      throw const UpdateException('安装包 SHA-256 校验不匹配，拒绝安装');
    }
    onProgress?.call(1.0);
    return AndroidDownloadResult(
      installer: installer,
      checksumVerified: true,
      assetName: asset.name,
    );
  }

  void _remove(File file) {
    if (file.existsSync()) {
      file.deleteSync();
    }
  }
}

class _FlowBridge extends AndroidUpdateBridge {
  final List<String> log = <String>[];
  final StreamController<AndroidInstallResult> _results =
      StreamController<AndroidInstallResult>.broadcast();
  UpdateNetworkStatus networkStatus = const UpdateNetworkStatus(
    connected: true,
    isWifi: true,
    isMetered: false,
  );
  int apkVersionCode = 5;
  int currentVersionCode = 2;
  bool permissionGranted = true;
  int installApkCalls = 0;
  String? installedPath;

  @override
  Future<List<String>> getDeviceAbis() async {
    log.add('getDeviceAbis');
    return const <String>['arm64-v8a'];
  }

  @override
  Future<UpdateNetworkStatus> getNetworkStatus() async {
    log.add('getNetworkStatus');
    return networkStatus;
  }

  @override
  Future<bool> getInstallPermissionStatus() async {
    log.add('getInstallPermissionStatus');
    return permissionGranted;
  }

  @override
  Future<bool> openInstallPermissionSettings() async {
    log.add('openInstallPermissionSettings');
    return true;
  }

  @override
  Future<int> getApkVersionCode(String path) async {
    log.add('getApkVersionCode');
    return apkVersionCode;
  }

  @override
  Future<int> getCurrentVersionCode() async {
    log.add('getCurrentVersionCode');
    return currentVersionCode;
  }

  @override
  Future<String> getApkSignerSha256(String path) async {
    log.add('getApkSignerSha256');
    return _certSha;
  }

  @override
  Future<void> installApk(String path) async {
    log.add('installApk');
    installApkCalls += 1;
    installedPath = path;
  }

  @override
  Stream<AndroidInstallResult> get onInstallResult => _results.stream;

  void emitResult(AndroidInstallResult result) {
    _results.add(result);
  }
}

/// 同步落盘的升级前备份守护替身：真实写出备份文件，但不做跨帧异步 IO。
class _SyncBackupGuard extends UpdateBackupGuard {
  _SyncBackupGuard({required this.directory});

  final Directory directory;
  bool fail = false;
  int calls = 0;
  File? lastFile;

  @override
  Future<UpdateBackupResult> ensureBackup() async {
    calls += 1;
    if (fail) {
      throw const UpdateBackupException('磁盘已满');
    }
    final Directory autoDirectory = Directory('${directory.path}/backups/auto')
      ..createSync(recursive: true);
    final File file = File(
      '${autoDirectory.path}/wang_pu_tong_auto_20270102_090005.json',
    );
    file.writeAsStringSync('{"events":[],"source":"auto"}', flush: true);
    lastFile = file;
    return UpdateBackupResult(filePath: file.path);
  }
}

class _FlowHarness {
  const _FlowHarness({required this.container});

  final ProviderContainer container;
}

SyncStatusState _syncStatus(bool syncing) => SyncStatusState(
  peers: const <SyncPeerView>[],
  syncingPeerIds: syncing ? const <String>{'peer-a'} : const <String>{},
  now: DateTime.utc(2027, 1, 2, 10),
  freshFor: const Duration(minutes: 5),
);

CartDraft _cart({required bool empty}) {
  final DateTime now = DateTime.utc(2027, 1, 2);
  return CartDraft(
    draftId: 'draft-flow',
    saleId: 'sale-flow',
    status: DraftStatus.active,
    note: '',
    createdAt: now,
    updatedAt: now,
    lines: empty
        ? const <CheckoutLine>[]
        : const <CheckoutLine>[
            CheckoutLine(
              stockUnitId: 'su-1',
              sku: '6901234567890',
              name: '收银中商品',
              qty: 1,
              unitPrice: Money.cents(350),
            ),
          ],
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxFrames = 200,
}) async {
  for (int index = 0; index < maxFrames; index += 1) {
    await tester.pump(const Duration(milliseconds: 20));
    if (condition()) {
      return;
    }
  }
  expect(condition(), isTrue);
}

void main() {
  late SqliteEventStore ledgerStore;
  late ProductRepository productRepository;
  late CheckoutRepository checkoutRepository;
  late StockRepository stockRepository;

  setUp(() {
    ledgerStore = SqliteEventStore(openInMemoryLedgerDatabase());
    productRepository = ProductRepository(
      eventStore: ledgerStore,
      projectionStore: SqliteProjectionStore(ledgerStore),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    checkoutRepository = CheckoutRepository(
      eventStore: ledgerStore,
      localStore: CheckoutLocalStore(ledgerStore.database),
      productRepository: productRepository,
      permissions: CheckoutPermissions(ledgerStore),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
    stockRepository = StockRepository(
      eventStore: ledgerStore,
      projectionStore: SqliteProjectionStore(ledgerStore),
      storeId: 'store-test',
      deviceId: 'device-test',
    );
  });

  tearDown(() {
    ledgerStore.database.dispose();
  });

  Future<_FlowHarness> pumpFlowApp(
    WidgetTester tester, {
    required _MemorySettingsStore settingsStore,
    required _FlowReleaseSource source,
    required _FlowBridge bridge,
    required _SyncBackupGuard backupGuard,
    required _FlowUpdateService service,
    required Directory tempDirectory,
    bool busyCart = false,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final UpdateCheckScheduler scheduler = UpdateCheckScheduler(
      settingsStore: settingsStore,
      isAndroid: true,
      clock: _fixedNow,
      checkForUpdate: () => service.checkForUpdate(),
    );
    addTearDown(scheduler.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventStoreProvider.overrideWith((Ref ref) async => ledgerStore),
          productRepositoryProvider.overrideWith(
            (Ref ref) async => productRepository,
          ),
          checkoutRepositoryProvider.overrideWith(
            (Ref ref) async => checkoutRepository,
          ),
          stockRepositoryProvider.overrideWith(
            (Ref ref) async => stockRepository,
          ),
          syncStatusControllerProvider.overrideWithBuild(
            (Ref ref, SyncStatusController notifier) => _syncStatus(false),
          ),
          barcodeScanPlatformProvider.overrideWithValue(
            const BarcodeScanPlatform(),
          ),
          isAndroidPlatformProvider.overrideWithValue(true),
          appForegroundProvider.overrideWithBuild(
            (Ref ref, AppForegroundNotifier notifier) => true,
          ),
          updateBusyGateProvider.overrideWithValue(
            UpdateBusyGate(
              cartHasItems: () => busyCart,
              checkoutInProgress: () => false,
              syncing: () => false,
              isForeground: () => true,
            ),
          ),
          updateSettingsStoreProvider.overrideWithValue(settingsStore),
          releaseSourceProvider.overrideWithValue(source),
          updateServiceProvider.overrideWithValue(service),
          androidUpdateBridgeProvider.overrideWithValue(bridge),
          updateBackupGuardProvider.overrideWithValue(backupGuard),
          updateNoticeClockProvider.overrideWithValue(_fixedNow),
          updateCheckSchedulerProvider.overrideWithValue(scheduler),
          updateDownloadControllerProvider.overrideWith(
            () => UpdateDownloadController(
              bridge: bridge,
              signatureVerifier: UpdateSignatureVerifier(
                bridge: bridge,
                expectedSha256: _certSha,
              ),
            ),
          ),
          if (busyCart)
            checkoutControllerProvider.overrideWithBuild(
              (Ref ref, CheckoutController notifier) => CheckoutState(
                cart: _cart(empty: false),
                heldOrders: const <CartDraft>[],
              ),
            ),
        ],
        child: const WangPuTongApp(),
      ),
    );
    await tester.pumpAndSettle();
    final BuildContext context = tester.element(find.byType(MaterialApp));
    final ProviderContainer container = ProviderScope.containerOf(
      context,
      listen: false,
    );
    return _FlowHarness(container: container);
  }

  group('Android 自动更新端到端闭环（BR-001 / AC-001 / EX-001）', () {
    testWidgets(
      '启动延迟检查 → banner → 闲时自动下载 → 强制校验 → 防降级 → 备份 → installApk → 结果回传',
      (WidgetTester tester) async {
        final Directory tempDirectory = Directory.systemTemp.createTempSync(
          'wpt-update-flow-',
        );
        addTearDown(() {
          if (tempDirectory.existsSync()) {
            tempDirectory.deleteSync(recursive: true);
          }
        });
        final _MemorySettingsStore settingsStore = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        final _FlowReleaseSource source = _FlowReleaseSource(
          checksums: <String, String>{_assetName: _apkDigest},
        );
        final _FlowBridge bridge = _FlowBridge();
        final _SyncBackupGuard backupGuard = _SyncBackupGuard(
          directory: tempDirectory,
        );
        final _FlowUpdateService service = _FlowUpdateService(
          source: source,
          settingsStore: settingsStore,
          tempDirectory: tempDirectory,
          bytes: _apkBytes,
        );
        final _FlowHarness harness = await pumpFlowApp(
          tester,
          settingsStore: settingsStore,
          source: source,
          bridge: bridge,
          backupGuard: backupGuard,
          service: service,
          tempDirectory: tempDirectory,
        );

        expect(harness.container.read(updateFeatureIsAndroidProvider), isTrue);
        expect(source.fetchReleasesCalls, 0, reason: '启动后未到 15s 延迟不检查');
        await tester.pump(const Duration(seconds: 15));
        await _pumpUntil(
          tester,
          () =>
              harness.container.read(updateDownloadControllerProvider).status ==
              UpdateDownloadStatus.ready,
        );

        expect(source.fetchReleasesCalls, 1);
        expect(
          find.byKey(const ValueKey<String>('update-notice-banner')),
          findsOneWidget,
        );
        expect(find.textContaining('发现新版本 $_tag'), findsWidgets);

        final UpdateDownloadState download = harness.container.read(
          updateDownloadControllerProvider,
        );
        expect(download.checksumVerified, isTrue);
        expect(download.signatureVerified, isTrue);
        expect(download.progress, 1.0);
        expect(download.assetName, _assetName);
        final File apk = File(download.downloadedFilePath!);
        expect(apk.existsSync(), isTrue);
        expect(apk.readAsBytesSync(), _apkBytes);
        expect(service.downloadCalls, 1);

        await _pumpUntil(tester, () => bridge.installApkCalls == 1);
        expect(bridge.installedPath, apk.path);
        expect(backupGuard.calls, 1);
        expect(backupGuard.lastFile!.existsSync(), isTrue);
        expect(backupGuard.lastFile!.lengthSync(), greaterThan(0));

        int indexOf(String call) => bridge.log.indexOf(call);
        expect(indexOf('getNetworkStatus'), greaterThanOrEqualTo(0));
        expect(indexOf('getDeviceAbis'), greaterThanOrEqualTo(0));
        expect(indexOf('getApkSignerSha256'), greaterThanOrEqualTo(0));
        expect(
          indexOf('getApkSignerSha256'),
          lessThan(indexOf('getApkVersionCode')),
        );
        expect(
          indexOf('getApkVersionCode'),
          lessThan(indexOf('getCurrentVersionCode')),
        );
        expect(
          indexOf('getCurrentVersionCode'),
          lessThan(indexOf('getInstallPermissionStatus')),
        );
        expect(
          indexOf('getInstallPermissionStatus'),
          lessThan(indexOf('installApk')),
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('update-notice-view')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(UpdatePage), findsOneWidget);

        bridge.emitResult(
          const AndroidInstallResult(
            status: AndroidInstallStatus.success,
            message: '安装完成',
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('update-install-result')),
          findsOneWidget,
        );
        expect(find.text('安装成功'), findsOneWidget);
        expect(settingsStore.settings.lastInstallResult!['status'], 'success');
        expect(settingsStore.settings.lastInstallResult!['tag'], _tag);
        expect(
          find.byKey(const ValueKey<String>('update-last-install-result')),
          findsOneWidget,
        );
      },
    );

    testWidgets('忙时购物车非空：全程不提醒、不下载、不安装', (WidgetTester tester) async {
      final Directory tempDirectory = Directory.systemTemp.createTempSync(
        'wpt-update-flow-busy-',
      );
      addTearDown(() {
        if (tempDirectory.existsSync()) {
          tempDirectory.deleteSync(recursive: true);
        }
      });
      final _MemorySettingsStore settingsStore = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FlowReleaseSource source = _FlowReleaseSource(
        checksums: <String, String>{_assetName: _apkDigest},
      );
      final _FlowBridge bridge = _FlowBridge();
      final _SyncBackupGuard backupGuard = _SyncBackupGuard(
        directory: tempDirectory,
      );
      final _FlowUpdateService service = _FlowUpdateService(
        source: source,
        settingsStore: settingsStore,
        tempDirectory: tempDirectory,
        bytes: _apkBytes,
      );
      final _FlowHarness harness = await pumpFlowApp(
        tester,
        settingsStore: settingsStore,
        source: source,
        bridge: bridge,
        backupGuard: backupGuard,
        service: service,
        tempDirectory: tempDirectory,
        busyCart: true,
      );

      await tester.pump(const Duration(seconds: 15));
      await _pumpUntil(tester, () => source.fetchReleasesCalls == 1);
      for (int index = 0; index < 20; index += 1) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsNothing,
      );
      expect(harness.container.read(updateNoticeControllerProvider), isNull);
      expect(
        harness.container.read(updateDownloadControllerProvider).status,
        UpdateDownloadStatus.idle,
      );
      expect(service.downloadCalls, 0);
      expect(bridge.installApkCalls, 0);
      expect(backupGuard.calls, 0);
    });

    testWidgets('计费网络：出现非模态 banner 但不自动下载、不安装', (WidgetTester tester) async {
      final Directory tempDirectory = Directory.systemTemp.createTempSync(
        'wpt-update-flow-metered-',
      );
      addTearDown(() {
        if (tempDirectory.existsSync()) {
          tempDirectory.deleteSync(recursive: true);
        }
      });
      final _MemorySettingsStore settingsStore = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FlowReleaseSource source = _FlowReleaseSource(
        checksums: <String, String>{_assetName: _apkDigest},
      );
      final _FlowBridge bridge = _FlowBridge()
        ..networkStatus = const UpdateNetworkStatus(
          connected: true,
          isWifi: true,
          isMetered: true,
        );
      final _SyncBackupGuard backupGuard = _SyncBackupGuard(
        directory: tempDirectory,
      );
      final _FlowUpdateService service = _FlowUpdateService(
        source: source,
        settingsStore: settingsStore,
        tempDirectory: tempDirectory,
        bytes: _apkBytes,
      );
      final _FlowHarness harness = await pumpFlowApp(
        tester,
        settingsStore: settingsStore,
        source: source,
        bridge: bridge,
        backupGuard: backupGuard,
        service: service,
        tempDirectory: tempDirectory,
      );

      await tester.pump(const Duration(seconds: 15));
      await _pumpUntil(
        tester,
        () => harness.container.read(updateNoticeControllerProvider) != null,
      );
      for (int index = 0; index < 20; index += 1) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsOneWidget,
      );
      expect(find.text('发现新版本 $_tag'), findsOneWidget);
      expect(bridge.log, contains('getNetworkStatus'));
      expect(service.downloadCalls, 0);
      expect(
        harness.container.read(updateDownloadControllerProvider).status,
        UpdateDownloadStatus.idle,
      );
      expect(bridge.installApkCalls, 0);
      expect(backupGuard.calls, 0);
    });

    testWidgets('SHA-256 不匹配：下载校验失败、删除文件且不调用 installApk', (
      WidgetTester tester,
    ) async {
      final Directory tempDirectory = Directory.systemTemp.createTempSync(
        'wpt-update-flow-sha-',
      );
      addTearDown(() {
        if (tempDirectory.existsSync()) {
          tempDirectory.deleteSync(recursive: true);
        }
      });
      final _MemorySettingsStore settingsStore = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FlowReleaseSource source = _FlowReleaseSource(
        checksums: <String, String>{
          _assetName: List<String>.filled(64, '0').join(),
        },
      );
      final _FlowBridge bridge = _FlowBridge();
      final _SyncBackupGuard backupGuard = _SyncBackupGuard(
        directory: tempDirectory,
      );
      final _FlowUpdateService service = _FlowUpdateService(
        source: source,
        settingsStore: settingsStore,
        tempDirectory: tempDirectory,
        bytes: _apkBytes,
      );
      final _FlowHarness harness = await pumpFlowApp(
        tester,
        settingsStore: settingsStore,
        source: source,
        bridge: bridge,
        backupGuard: backupGuard,
        service: service,
        tempDirectory: tempDirectory,
      );

      await tester.pump(const Duration(seconds: 15));
      await _pumpUntil(
        tester,
        () =>
            harness.container.read(updateDownloadControllerProvider).status ==
            UpdateDownloadStatus.failed,
      );

      final UpdateDownloadState download = harness.container.read(
        updateDownloadControllerProvider,
      );
      expect(download.errorMessage, contains('SHA-256 校验不匹配'));
      expect(download.downloadedFilePath, isNull);
      expect(
        File('${tempDirectory.path}/updates/$_assetName').existsSync(),
        isFalse,
      );
      expect(service.downloadCalls, 1);
      expect(bridge.installApkCalls, 0);
      expect(backupGuard.calls, 0);
    });

    testWidgets('升级前备份失败：阻断安装且不调用 installApk', (WidgetTester tester) async {
      final Directory tempDirectory = Directory.systemTemp.createTempSync(
        'wpt-update-flow-backup-',
      );
      addTearDown(() {
        if (tempDirectory.existsSync()) {
          tempDirectory.deleteSync(recursive: true);
        }
      });
      final _MemorySettingsStore settingsStore = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FlowReleaseSource source = _FlowReleaseSource(
        checksums: <String, String>{_assetName: _apkDigest},
      );
      final _FlowBridge bridge = _FlowBridge();
      final _SyncBackupGuard backupGuard = _SyncBackupGuard(
        directory: tempDirectory,
      )..fail = true;
      final _FlowUpdateService service = _FlowUpdateService(
        source: source,
        settingsStore: settingsStore,
        tempDirectory: tempDirectory,
        bytes: _apkBytes,
      );
      final _FlowHarness harness = await pumpFlowApp(
        tester,
        settingsStore: settingsStore,
        source: source,
        bridge: bridge,
        backupGuard: backupGuard,
        service: service,
        tempDirectory: tempDirectory,
      );

      await tester.pump(const Duration(seconds: 15));
      await _pumpUntil(
        tester,
        () =>
            harness.container
                .read(updateInstallerControllerProvider)
                .value
                ?.message
                ?.contains('升级前自动备份失败，已取消安装') ==
            true,
      );

      final UpdateInstallState state = harness.container
          .read(updateInstallerControllerProvider)
          .value!;
      expect(state.message, '升级前自动备份失败，已取消安装：磁盘已满');
      expect(state.installing, isFalse);
      expect(backupGuard.calls, 1);
      expect(bridge.installApkCalls, 0);
    });

    testWidgets('设置页手动检查更新：banner 非模态 → 闲时自动下载 → 自动安装（跨模块交互）', (
      WidgetTester tester,
    ) async {
      final Directory tempDirectory = Directory.systemTemp.createTempSync(
        'wpt-update-flow-manual-',
      );
      addTearDown(() {
        if (tempDirectory.existsSync()) {
          tempDirectory.deleteSync(recursive: true);
        }
      });
      final _MemorySettingsStore settingsStore = _MemorySettingsStore(
        const UpdateSettings(
          channel: UpdateChannel.edge,
          autoCheckEnabled: false,
        ),
      );
      final _FlowReleaseSource source = _FlowReleaseSource(
        checksums: <String, String>{_assetName: _apkDigest},
      );
      final _FlowBridge bridge = _FlowBridge();
      final _SyncBackupGuard backupGuard = _SyncBackupGuard(
        directory: tempDirectory,
      );
      final _FlowUpdateService service = _FlowUpdateService(
        source: source,
        settingsStore: settingsStore,
        tempDirectory: tempDirectory,
        bytes: _apkBytes,
      );
      final _FlowHarness harness = await pumpFlowApp(
        tester,
        settingsStore: settingsStore,
        source: source,
        bridge: bridge,
        backupGuard: backupGuard,
        service: service,
        tempDirectory: tempDirectory,
      );

      await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('settings-update')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Android 应用内自动更新'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('settings-update')));
      await tester.pumpAndSettle();
      expect(find.byType(UpdatePage), findsOneWidget);
      expect(
        source.fetchReleasesCalls,
        0,
        reason: 'autoCheckEnabled=false 时调度器不自动检查',
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('update-check-button')),
      );
      await _pumpUntil(
        tester,
        () =>
            harness.container.read(updateDownloadControllerProvider).status ==
            UpdateDownloadStatus.ready,
      );
      expect(source.fetchReleasesCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsOneWidget,
      );
      expect(find.textContaining('发现新版本 $_tag'), findsWidgets);

      await _pumpUntil(tester, () => bridge.installApkCalls == 1);
      expect(service.downloadCalls, 1);
      expect(backupGuard.calls, 1);
      expect(bridge.installedPath, isNotNull);
      expect(
        find.byKey(const ValueKey<String>('update-android-download-card')),
        findsOneWidget,
      );
      expect(find.textContaining('SHA-256 与签名证书指纹校验通过'), findsOneWidget);
    });
  });
}

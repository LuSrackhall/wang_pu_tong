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
import 'package:pos_app/features/updates/application/update_busy_gate.dart';
import 'package:pos_app/features/updates/application/update_check_scheduler.dart';
import 'package:pos_app/features/updates/application/update_controller.dart';
import 'package:pos_app/features/updates/application/update_notice_controller.dart';
import 'package:pos_app/features/updates/application/update_service.dart';
import 'package:pos_app/features/updates/data/github_release_source.dart';
import 'package:pos_app/features/updates/data/update_settings_store.dart';
import 'package:pos_app/features/updates/domain/release_info.dart';
import 'package:pos_app/features/updates/domain/update_channel.dart';
import 'package:pos_app/features/updates/update_page.dart';

const String _tagV1 = 'edge-20270102-0800-aaaaaaa';
const String _tagV2 = 'edge-20270102-0900-bbbbbbb';

ReleaseInfo _release(String tag) {
  return ReleaseInfo(
    tagName: tag,
    name: tag,
    prerelease: true,
    publishedAt: DateTime.utc(2027, 1, 2, tag.contains('0900') ? 9 : 8),
    body: '自动更新测试版本',
    assets: const <ReleaseAsset>[],
  );
}

UpdateCheckResult _checkResult(String tag) {
  return UpdateCheckResult(
    channel: UpdateChannel.edge,
    currentVersion: '0.1.0+1',
    checkedAt: DateTime.utc(2027, 1, 2, 10),
    latest: _release(tag),
    buildTimestamp: DateTime.utc(2027, 1, 1, 0),
    buildCommitSha: '0000000',
  );
}

class _FakeReleaseSource implements ReleaseSource {
  _FakeReleaseSource(this.tags);

  List<String> tags;

  @override
  Future<List<ReleaseInfo>> fetchReleases() async =>
      tags.map(_release).toList(growable: false);

  @override
  Future<Map<String, String>> fetchChecksums(ReleaseInfo release) async =>
      const <String, String>{};
}

class _MemorySettingsStore implements UpdateSettingsStore {
  _MemorySettingsStore(this.settings);

  UpdateSettings settings;

  @override
  Future<UpdateSettings> read() async => settings;

  @override
  Future<void> write(UpdateSettings value) async {
    settings = value;
  }
}

class _FixedCheckoutController extends CheckoutController {
  _FixedCheckoutController(this.initial);

  final CheckoutState initial;

  @override
  Future<CheckoutState> build() async => initial;

  void emitState(CheckoutState next) {
    state = AsyncData<CheckoutState>(next);
  }
}

class _FixedSyncStatusController extends SyncStatusController {
  _FixedSyncStatusController(this.initial);

  final SyncStatusState initial;

  @override
  Future<SyncStatusState> build() async => initial;

  void emitState(SyncStatusState next) {
    state = AsyncData<SyncStatusState>(next);
  }
}

CartDraft _cartDraft(bool empty) => CartDraft(
  draftId: 'd1',
  saleId: 's1',
  status: DraftStatus.active,
  note: '',
  createdAt: DateTime.utc(2027, 1, 2),
  updatedAt: DateTime.utc(2027, 1, 2),
  lines: _cartLines(empty),
);

SyncStatusState _syncStatus(bool syncing) => SyncStatusState(
  peers: const <SyncPeerView>[],
  syncingPeerIds: _peerIds(syncing),
  now: DateTime.utc(2027, 1, 2, 10),
  freshFor: const Duration(minutes: 5),
);

DateTime _fixedNow() => DateTime.utc(2027, 1, 2, 10, 0);

Set<String> _peerIds(bool syncing) => syncing ? <String>{'peer-a'} : <String>{};

List<CheckoutLine> _cartLines(bool empty) => empty
    ? const <CheckoutLine>[]
    : const <CheckoutLine>[
        CheckoutLine(
          stockUnitId: 'su-1',
          sku: '6901234567890',
          name: '可乐',
          qty: 1,
          unitPrice: Money.cents(350),
        ),
      ];

void main() {
  group('UpdateNoticeController 规则（BR-003 / BR-005 / AC-003 / AC-005）', () {
    testWidgets('闲时（前台且非忙）发现新版本产出提醒；无更新或已忽略/稍后未过期不提醒', (
      WidgetTester tester,
    ) async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final ProviderContainer container = ProviderContainer(
        overrides: [
          updateSettingsStoreProvider.overrideWithValue(store),
          updateFeatureIsAndroidProvider.overrideWithValue(true),
          updateNoticeClockProvider.overrideWithValue(_fixedNow),
          appForegroundProvider.overrideWithBuild(
            (Ref ref, AppForegroundNotifier notifier) => true,
          ),
          checkoutControllerProvider.overrideWithBuild(
            (Ref ref, CheckoutController notifier) => CheckoutState(
              cart: CartDraft(
                draftId: 'd1',
                saleId: 's1',
                status: DraftStatus.active,
                note: '',
                createdAt: DateTime.utc(2027, 1, 2),
                updatedAt: DateTime.utc(2027, 1, 2),
                lines: _cartLines(true == false),
              ),
              heldOrders: const <CartDraft>[],
            ),
          ),
          checkoutInProgressProvider.overrideWithBuild(
            (Ref ref, CheckoutInProgressNotifier notifier) => false,
          ),
          syncStatusControllerProvider.overrideWithBuild(
            (Ref ref, SyncStatusController notifier) => SyncStatusState(
              peers: const <SyncPeerView>[],
              syncingPeerIds: _peerIds(false),
              now: _fixedNow(),
              freshFor: const Duration(minutes: 5),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final UpdateNoticeController controller = container.read(
        updateNoticeControllerProvider.notifier,
      );
      await controller.considerResult(_checkResult(_tagV1));
      await tester.pump();
      expect(container.read(updateNoticeControllerProvider)?.tag, _tagV1);

      // 忽略持久化后不提醒同 tag。
      await controller.ignore();
      await tester.pump();
      expect(container.read(updateNoticeControllerProvider), isNull);
      expect(store.settings.ignoredTag, _tagV1);
      await controller.considerResult(_checkResult(_tagV1));
      await tester.pump();
      expect(container.read(updateNoticeControllerProvider), isNull);

      // 不同 tag 不受 ignoredTag 影响；稍后设置后 24h 内不再提醒。
      await controller.considerResult(_checkResult(_tagV2));
      await tester.pump();
      expect(container.read(updateNoticeControllerProvider)?.tag, _tagV2);
      await controller.snooze();
      await tester.pump();
      expect(container.read(updateNoticeControllerProvider), isNull);
      expect(
        store.settings.snoozedUntil,
        _fixedNow().add(const Duration(hours: 24)),
      );
      await controller.considerResult(_checkResult(_tagV2));
      await tester.pump();
      expect(container.read(updateNoticeControllerProvider), isNull);
    });

    testWidgets('旧 snoozedUntil 已过期则正常提醒；旧 ignoredTag 精确匹配忽略', (
      WidgetTester tester,
    ) async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        UpdateSettings(
          channel: UpdateChannel.edge,
          ignoredTag: 'edge-ignored-other',
          snoozedUntil: _fixedNow().subtract(const Duration(minutes: 1)),
        ),
      );
      final ProviderContainer container = ProviderContainer(
        overrides: [
          updateSettingsStoreProvider.overrideWithValue(store),
          updateFeatureIsAndroidProvider.overrideWithValue(true),
          updateNoticeClockProvider.overrideWithValue(_fixedNow),
          appForegroundProvider.overrideWithBuild(
            (Ref ref, AppForegroundNotifier notifier) => true,
          ),
          checkoutControllerProvider.overrideWithBuild(
            (Ref ref, CheckoutController notifier) => CheckoutState(
              cart: CartDraft(
                draftId: 'd1',
                saleId: 's1',
                status: DraftStatus.active,
                note: '',
                createdAt: DateTime.utc(2027, 1, 2),
                updatedAt: DateTime.utc(2027, 1, 2),
                lines: _cartLines(true == false),
              ),
              heldOrders: const <CartDraft>[],
            ),
          ),
          checkoutInProgressProvider.overrideWithBuild(
            (Ref ref, CheckoutInProgressNotifier notifier) => false,
          ),
          syncStatusControllerProvider.overrideWithBuild(
            (Ref ref, SyncStatusController notifier) => SyncStatusState(
              peers: const <SyncPeerView>[],
              syncingPeerIds: _peerIds(false),
              now: _fixedNow(),
              freshFor: const Duration(minutes: 5),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final UpdateNoticeController controller = container.read(
        updateNoticeControllerProvider.notifier,
      );
      await controller.considerResult(_checkResult(_tagV1));
      await tester.pump();
      expect(container.read(updateNoticeControllerProvider)?.tag, _tagV1);
    });

    testWidgets('忙时（购物车非空 / 结账中 / 同步中）不立即展示，回到闲时再展示', (
      WidgetTester tester,
    ) async {
      for (final String busyKind in <String>['cart', 'checkout', 'sync']) {
        final _MemorySettingsStore store = _MemorySettingsStore(
          const UpdateSettings(channel: UpdateChannel.edge),
        );
        final _FixedCheckoutController checkoutNotifier =
            _FixedCheckoutController(
              CheckoutState(
                cart: _cartDraft(busyKind != 'cart'),
                heldOrders: const <CartDraft>[],
              ),
            );
        final _FixedSyncStatusController syncNotifier =
            _FixedSyncStatusController(_syncStatus(busyKind == 'sync'));

        final ProviderContainer container = ProviderContainer(
          overrides: [
            updateSettingsStoreProvider.overrideWithValue(store),
            updateFeatureIsAndroidProvider.overrideWithValue(true),
            updateNoticeClockProvider.overrideWithValue(_fixedNow),
            checkoutControllerProvider.overrideWith(() => checkoutNotifier),
            syncStatusControllerProvider.overrideWith(() => syncNotifier),
          ],
        );
        final UpdateNoticeController controller = container.read(
          updateNoticeControllerProvider.notifier,
        );
        await controller.considerResult(_checkResult(_tagV1));
        await tester.pump();
        expect(
          container.read(updateNoticeControllerProvider),
          isNull,
          reason: '$busyKind 忙时不提醒',
        );

        // 切回非忙且前台：恢复闲时后展示缓存候选。
        checkoutNotifier.emitState(
          CheckoutState(
            cart: _cartDraft(true),
            heldOrders: const <CartDraft>[],
          ),
        );
        syncNotifier.emitState(_syncStatus(false));
        container
            .read(checkoutInProgressProvider.notifier)
            .setInProgress(false);
        await tester.pump(const Duration(milliseconds: 10));
        await tester.pump(const Duration(milliseconds: 10));
        expect(
          container.read(updateNoticeControllerProvider)?.tag,
          _tagV1,
          reason: '$busyKind 忙态解除后闲时展示',
        );
        container.dispose();
      }
    });

    testWidgets('后台（paused/inactive 非前台）不展示提醒，回到 resumed 后再展示（OQ-022）', (
      WidgetTester tester,
    ) async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final ProviderContainer container = ProviderContainer(
        overrides: [
          updateSettingsStoreProvider.overrideWithValue(store),
          updateFeatureIsAndroidProvider.overrideWithValue(true),
          updateNoticeClockProvider.overrideWithValue(_fixedNow),
          appForegroundProvider.overrideWithBuild(
            (Ref ref, AppForegroundNotifier notifier) => false,
          ),
          checkoutControllerProvider.overrideWithBuild(
            (Ref ref, CheckoutController notifier) => CheckoutState(
              cart: CartDraft(
                draftId: 'd1',
                saleId: 's1',
                status: DraftStatus.active,
                note: '',
                createdAt: DateTime.utc(2027, 1, 2),
                updatedAt: DateTime.utc(2027, 1, 2),
                lines: _cartLines(true == false),
              ),
              heldOrders: const <CartDraft>[],
            ),
          ),
          checkoutInProgressProvider.overrideWithBuild(
            (Ref ref, CheckoutInProgressNotifier notifier) => false,
          ),
          syncStatusControllerProvider.overrideWithBuild(
            (Ref ref, SyncStatusController notifier) => SyncStatusState(
              peers: const <SyncPeerView>[],
              syncingPeerIds: _peerIds(false),
              now: _fixedNow(),
              freshFor: const Duration(minutes: 5),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final UpdateNoticeController controller = container.read(
        updateNoticeControllerProvider.notifier,
      );
      await controller.considerResult(_checkResult(_tagV1));
      await tester.pump();
      expect(container.read(updateNoticeControllerProvider), isNull);

      container
          .read(appForegroundProvider.notifier)
          .setLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 10));
      expect(container.read(updateNoticeControllerProvider)?.tag, _tagV1);
    });

    testWidgets('非 Android 不提醒且不写设置（BR-004 / AC-004）', (
      WidgetTester tester,
    ) async {
      final _MemorySettingsStore store = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final ProviderContainer container = ProviderContainer(
        overrides: [
          updateSettingsStoreProvider.overrideWithValue(store),
          updateFeatureIsAndroidProvider.overrideWithValue(false),
          updateNoticeClockProvider.overrideWithValue(_fixedNow),
          appForegroundProvider.overrideWithBuild(
            (Ref ref, AppForegroundNotifier notifier) => true,
          ),
          checkoutControllerProvider.overrideWithBuild(
            (Ref ref, CheckoutController notifier) => CheckoutState(
              cart: CartDraft(
                draftId: 'd1',
                saleId: 's1',
                status: DraftStatus.active,
                note: '',
                createdAt: DateTime.utc(2027, 1, 2),
                updatedAt: DateTime.utc(2027, 1, 2),
                lines: _cartLines(true == false),
              ),
              heldOrders: const <CartDraft>[],
            ),
          ),
          checkoutInProgressProvider.overrideWithBuild(
            (Ref ref, CheckoutInProgressNotifier notifier) => false,
          ),
          syncStatusControllerProvider.overrideWithBuild(
            (Ref ref, SyncStatusController notifier) => SyncStatusState(
              peers: const <SyncPeerView>[],
              syncingPeerIds: _peerIds(false),
              now: _fixedNow(),
              freshFor: const Duration(minutes: 5),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final UpdateNoticeController controller = container.read(
        updateNoticeControllerProvider.notifier,
      );
      expect(container.read(updateNoticeControllerProvider), isNull);
      await controller.considerResult(_checkResult(_tagV1));
      await tester.pump();
      expect(container.read(updateNoticeControllerProvider), isNull);
      await controller.snooze();
      await tester.pump();
      expect(store.settings.snoozedUntil, isNull);
    });
  });

  group('AppShell 非模态提醒 banner（BR-003 / BR-004 / OQ-026）', () {
    late SqliteEventStore store;
    late ProductRepository productRepository;
    late CheckoutRepository checkoutRepository;
    late StockRepository stockRepository;

    setUp(() {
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
      stockRepository = StockRepository(
        eventStore: store,
        projectionStore: SqliteProjectionStore(store),
        storeId: 'store-test',
        deviceId: 'device-test',
      );
    });

    tearDown(() {
      store.database.dispose();
    });

    Future<ProviderContainer> pumpShellApp(
      WidgetTester tester, {
      required bool isAndroid,
      required _MemorySettingsStore settingsStore,
      required _FakeReleaseSource releaseSource,
    }) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final UpdateCheckScheduler nonAndroidScheduler = UpdateCheckScheduler(
        settingsStore: settingsStore,
        isAndroid: false,
        checkForUpdate: () async => throw StateError('no auto check in test'),
      );
      addTearDown(nonAndroidScheduler.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eventStoreProvider.overrideWith((Ref ref) async => store),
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
            updateSettingsStoreProvider.overrideWithValue(settingsStore),
            releaseSourceProvider.overrideWithValue(releaseSource),
            updateFeatureIsAndroidProvider.overrideWithValue(isAndroid),
            updateNoticeClockProvider.overrideWithValue(_fixedNow),
            updateCheckSchedulerProvider.overrideWithValue(nonAndroidScheduler),
          ],
          child: const WangPuTongApp(),
        ),
      );
      await tester.pumpAndSettle();

      final BuildContext context = tester.element(find.byType(MaterialApp));
      return ProviderScope.containerOf(context, listen: false);
    }

    testWidgets('手动「检查更新」后闲时弹出非模态 banner，三个按钮可用且无阻塞 showDialog', (
      WidgetTester tester,
    ) async {
      final _MemorySettingsStore settingsStore = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FakeReleaseSource releaseSource = _FakeReleaseSource(<String>[
        _tagV1,
      ]);
      await pumpShellApp(
        tester,
        isAndroid: true,
        settingsStore: settingsStore,
        releaseSource: releaseSource,
      );

      // 先切到设置 Tab，核对设置页入口与 OQ-026 副标题。
      await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('settings-update')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('settings-update')),
        findsOneWidget,
      );
      expect(find.text('Android 应用内自动更新'), findsOneWidget);
      expect(find.text('Edge/Stable 渠道与 Windows 安装包更新'), findsNothing);

      // 手动进入「应用更新」点「检查更新」（手动入口保留 AC-002）。
      await tester.tap(find.byKey(const ValueKey<String>('settings-update')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('update-check-button')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('update-check-button')),
      );
      await tester.pumpAndSettle();

      // banner 出现在顶部，文案正确，三个 key 齐全，无 showDialog 模态路由。
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsOneWidget,
      );
      expect(find.text('发现新版本 $_tagV1'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('update-notice-view')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('update-notice-later')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('update-notice-dismiss')),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(MaterialBanner), findsOneWidget);

      // 非模态：banner 存在时底部导航依然可点击切换，不打断当前操作。
      await tester.tap(find.byKey(const ValueKey<String>('nav-products')));
      await tester.pumpAndSettle();
      expect(find.text('商品'), findsWidgets);
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsOneWidget,
      );

      // 点「稍后」：隐藏 banner 并写 snoozedUntil = now + 24h。
      await tester.tap(
        find.byKey(const ValueKey<String>('update-notice-later')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsNothing,
      );
      expect(
        settingsStore.settings.snoozedUntil,
        _fixedNow().add(const Duration(hours: 24)),
      );

      // 稍后未过期再检查结果也不再提醒。
      final BuildContext context = tester.element(find.byType(MaterialApp));
      final ProviderContainer container = ProviderScope.containerOf(
        context,
        listen: false,
      );
      await container
          .read(updateNoticeControllerProvider.notifier)
          .considerResult(_checkResult(_tagV1));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsNothing,
      );
    });

    testWidgets('「忽略」写 ignoredTag 并隐藏；「查看」跳转已注册更新页路由', (
      WidgetTester tester,
    ) async {
      final _MemorySettingsStore settingsStore = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.edge),
      );
      final _FakeReleaseSource releaseSource = _FakeReleaseSource(<String>[
        _tagV1,
        _tagV2,
      ]);
      await pumpShellApp(
        tester,
        isAndroid: true,
        settingsStore: settingsStore,
        releaseSource: releaseSource,
      );

      final BuildContext context = tester.element(find.byType(MaterialApp));
      final ProviderContainer container = ProviderScope.containerOf(
        context,
        listen: false,
      );
      final UpdateNoticeController noticeController = container.read(
        updateNoticeControllerProvider.notifier,
      );

      // 忽略 _tagV1（旧记录，忽略持久化不被稍后清除）。
      await noticeController.considerResult(_checkResult(_tagV1));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('update-notice-dismiss')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsNothing,
      );
      expect(settingsStore.settings.ignoredTag, _tagV1);
      expect(find.byType(AlertDialog), findsNothing);

      // 查看 _tagV2（publishedAt 更晚，selectLatest 选它）。
      await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('settings-update')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('settings-update')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('update-check-button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('发现新版本：$_tagV2'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('update-notice-view')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(UpdatePage), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('update-check-button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsNothing,
      );
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('非 Android 平台不自动显示 banner，设置入口与 Windows 更新页保持可用', (
      WidgetTester tester,
    ) async {
      final _MemorySettingsStore settingsStore = _MemorySettingsStore(
        const UpdateSettings(channel: UpdateChannel.stable),
      );
      final _FakeReleaseSource releaseSource = _FakeReleaseSource(<String>[
        _tagV1,
      ]);
      await pumpShellApp(
        tester,
        isAndroid: false,
        settingsStore: settingsStore,
        releaseSource: releaseSource,
      );

      final BuildContext context = tester.element(find.byType(MaterialApp));
      final ProviderContainer container = ProviderScope.containerOf(
        context,
        listen: false,
      );
      await container
          .read(updateNoticeControllerProvider.notifier)
          .considerResult(_checkResult(_tagV1));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsNothing,
      );

      // Windows 更新页手动检查入口与结果展示逻辑不变。
      await tester.tap(find.byKey(const ValueKey<String>('nav-settings')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('settings-update')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('settings-update')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('update-check-button')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('update-notice-banner')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('update-check-button')),
        findsOneWidget,
      );
    });
  });
}

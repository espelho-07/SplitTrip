import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/config/feature_flags.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/core/services/p2p_hardware_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/core/widgets/offline_mode_notice_dialog.dart';
import 'package:kith_app/core/widgets/offline_sync_choice_dialog.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/controllers/sync_controller.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/sync/peer_to_peer_guidance_sheet.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/core/design_system/motion.dart';

class _FakeLoopbackP2PService extends P2PSyncService {
  Completer<NearbyMeshSyncResult>? nextSyncCompleter;
  int syncCalls = 0;

  _FakeLoopbackP2PService(super.storage, super.syncService, {super.deviceId});

  @override
  Future<void> startGuidedDiscovery({
    required String targetTripId,
    Duration timeout = const Duration(seconds: 60),
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<NearbyMeshSyncResult> syncAllNearbyPeers({String? targetTripId}) async {
    syncCalls++;
    final res = nextSyncCompleter != null
        ? await nextSyncCompleter!.future
        : NearbyMeshSyncResult(
            success: true,
            totalPeersSynced: 1,
            operationsSent: 1,
            operationsReceived: 1,
            syncedPeerNames: ['Bob'],
            sharedTripIds: targetTripId != null ? [targetTripId] : const [],
          );
    for (final p in activePeers) {
      if (targetTripId == null || p.sharedTripIds.contains(targetTripId)) {
        registerPeerForTesting(
          p.copyWith(
            lastSyncedAt: DateTime.now(),
            lastSyncedChanges: res.operationsSent + res.operationsReceived,
            isSyncing: false,
            isAuthenticated: true,
          ),
        );
      }
    }
    return res;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel bleChannel = MethodChannel('com.nirniq.kith/ble_discovery');

  group('Smart Connectivity-Aware Sync Gate & Guided P2P Setup Suite', () {
    late LocalDatabaseService db;
    late LocalStorageService storage;
    late SyncService syncService;
    late P2PSyncService p2pService;
    late AppEventBus eventBus;
    late GuestUser alice;
    late Trip sampleTrip;
    late List<String> bleMethodCalls;
    late ApiClient activeApiClient;
    late ConnectivityService activeConnectivity;

    Future<void> seedEnvironment({
      required bool probeResult,
      Completer<bool>? controlledProbeCompleter,
      bool seedPendingOfflineExpense = false,
      void Function(http.Request req)? onCloudExpensePost,
    }) async {
      SharedPreferences.setMockInitialValues({});
      OfflineModeNoticeDialog.resetSessionForTesting();
      FeatureFlags.setInstance(null);
      ConnectivityService.setInstance(null);
      AppConfig.setFlavor(AppFlavor.main);

      bleMethodCalls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bleChannel, (MethodCall call) async {
        bleMethodCalls.add(call.method);
        switch (call.method) {
          case 'isSupported':
          case 'isEnabled':
          case 'hasPermissions':
          case 'startAdvertising':
          case 'startScanning':
          case 'stopAdvertising':
          case 'stopScanning':
          case 'stopAll':
            return true;
          default:
            return null;
        }
      });

      db = LocalDatabaseService.inMemory();
      storage = await LocalStorageService.init(dbService: db);
      final now = DateTime(2026, 11, 28, 12, 0);

      alice = GuestUser(
        id: 'usr_alice',
        kithId: 'KITH-ALIC-9001',
        displayName: 'Alice',
        recoveryKey: 'REC-ALICE',
        anonymousToken: 'tok_alice',
        createdAt: now,
      );
      await storage.saveUser(alice.toJson());
      await storage.saveDeviceId('dev_alice_phone');

      sampleTrip = Trip(
        id: 'trip_spiti_p2p',
        name: 'Spiti Roadtrip',
        emoji: '🚙',
        creatorId: alice.id,
        inviteCode: 'SPITI9',
        p2pTripSecret: 'aabbccddeeff00112233445566778899',
        members: [
          TripMember(
            id: 'mem_alice',
            userId: alice.id,
            displayName: 'Alice',
            role: 'creator',
            joinedAt: now,
          ),
          TripMember(
            id: 'mem_bob',
            userId: 'usr_bob',
            displayName: 'Bob',
            role: 'member',
            joinedAt: now,
          ),
        ],
        lifecycleState: TripLifecycle.active,
        createdAt: now,
        updatedAt: now,
      );
      await storage.saveTrips([sampleTrip.toJson()]);

      if (seedPendingOfflineExpense) {
        final exp = Expense(
          id: 'exp_local_toll',
          tripId: sampleTrip.id,
          title: 'Atal Tunnel Toll',
          amountInPaise: 50000,
          category: ExpenseCategory.transport,
          paidById: 'mem_alice',
          splits: const [
            ExpenseSplit(memberId: 'mem_alice', amountInPaise: 25000),
            ExpenseSplit(memberId: 'mem_bob', amountInPaise: 25000),
          ],
          createdAt: now,
          updatedAt: now,
        );
        await storage.saveExpenses(sampleTrip.id, [exp.toJson()]);
      }

      syncService = SyncService(storage);
      eventBus = AppEventBus();
      syncService.attachEventBus(eventBus);
      p2pService = P2PSyncService(storage, syncService, deviceId: 'dev_alice_phone');

      // Store closure reference cleanly via ApiClient created below
      activeApiClient = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/health')) {
            final reachable = controlledProbeCompleter != null
                ? await controlledProbeCompleter.future
                : probeResult;
            if (!reachable) throw const SocketException('Offline');
            return http.Response(jsonEncode({'status': 'ok'}), 200);
          }
          if (req.url.path == '/api/trips/${sampleTrip.id}/expenses' &&
              req.method == 'POST') {
            onCloudExpensePost?.call(req);
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(jsonEncode({'data': {'expense': body}}), 201);
          }
          if (req.url.path == '/api/trips/${sampleTrip.id}') {
            return http.Response(
              jsonEncode({
                'data': {
                  'trip': sampleTrip.toJson(),
                  'expenses': storage.getSavedExpenses(sampleTrip.id),
                },
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'data': {}}), 200);
        }),
      );

      activeConnectivity = ConnectivityService(
        apiClient: activeApiClient,
        syncService: syncService,
        onlineProbe: controlledProbeCompleter != null
            ? () => controlledProbeCompleter.future
            : () async => probeResult,
        initialOnline: probeResult,
        enableNativeNetworkEvents: false,
      );
      ConnectivityService.setInstance(activeConnectivity);

      if (seedPendingOfflineExpense) {
        final expJson = storage.getSavedExpenses(sampleTrip.id).first;
        await syncService.enqueueMutation(
          MutationType.addExpense,
          expJson,
          idempotencyKey: 'exp_local_toll',
        );
      }
    }

    Widget buildTripDetailApp({
      required P2PHardwareService hardwareService,
      required FeatureFlags flags,
      required AuthViewModel authVm,
      required HomeViewModel homeVm,
      required TripDetailViewModel tripDetailVm,
      required UserRepository userRepo,
      required TripRepository tripRepo,
      required ExpenseRepository expenseRepo,
    }) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<FeatureFlags>.value(value: flags),
          ChangeNotifierProvider<ConnectivityService>.value(
            value: activeConnectivity,
          ),
          Provider<LocalStorageService>.value(value: storage),
          Provider<SyncService>.value(value: syncService),
          Provider<ApiClient>.value(value: activeApiClient),
          Provider<P2PSyncService>.value(value: p2pService),
          Provider<P2PHardwareService>.value(value: hardwareService),
          Provider<NotificationService>.value(value: NotificationService(storage)),
          Provider<UserRepository>.value(value: userRepo),
          Provider<TripRepository>.value(value: tripRepo),
          Provider<ExpenseRepository>.value(value: expenseRepo),
          ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
          ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
          ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
          ChangeNotifierProvider<CurrencyViewModel>.value(
            value: CurrencyViewModel(storage: storage),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          home: TripDetailView(tripId: sampleTrip.id),
        ),
      );
    }

    Widget buildSyncControllerHost({
      required SyncController syncController,
      required P2PHardwareService hardwareService,
      required FeatureFlags flags,
      required AuthViewModel authVm,
      required HomeViewModel homeVm,
      required TripDetailViewModel tripDetailVm,
      required UserRepository userRepo,
      required TripRepository tripRepo,
      required ExpenseRepository expenseRepo,
    }) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<FeatureFlags>.value(value: flags),
          ChangeNotifierProvider<ConnectivityService>.value(
            value: activeConnectivity,
          ),
          ChangeNotifierProvider<SyncController>.value(value: syncController),
          Provider<LocalStorageService>.value(value: storage),
          Provider<SyncService>.value(value: syncService),
          Provider<ApiClient>.value(value: activeApiClient),
          Provider<P2PSyncService>.value(value: p2pService),
          Provider<P2PHardwareService>.value(value: hardwareService),
          Provider<NotificationService>.value(value: NotificationService(storage)),
          Provider<UserRepository>.value(value: userRepo),
          Provider<TripRepository>.value(value: tripRepo),
          Provider<ExpenseRepository>.value(value: expenseRepo),
          ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
          ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
          ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
          ChangeNotifierProvider<CurrencyViewModel>.value(
            value: CurrencyViewModel(storage: storage),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          home: Scaffold(
            body: Consumer<SyncController>(
              builder: (ctx, ctrl, _) => Center(
                child: ElevatedButton(
                  key: const ValueKey('trip_sync_now_btn'),
                  onPressed: () => ctrl.handleSyncNowTap(
                    ctx,
                    trip: sampleTrip,
                    syncService: syncService,
                    p2pService: p2pService,
                    connectivityService: activeConnectivity,
                    apiClient: activeApiClient,
                    hardwareService: hardwareService,
                  ),
                  child: ctrl.isProbingOrSyncing
                      ? const KithBouncingDotsLoader()
                      : const Text('Sync Now'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bleChannel, null);
      OfflineModeNoticeDialog.resetSessionForTesting();
    });

    testWidgets(
      '1. Tapping "Sync Now" when online shows bouncing loader, syncs directly to cloud, shows toast, and never prompts P2P',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final probeCompleter = Completer<bool>();
        int cloudUploads = 0;

        await seedEnvironment(
          probeResult: true,
          controlledProbeCompleter: probeCompleter,
          seedPendingOfflineExpense: true,
          onCloudExpensePost: (_) => cloudUploads++,
        );

        final flags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
        final authService = AuthService(storage: storage, apiClient: activeApiClient);
        final userRepo = UserRepository(authService: authService);
        final authVm = AuthViewModel(userRepo: userRepo);
        await authVm.initSession();
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: activeApiClient,
          featureFlags: flags,
          connectivityService: activeConnectivity,
        );
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: activeApiClient,
          featureFlags: flags,
          connectivityService: activeConnectivity,
        );
        final homeVm = HomeViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
        );
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
          featureFlags: flags,
          connectivityService: activeConnectivity,
          enablePeriodicHeartbeat: false,
        );
        await tripDetailVm.loadTrip(sampleTrip.id, alice.id);

        try {
          final syncController = SyncController();
          await tester.pumpWidget(
            buildSyncControllerHost(
              syncController: syncController,
              hardwareService: P2PHardwareService(),
              flags: flags,
              authVm: authVm,
              homeVm: homeVm,
              tripDetailVm: tripDetailVm,
              userRepo: userRepo,
              tripRepo: tripRepo,
              expenseRepo: expenseRepo,
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Sync Now'), findsOneWidget);

          // Tap "Sync Now" -> inline 3-dot bouncing loader activates during probe
          await tester.tap(find.byKey(const ValueKey('trip_sync_now_btn')));
          await tester.pump();
          expect(find.byType(KithBouncingDotsLoader), findsOneWidget);

          // Probe succeeds -> Branch A flushes outbox to cloud & shows toast
          probeCompleter.complete(true);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(cloudUploads, 1);
          expect(syncService.pendingMutationCount, 0);
          expect(find.text('Synced with cloud'), findsOneWidget);
          expect(find.text(OfflineSyncChoiceDialog.defaultTitle), findsNothing);
          expect(find.text('Nearby Peer-to-Peer Sync'), findsNothing);

          // Drain toast 3s auto-dismiss timer cleanly
          await tester.pump(const Duration(seconds: 4));
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          tripDetailVm.stopHeartbeat();
          tripDetailVm.dispose();
          homeVm.dispose();
          authVm.dispose();
          await tester.runAsync(() => p2pService.stop());
          syncService.dispose();
          activeConnectivity.dispose();
          eventBus.dispose();
          db.dispose();
        }
      },
    );

    testWidgets(
      '2. Standalone "Peer-to-Peer Sync" menu option is strictly hidden when online and shown when offline',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await seedEnvironment(probeResult: true);
        final flags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
        final authService = AuthService(storage: storage, apiClient: activeApiClient);
        final userRepo = UserRepository(authService: authService);
        final authVm = AuthViewModel(userRepo: userRepo);
        await authVm.initSession();
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: activeApiClient,
          featureFlags: flags,
          connectivityService: activeConnectivity,
        );
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: activeApiClient,
          featureFlags: flags,
          connectivityService: activeConnectivity,
        );
        final homeVm = HomeViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
        );
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
          featureFlags: flags,
          connectivityService: activeConnectivity,
          enablePeriodicHeartbeat: false,
        );
        await tripDetailVm.loadTrip(sampleTrip.id, alice.id);

        try {
          await tester.pumpWidget(
            buildTripDetailApp(
              hardwareService: P2PHardwareService(),
              flags: flags,
              authVm: authVm,
              homeVm: homeVm,
              tripDetailVm: tripDetailVm,
              userRepo: userRepo,
              tripRepo: tripRepo,
              expenseRepo: expenseRepo,
            ),
          );
          await tester.pumpAndSettle();

          // Online -> open overflow menu -> 'Sync Trip (Cloud & Nearby)' & 'Add Virtual Member' shown; legacy 'Peer-to-Peer Sync' hidden
          await tester.tap(find.byIcon(Icons.more_vert_rounded));
          await tester.pumpAndSettle();
          expect(find.text('Add Virtual Member'), findsOneWidget);
          expect(find.text('Sync Trip (Cloud & Nearby)'), findsOneWidget);
          expect(find.text('Peer-to-Peer Sync'), findsNothing);

          // Dismiss menu
          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();

          // Drop offline -> open overflow menu -> 'Sync Trip (Cloud & Nearby)' remains unified without duplicate legacy item
          activeConnectivity.reportConnectivity(false);
          syncService.handleConnectivityChange(false);
          await tester.pumpAndSettle();

          await tester.tap(find.byIcon(Icons.more_vert_rounded));
          await tester.pumpAndSettle();
          expect(find.text('Sync Trip (Cloud & Nearby)'), findsOneWidget);
          expect(find.text('Peer-to-Peer Sync'), findsNothing);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          tripDetailVm.stopHeartbeat();
          tripDetailVm.dispose();
          homeVm.dispose();
          authVm.dispose();
          await tester.runAsync(() => p2pService.stop());
          syncService.dispose();
          activeConnectivity.dispose();
          eventBus.dispose();
          db.dispose();
        }
      },
    );

    testWidgets(
      '3. Offline "Sync Now" shows OfflineSyncChoiceDialog, Keep Saved Locally keeps outbox safe, and Continue with P2P opens PeerToPeerGuidanceSheet',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await seedEnvironment(
          probeResult: false,
          seedPendingOfflineExpense: true,
        );

        var hwStatus = const P2PHardwareStatus(
          bluetoothSupported: true,
          bluetoothEnabled: false,
          hasBluetoothPermissions: false,
          locationEnabled: false,
          hasLocationPermission: false,
          wifiOrHotspotConnected: false,
        );
        int permissionRequests = 0;
        int btSettingsOpens = 0;
        int locSettingsOpens = 0;
        int wifiSettingsOpens = 0;

        final hwService = P2PHardwareService(
          checkStatusOverride: () async => hwStatus,
          requestPermissionsOverride: () async {
            permissionRequests++;
            hwStatus = hwStatus.copyWith(
              bluetoothEnabled: true,
              hasBluetoothPermissions: true,
              locationEnabled: true,
              hasLocationPermission: true,
            );
          },
          openBluetoothSettingsOverride: () async {
            btSettingsOpens++;
          },
          openLocationSettingsOverride: () async {
            locSettingsOpens++;
          },
          openWifiSettingsOverride: () async {
            wifiSettingsOpens++;
            hwStatus = hwStatus.copyWith(wifiOrHotspotConnected: true);
          },
        );

        final flags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
        final authService = AuthService(storage: storage, apiClient: activeApiClient);
        final userRepo = UserRepository(authService: authService);
        final authVm = AuthViewModel(userRepo: userRepo);
        await authVm.initSession();
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: activeApiClient,
          featureFlags: flags,
          connectivityService: activeConnectivity,
        );
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: activeApiClient,
          featureFlags: flags,
          connectivityService: activeConnectivity,
        );
        final homeVm = HomeViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
        );
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
          featureFlags: flags,
          connectivityService: activeConnectivity,
          enablePeriodicHeartbeat: false,
        );
        await tripDetailVm.loadTrip(sampleTrip.id, alice.id);

        try {
          final syncController = SyncController();
          await tester.pumpWidget(
            buildSyncControllerHost(
              syncController: syncController,
              hardwareService: hwService,
              flags: flags,
              authVm: authVm,
              homeVm: homeVm,
              tripDetailVm: tripDetailVm,
              userRepo: userRepo,
              tripRepo: tripRepo,
              expenseRepo: expenseRepo,
            ),
          );
          await tester.pumpAndSettle();

          // Tap "Sync Now" while offline -> OfflineSyncChoiceDialog appears
          await tester.tap(find.byKey(const ValueKey('trip_sync_now_btn')));
          await tester.pumpAndSettle();

          expect(find.text(OfflineSyncChoiceDialog.defaultTitle), findsOneWidget);
          expect(find.text(OfflineSyncChoiceDialog.defaultBody), findsOneWidget);
          expect(find.text(OfflineSyncChoiceDialog.continueLabel), findsOneWidget);
          expect(find.text(OfflineSyncChoiceDialog.keepLocalLabel), findsOneWidget);

          // Secondary action keeps saved locally and closes dialog
          await tester.tap(find.text(OfflineSyncChoiceDialog.keepLocalLabel));
          await tester.pumpAndSettle();
          expect(find.text(OfflineSyncChoiceDialog.defaultTitle), findsNothing);
          expect(syncService.pendingMutationCount, 1);

          // Tap "Sync Now" -> "Continue with Peer-to-Peer" -> PeerToPeerGuidanceSheet opens
          await tester.tap(find.byKey(const ValueKey('trip_sync_now_btn')));
          await tester.pumpAndSettle();
          await tester.tap(find.text(OfflineSyncChoiceDialog.continueLabel));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          // Verify header, radar scanning message, and all 3 checklist steps
          expect(find.byType(PeerToPeerGuidanceSheet), findsOneWidget);
          expect(find.text('Nearby Peer-to-Peer Sync'), findsOneWidget);
          expect(find.text('Scanning for nearby trip mates...'), findsOneWidget);
          expect(find.text('Turn on Bluetooth & Location'), findsOneWidget);
          expect(find.text('Connect to the Same Wi-Fi or Mobile Hotspot'), findsOneWidget);
          expect(find.text('Keep Kith Open Within 10 Meters'), findsOneWidget);

          // Hardware initial OFF state pills & action buttons
          expect(find.text('Bluetooth Off'), findsOneWidget);
          expect(find.text('Location Off'), findsOneWidget);
          expect(find.text('Not on Wi-Fi/Hotspot'), findsOneWidget);
          expect(find.text('Open Wi-Fi Settings'), findsOneWidget);

          // Verify BleDiscoveryService auto-started advertising + scanning
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump();
          expect(bleMethodCalls, contains('startAdvertising'));
          expect(bleMethodCalls, contains('startScanning'));

          // Tap "Enable" for Bluetooth -> requests permissions & flips pills to Ready
          await tester.tap(find.byKey(const ValueKey('p2p_enable_bluetooth_btn')));
          await tester.pump(const Duration(milliseconds: 100));
          expect(permissionRequests, 1);
          expect(btSettingsOpens, 0);
          expect(locSettingsOpens, 0);
          expect(find.text('Bluetooth Ready'), findsOneWidget);
          expect(find.text('Location Ready'), findsOneWidget);

          // Tap "Open Wi-Fi Settings" -> updates to Connected
          await tester.tap(find.byKey(const ValueKey('p2p_open_wifi_settings_btn')));
          await tester.pump(const Duration(milliseconds: 100));
          expect(wifiSettingsOpens, 1);
          expect(find.text('Connected to Local Wi-Fi/Hotspot'), findsOneWidget);

          // Simulate peer discovery -> radar headline & live peer card update
          p2pService.registerBleDiscoveredPeer(
            deviceId: 'dev_bob_phone',
            displayName: 'Bob',
            userId: 'usr_bob',
            sharedTripIds: {sampleTrip.id},
            sharedTripNames: [sampleTrip.name],
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.text('Found 1 trip mate nearby!'), findsOneWidget);
          expect(find.text('Bob'), findsWidgets);
          expect(find.text('Connecting...'), findsOneWidget);

          // Close guidance sheet (when background mesh wasn't previously started) -> stops BLE cleanly!
          Navigator.of(tester.element(find.byType(PeerToPeerGuidanceSheet))).pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(bleMethodCalls, contains('stopAll'));
          expect(p2pService.isStarted, isFalse);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          tripDetailVm.stopHeartbeat();
          tripDetailVm.dispose();
          homeVm.dispose();
          authVm.dispose();
          await tester.runAsync(() => p2pService.stop());
          syncService.dispose();
          activeConnectivity.dispose();
          eventBus.dispose();
          db.dispose();
        }
      },
    );

    testWidgets(
      '4. PeerToPeerGuidanceSheet preserves background mesh when explicitly active on close',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await seedEnvironment(probeResult: false);
        await tester.runAsync(() => p2pService.start(targetTripId: sampleTrip.id));
        bleMethodCalls.clear();

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: PeerToPeerGuidanceSheet(
                  trip: sampleTrip,
                  syncService: syncService,
                  p2pService: p2pService,
                  isBackgroundMeshActive: true,
                  hardwareService: P2PHardwareService(
                    checkStatusOverride: () async => const P2PHardwareStatus(
                      bluetoothSupported: true,
                      bluetoothEnabled: true,
                      hasBluetoothPermissions: true,
                      locationEnabled: true,
                      hasLocationPermission: true,
                      wifiOrHotspotConnected: true,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));

          // Remove sheet -> background mesh stays started, stopAll not triggered on dispose
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          expect(p2pService.isStarted, isTrue);
          expect(bleMethodCalls, isNot(contains('stopAll')));
        } finally {
          await tester.runAsync(() => p2pService.stop());
          syncService.dispose();
          activeConnectivity.dispose();
          eventBus.dispose();
          db.dispose();
        }
      },
    );

    test(
      '5. ConnectivityService.probeServerReachability enforces fast 2s timeout on hung network probes',
      () async {
        await seedEnvironment(probeResult: false);
        final hungProbeConn = ConnectivityService(
          syncService: syncService,
          onlineProbe: () async {
            await Future<void>.delayed(const Duration(seconds: 5));
            return true;
          },
          enableNativeNetworkEvents: false,
        );
        final reachable = await hungProbeConn.probeServerReachability(
          timeout: const Duration(milliseconds: 80),
        );
        expect(reachable, isFalse);
        expect(hungProbeConn.isOnline, isFalse);

        hungProbeConn.dispose();
        await p2pService.stop();
        syncService.dispose();
        activeConnectivity.dispose();
        eventBus.dispose();
        db.dispose();
      },
    );

    testWidgets(
      '6. PeerToPeerGuidanceSheet Start Nearby Sync exchanges pending expenses and transitions peer to Up to date & button to Done',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await seedEnvironment(
          probeResult: false,
          seedPendingOfflineExpense: true,
        );

        final fakeP2p = _FakeLoopbackP2PService(
          storage,
          syncService,
          deviceId: 'dev_alice_phone',
        );
        final syncCompleter = Completer<NearbyMeshSyncResult>();
        fakeP2p.nextSyncCompleter = syncCompleter;

        fakeP2p.registerPeerForTesting(
          NearbyPeer(
            deviceId: 'dev_bob_phone',
            displayName: 'Bob',
            userId: 'usr_bob',
            address: InternetAddress.loopbackIPv4,
            port: 45454,
            sharedTripIds: {sampleTrip.id},
            pairingCode: '123456',
            lastSeenAt: DateTime.now(),
            transport: 'wifi_mesh',
          ),
        );

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: PeerToPeerGuidanceSheet(
                  trip: sampleTrip,
                  syncService: syncService,
                  p2pService: fakeP2p,
                  isBackgroundMeshActive: false,
                  hardwareService: P2PHardwareService(
                    checkStatusOverride: () async => const P2PHardwareStatus(
                      bluetoothSupported: true,
                      bluetoothEnabled: true,
                      hasBluetoothPermissions: true,
                      locationEnabled: true,
                      hasLocationPermission: true,
                      wifiOrHotspotConnected: true,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));

          expect(find.text('Start Nearby Sync'), findsOneWidget);
          expect(find.text('Found 1 trip mate nearby!'), findsOneWidget);
          expect(find.text('Connecting...'), findsOneWidget);

          await tester.tap(find.text('Start Nearby Sync'));
          await tester.pump();
          expect(fakeP2p.syncCalls, 1);
          expect(find.text('Exchanging 1 expense...'), findsOneWidget);

          syncCompleter.complete(
            NearbyMeshSyncResult(
              success: true,
              totalPeersSynced: 1,
              operationsSent: 1,
              operationsReceived: 1,
              syncedPeerNames: ['Bob'],
              sharedTripIds: [sampleTrip.id],
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.text('Up to date ✓'), findsOneWidget);
          expect(find.text('Done'), findsOneWidget);
          expect(find.text('Synced 2 expenses seamlessly'), findsOneWidget);

          await tester.pump(const Duration(seconds: 4));
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          await fakeP2p.stop();
          await tester.runAsync(() => p2pService.stop());
          syncService.dispose();
          activeConnectivity.dispose();
          eventBus.dispose();
          db.dispose();
        }
      },
    );
  });
}

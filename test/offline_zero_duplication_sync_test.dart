import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/config/feature_flags.dart';
import 'package:kith_app/core/services/background_sync_worker.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/core/widgets/offline_mode_notice_dialog.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/engine/expense_merge.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_partial_payment.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/add_expense_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/add_expense/add_expense_view.dart';
import 'package:kith_app/presentation/views/cloud/cloud_sync_sheet.dart';
import 'package:kith_app/presentation/views/sync/offline_synchronization_sheet.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_sync_sheet.dart';
import 'package:kith_app/presentation/widgets/offline/offline_status_banner.dart';
import 'package:kith_app/presentation/widgets/progress/global_sync_status_bar.dart';

class _IsolatedPrefs extends Fake implements SharedPreferences {
  final Map<String, Object> _store = {};

  @override
  String? getString(String key) => _store[key] as String?;

  @override
  Future<bool> setString(String key, String value) async {
    _store[key] = value;
    return true;
  }

  @override
  List<String>? getStringList(String key) {
    final val = _store[key];
    return val is List<String> ? List<String>.from(val) : null;
  }

  @override
  Future<bool> setStringList(String key, List<String> value) async {
    _store[key] = List<String>.from(value);
    return true;
  }

  @override
  bool? getBool(String key) => _store[key] as bool?;

  @override
  Future<bool> setBool(String key, bool value) async {
    _store[key] = value;
    return true;
  }

  @override
  int? getInt(String key) => _store[key] as int?;

  @override
  Future<bool> setInt(String key, int value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    _store.remove(key);
    return true;
  }

  @override
  bool containsKey(String key) => _store.containsKey(key);

  @override
  Set<String> getKeys() => _store.keys.toSet();

  @override
  Future<bool> clear() async {
    _store.clear();
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OfflineModeNoticeDialog.resetSessionForTesting();
    FeatureFlags.setInstance(null);
    ConnectivityService.setInstance(null);
    AppConfig.setFlavor(AppFlavor.main);
  });

  group('Zero-Duplication Outbox & Autonomous 5-Trigger Sync Suite', () {
    test('1. Deterministic clientMutationId, PENDING -> IN_FLIGHT -> ACKED state machine & 3x replay zero duplication', () async {
      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);
      final flags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      expect(flags.enableOfflineMutations, isTrue);
      expect(flags.enableBleMeshSync, isTrue);

      await storage.saveUser({
        'id': 'usr_alice',
        'displayName': 'Alice',
        'kithId': 'KITH-ALICE-0001',
        'anonymousToken': 'tok_alice',
        'recoveryKey': 'REC-ALICE',
      });
      await storage.saveDeviceId('dev_alice');

      final now = DateTime.now();
      final trip = Trip(
        id: 'trip_ladakh',
        name: 'Ladakh Expedition',
        creatorId: 'usr_alice',
        inviteCode: 'LDK99',
        p2pTripSecret: 'deadbeef0102030405060708090a0b0c',
        createdAt: now,
        updatedAt: now,
        members: [
          TripMember(id: 'mbr_alice', userId: 'usr_alice', displayName: 'Alice', joinedAt: now),
          TripMember(id: 'mbr_bob', userId: 'usr_bob', displayName: 'Bob', joinedAt: now),
        ],
      );
      await storage.saveTrips([trip.toJson()]);

      final syncService = SyncService(storage);
      final eventBus = AppEventBus();
      syncService.attachEventBus(eventBus);

      // Stateful simulated cloud server enforcing `processed_mutations`
      final cloudProcessedIds = <String>{};
      final cloudExpenses = <String, Map<String, dynamic>>{};
      final List<String> transitionsObserved = [];
      int postAttempts = 0;
      bool simulateNetworkDown = true;

      final apiClient = ApiClient(
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/health')) {
            if (simulateNetworkDown) throw const SocketException('Offline');
            return http.Response(jsonEncode({'status': 'ok'}), 200);
          }
          if (request.url.path == '/api/trips/trip_ladakh/expenses' &&
              request.method == 'POST') {
            postAttempts++;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final clientMutId = body['clientMutationId']?.toString() ?? '';

            // Inspect DB while request is in flight: must be IN_FLIGHT and still present
            final inFlightRows = db.getOutboxMutations();
            if (inFlightRows.isNotEmpty) {
              transitionsObserved.add(inFlightRows.first['outboxStatus']?.toString() ?? '');
            }

            if (simulateNetworkDown) {
              throw const SocketException('Connection dropped mid-sync');
            }

            if (cloudProcessedIds.contains(clientMutId)) {
              return http.Response(
                jsonEncode({
                  'data': {
                    'expense': cloudExpenses[body['id']],
                    'idempotentReplay': true,
                  },
                }),
                200,
              );
            }

            cloudProcessedIds.add(clientMutId);
            cloudExpenses[body['id'] as String] = body;
            return http.Response(
              jsonEncode({'data': {'expense': body}}),
              201,
            );
          }
          return http.Response(jsonEncode({'data': {}}), 200);
        }),
      );

      final connectivity = ConnectivityService(
        apiClient: apiClient,
        syncService: syncService,
        overrideOnlineForTesting: false,
        enableNativeNetworkEvents: false,
      );
      syncService.attachConnectivityService(connectivity, apiClient: apiClient);

      final expenseRepo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: eventBus,
        featureFlags: flags,
        connectivityService: connectivity,
      );

      final expense = Expense(
        id: 'exp_offline_hotel',
        tripId: trip.id,
        title: 'Leh Guest House',
        amountInPaise: 400000,
        category: ExpenseCategory.stay,
        paidById: 'mbr_alice',
        splits: const [
          ExpenseSplit(memberId: 'mbr_alice', amountInPaise: 200000),
          ExpenseSplit(memberId: 'mbr_bob', amountInPaise: 200000),
        ],
        createdAt: now,
        updatedAt: now,
      );

      // Write offline -> commits to SQLite immediately and attempts flush (fails cleanly -> stays PENDING)
      await expenseRepo.addExpense(expense);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final outboxAfterOfflineFail = db.getOutboxMutations();
      expect(outboxAfterOfflineFail.length, 1);
      final mut = SyncMutation.fromJson(outboxAfterOfflineFail.first);
      expect(mut.clientMutationId, matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(mut.outboxStatus, OutboxStatus.pending);
      expect(transitionsObserved, contains('IN_FLIGHT'));

      // Restore connectivity (Trigger 2 autonomous flush) + execute 3x concurrent/sequential replays
      postAttempts = 0;
      simulateNetworkDown = false;
      connectivity.setOnlineForTesting(true);
      await Future.wait([
        syncService.flushQueue(apiClient, force: true),
        syncService.flushQueue(apiClient, force: true),
        syncService.flushQueue(apiClient, force: true),
      ]);

      // Outbox must now be empty (ACKED & pruned), `processed_mutations` must record clientMutationId
      expect(db.getOutboxMutations(), isEmpty);
      expect(storage.isClientMutationProcessed(mut.clientMutationId), isTrue);
      expect(cloudExpenses.length, 1);
      expect(postAttempts, 1, reason: 'Processed clientMutationId must prevent duplicate uploads');

      // Re-enqueue attempt with identical clientMutationId must be ignored
      await syncService.enqueueMutation(
        MutationType.addExpense,
        expense.toJson(),
        clientMutationId: mut.clientMutationId,
      );
      expect(db.getOutboxMutations(), isEmpty);

      // Verify MoneyEngine integer paise balance
      final summary = BalanceEngine.calculateBalances(
        members: trip.members,
        expenses: [expense],
        currentUserId: 'usr_alice',
      );
      expect(summary.memberNetBalances['mbr_alice'], 200000);
      expect(summary.memberNetBalances['mbr_bob'], -200000);

      // Crash recovery check: stale IN_FLIGHT SQLite row recovers to PENDING when reopened
      final tempDir = Directory.systemTemp.createTempSync('kith_crash_recover_');
      try {
        final dbPath = '${tempDir.path}/recover.db';
        LocalDatabaseService.resetStaticInstance();
        final crashedDb = await LocalDatabaseService.init(customPath: dbPath);
        crashedDb.commitAtomicMutationBatch(updatedOutbox: [
          SyncMutation(
            id: 'mut_crash_1',
            clientMutationId: 'hash_crash_1',
            type: MutationType.addExpense,
            payload: {'id': 'exp_c1', 'tripId': 't1'},
            createdAt: now,
            outboxStatus: OutboxStatus.inFlight,
            syncState: SyncState.serverPending,
          ).toJson(),
        ]);
        crashedDb.dispose();

        LocalDatabaseService.resetStaticInstance();
        final reopenedDb = await LocalDatabaseService.init(customPath: dbPath);
        final rows = reopenedDb.getOutboxMutations();
        expect(rows.length, 1);
        expect(
          OutboxStatus.parse((rows.first['outboxStatus'] ?? rows.first['status']).toString()),
          OutboxStatus.pending,
        );
        reopenedDb.dispose();
      } finally {
        LocalDatabaseService.resetStaticInstance();
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      }

      eventBus.dispose();
      connectivity.dispose();
      syncService.dispose();
      db.dispose();
    });

    test('2. P2P -> Cloud Triangle Sync: Device A offline -> P2P to B (with needsCloudUpload + tombstones + ExpenseMerge) -> Both Flush with 0 Dupes', () async {
      // Two isolated SQLite + SharedPreferences devices
      // Two completely isolated SQLite + SharedPreferences devices
      final prefsA = _IsolatedPrefs();
      final dbA = LocalDatabaseService.inMemory();
      await dbA.migrateFromSharedPreferences(prefsA);
      final storageA = LocalStorageService(prefsA, databaseService: dbA);
      await storageA.saveDeviceId('dev_alice_phone');
      await storageA.saveUser({
        'id': 'usr_alice',
        'displayName': 'Alice',
        'kithId': 'KITH-AAAA-1111',
        'anonymousToken': 'tok_alice',
      });

      final prefsB = _IsolatedPrefs();
      final dbB = LocalDatabaseService.inMemory();
      await dbB.migrateFromSharedPreferences(prefsB);
      final storageB = LocalStorageService(prefsB, databaseService: dbB);
      await storageB.saveDeviceId('dev_bob_phone');
      await storageB.saveUser({
        'id': 'usr_bob',
        'displayName': 'Bob',
        'kithId': 'KITH-BBBB-2222',
        'anonymousToken': 'tok_bob',
      });

      final now = DateTime.now();
      final trip = Trip(
        id: 'trip_goa_mesh',
        name: 'Goa Mesh',
        creatorId: 'usr_alice',
        inviteCode: 'GOAMESH',
        p2pTripSecret: 'aabbccddeeff00112233445566778899',
        createdAt: now,
        updatedAt: now,
        members: [
          TripMember(id: 'mbr_alice', userId: 'usr_alice', displayName: 'Alice', joinedAt: now),
          TripMember(id: 'mbr_bob', userId: 'usr_bob', displayName: 'Bob', joinedAt: now),
        ],
      );
      await storageA.saveTrips([trip.toJson()]);
      await storageB.saveTrips([trip.toJson()]);

      // Pre-seed an expense on both A & B that A later deletes offline (tombstone test)
      final obsoleteExp = Expense(
        id: 'exp_obsolete',
        tripId: trip.id,
        title: 'Canceled Ferry',
        amountInPaise: 100000,
        category: ExpenseCategory.transport,
        paidById: 'mbr_alice',
        splits: const [
          ExpenseSplit(memberId: 'mbr_alice', amountInPaise: 50000),
          ExpenseSplit(memberId: 'mbr_bob', amountInPaise: 50000),
        ],
        createdAt: now.subtract(const Duration(hours: 1)),
        updatedAt: now.subtract(const Duration(hours: 1)),
      );
      await storageA.saveExpenses(trip.id, [obsoleteExp.toJson()]);
      await storageB.saveExpenses(trip.id, [obsoleteExp.toJson()]);

      // Stateful simulated Cloud Backend shared between A and B
      final serverProcessed = <String>{};
      final serverExpenses = <String, Map<String, dynamic>>{};
      int serverUniqueInsertCount = 0;

      ApiClient makeCloudClient() => ApiClient(
            httpClient: MockClient((req) async {
              if (req.url.path == '/api/trips/${trip.id}/expenses' && req.method == 'POST') {
                final body = jsonDecode(req.body) as Map<String, dynamic>;
                final cid = body['clientMutationId']?.toString() ?? '';
                if (serverProcessed.contains(cid)) {
                  return http.Response(
                    jsonEncode({'data': {'expense': serverExpenses[body['id']], 'idempotentReplay': true}}),
                    200,
                  );
                }
                serverProcessed.add(cid);
                serverExpenses[body['id'] as String] = body;
                serverUniqueInsertCount++;
                return http.Response(jsonEncode({'data': {'expense': body}}), 201);
              }
              return http.Response(jsonEncode({'data': {'success': true}}), 200);
            }),
          );

      final syncA = SyncService(storageA);
      final syncB = SyncService(storageB);
      final p2pA = P2PSyncService(storageA, syncA, deviceId: 'dev_alice_phone');
      final p2pB = P2PSyncService(storageB, syncB, deviceId: 'dev_bob_phone');

      // Device A offline writes: create Hotel Advance + delete obsolete Ferry
      final offlineCloudA = ApiClient(httpClient: MockClient((_) async => throw const SocketException('Offline')));
      final offlineConnA = ConnectivityService(apiClient: offlineCloudA, syncService: syncA, overrideOnlineForTesting: false, enableNativeNetworkEvents: false);
      final repoA = ExpenseRepository(
        storage: storageA,
        syncService: syncA,
        apiClient: offlineCloudA,
        featureFlags: FeatureFlags(flavor: AppFlavor.main, storage: storageA),
        connectivityService: offlineConnA,
      );

      final hotelExp = Expense(
        id: 'exp_goa_villa',
        tripId: trip.id,
        title: 'Anjuna Villa Deposit',
        amountInPaise: 1000000,
        category: ExpenseCategory.stay,
        paidById: 'mbr_alice',
        splits: const [
          ExpenseSplit(memberId: 'mbr_alice', amountInPaise: 500000),
          ExpenseSplit(memberId: 'mbr_bob', amountInPaise: 500000),
        ],
        createdAt: now,
        updatedAt: now,
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 350000,
        remainingAmountInPaise: 650000,
        paymentStatus: ExpensePaymentStatus.partiallyPaid,
        partialPayments: [
          ExpensePartialPayment(
            id: 'epp_1',
            expenseId: 'exp_goa_villa',
            tripId: trip.id,
            paidByMemberId: 'mbr_alice',
            amountInPaise: 350000,
            paidAt: now,
            createdAt: now,
          ),
        ],
      );

      await repoA.addExpense(hotelExp);
      await repoA.deleteExpense(tripId: trip.id, expenseId: obsoleteExp.id);

      // Start loopback HTTP servers for P2P mesh exchange (bypass TestWidgetsFlutterBinding HttpOverrides)
      final prevHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        await p2pA.start();
        await p2pB.start();
        final portB = p2pB.serverPort!;

        final peerB = NearbyPeer(
          deviceId: p2pB.deviceId,
          displayName: 'Bob',
          userId: 'usr_bob',
          address: InternetAddress.loopbackIPv4,
          port: portB,
          sharedTripIds: {trip.id},
          pairingCode: '123456',
          lastSeenAt: DateTime.now(),
          transport: 'wifi_mesh',
        );

        final p2pRes = await p2pA.syncWithPeer(peerB, targetTripId: trip.id);
        expect(p2pRes.success, isTrue);

        // Verify Device B now has Anjuna Villa with needs_cloud_upload = true, AND obsoleteExp is deleted/tombstoned!
        final expensesOnB = storageB.getSavedExpenses(trip.id);
        expect(expensesOnB.length, 1);
        expect(expensesOnB.first['id'], 'exp_goa_villa');
        expect(expensesOnB.first['needsCloudUpload'], isTrue);
        expect(storageB.isExpenseTombstoned(trip.id, obsoleteExp.id), isTrue);

        // Test ExpenseMerge.mergeExpenses conflict-free merge (A edits title, B records installment)
        final localVariant = Expense.fromJson(expensesOnB.first).copyWith(title: 'Anjuna Sea Villa');
        final remoteVariant = Expense.fromJson(expensesOnB.first).copyWith(
          partialPayments: [
            ...hotelExp.partialPayments,
            ExpensePartialPayment(
              id: 'epp_2',
              expenseId: 'exp_goa_villa',
              tripId: trip.id,
              paidByMemberId: 'mbr_bob',
              amountInPaise: 250000,
              paidAt: now.add(const Duration(minutes: 5)),
              createdAt: now.add(const Duration(minutes: 5)),
            ),
          ],
          paidAmountInPaise: 600000,
          remainingAmountInPaise: 400000,
        );
        final merged = ExpenseMerge.mergeExpenses(
          local: localVariant,
          remote: remoteVariant,
          base: hotelExp,
        );
        expect(merged.title, 'Anjuna Sea Villa');
        expect(merged.partialPayments.length, 2);
        expect(merged.paidAmountInPaise, 600000);

        // Now BOTH Device B AND Device A regain internet and flush to Cloud -> Zero duplicates!
        final onlineClientB = makeCloudClient();
        final onlineClientA = makeCloudClient();
        await syncB.flushQueue(onlineClientB, force: true);
        await syncA.flushQueue(onlineClientA, force: true);

        expect(serverExpenses.length, 1);
        expect(serverUniqueInsertCount, 1, reason: 'B uploading before A must cause 0 duplicates when A subsequently flushes');
        expect(dbB.getOutboxMutations(), isEmpty);
        expect(dbA.getOutboxMutations(), isEmpty);
      } finally {
        await p2pA.stop();
        await p2pB.stop();
        HttpOverrides.global = prevHttpOverrides;
        syncA.dispose();
        syncB.dispose();
        dbA.dispose();
        dbB.dispose();
      }
    });

    group('3. Offline UX & Autonomous Sync Checks', () {
      Future<void> withUxHarness(
        WidgetTester tester,
        Future<void> Function({
          required LocalDatabaseService db,
          required LocalStorageService storage,
          required FeatureFlags flags,
          required SyncService syncService,
          required P2PSyncService p2pService,
          required ApiClient offlineApi,
          required ConnectivityService connectivity,
          required ExpenseRepository expenseRepo,
          required Trip trip,
          required Widget Function(Widget child) wrap,
        }) body,
      ) async {
        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);
        await storage.saveUser({
          'id': 'usr_alice',
          'displayName': 'Alice',
          'kithId': 'KITH-ALIC-E111',
          'anonymousToken': 'tok_alice',
        });
        final now = DateTime.now();
        final trip = Trip(
          id: 'trip_ux',
          name: 'Offline UX Trip',
          creatorId: 'usr_alice',
          inviteCode: 'UX123',
          createdAt: now,
          updatedAt: now,
          members: [
            TripMember(id: 'mbr_alice', userId: 'usr_alice', displayName: 'Alice', joinedAt: now),
            TripMember(id: 'mbr_bob', userId: 'usr_bob', displayName: 'Bob', joinedAt: now),
          ],
        );
        await storage.saveTrips([trip.toJson()]);

        final flags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
        final syncService = SyncService(storage);
        final p2pService = P2PSyncService(storage, syncService);
        final offlineApi = ApiClient(httpClient: MockClient((_) async => throw const SocketException('Offline')));
        final connectivity = ConnectivityService(
          apiClient: offlineApi,
          syncService: syncService,
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        syncService.attachConnectivityService(connectivity, apiClient: offlineApi);
        syncService.handleConnectivityChange(false);

        final userRepo = UserRepository(authService: AuthService(storage: storage, apiClient: offlineApi));
        final authVm = AuthViewModel(userRepo: userRepo);
        await authVm.initSession();
        final tripRepo = TripRepository(storage: storage, syncService: syncService, apiClient: offlineApi, featureFlags: flags, connectivityService: connectivity);
        final expenseRepo = ExpenseRepository(storage: storage, syncService: syncService, apiClient: offlineApi, featureFlags: flags, connectivityService: connectivity);
        final homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo, storage: storage);
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
          featureFlags: flags,
          connectivityService: connectivity,
          enablePeriodicHeartbeat: false,
        );
        await tripDetailVm.loadTrip(trip.id, 'usr_alice');
        final addVm = AddExpenseViewModel(expenseRepo: expenseRepo, featureFlags: flags, connectivityService: connectivity);

        Widget wrap(Widget child) {
          return MultiProvider(
            providers: [
              ChangeNotifierProvider<FeatureFlags>.value(value: flags),
              ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
              Provider<LocalStorageService>.value(value: storage),
              Provider<SyncService>.value(value: syncService),
              Provider<ApiClient>.value(value: offlineApi),
              Provider<P2PSyncService>.value(value: p2pService),
              Provider<UserRepository>.value(value: userRepo),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              Provider<NotificationService>.value(value: NotificationService(storage)),
              ChangeNotifierProvider<SecurityLockService>.value(value: SecurityLockService(storage)),
              ChangeNotifierProvider<KithWidgetService>.value(value: KithWidgetService(storage: storage)),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
              ChangeNotifierProvider<AddExpenseViewModel>.value(value: addVm),
              ChangeNotifierProvider<ThemeViewModel>.value(value: ThemeViewModel(storage: storage)),
              ChangeNotifierProvider<CurrencyViewModel>.value(value: CurrencyViewModel(storage: storage)),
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
              home: child,
            ),
          );
        }

        try {
          await body(
            db: db,
            storage: storage,
            flags: flags,
            syncService: syncService,
            p2pService: p2pService,
            offlineApi: offlineApi,
            connectivity: connectivity,
            expenseRepo: expenseRepo,
            trip: trip,
            wrap: wrap,
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          tripDetailVm.stopHeartbeat();
          tripDetailVm.dispose();
          homeVm.dispose();
          authVm.dispose();
          addVm.dispose();
          OfflineModeNoticeDialog.resetSessionForTesting();
          await tester.runAsync(() => p2pService.stop());
          syncService.dispose();
          connectivity.dispose();
          db.dispose();
        }
      }

      testWidgets('3a. Zero manual Sync Now buttons across sync diagnostic sheets & status bar', (tester) async {
        await withUxHarness(tester, ({
          required db,
          required storage,
          required flags,
          required syncService,
          required p2pService,
          required offlineApi,
          required connectivity,
          required expenseRepo,
          required trip,
          required wrap,
        }) async {
          for (final sheet in [
            const GlobalSyncStatusBar(),
            const OfflineSynchronizationSheet(),
            TripSyncSheet(tripId: trip.id, syncService: syncService, p2pService: p2pService),
          ]) {
            await tester.pumpWidget(wrap(Scaffold(body: sheet)));
            await tester.pump(const Duration(milliseconds: 250));
            expect(find.text('Sync Now'), findsNothing);
            expect(find.text('Sync now'), findsNothing);
            expect(find.text('Sync All Again'), findsNothing);
          }
          // CloudSyncSheet intentionally provides its explicit interactive backup CTA (`cloud_sync_now_btn`)
          await tester.pumpWidget(wrap(const Scaffold(body: CloudSyncSheet(autoSyncOnOpen: false))));
          await tester.pump(const Duration(milliseconds: 250));
          expect(find.byKey(const ValueKey('cloud_sync_now_btn')), findsOneWidget);
        });
      });

      testWidgets('3b. OfflineStatusBanner shows strictly "Your device is offline" when offline and hides immediately when online', (tester) async {
        await withUxHarness(tester, ({
          required db,
          required storage,
          required flags,
          required syncService,
          required p2pService,
          required offlineApi,
          required connectivity,
          required expenseRepo,
          required trip,
          required wrap,
        }) async {
          await tester.pumpWidget(wrap(const Scaffold(body: OfflineStatusBanner())));
          await tester.pump();
          expect(find.text('Your device is offline'), findsOneWidget);

          // Adding pending outbox rows while offline still keeps strictly "Your device is offline"
          await syncService.enqueueMutation(
            MutationType.addExpense,
            {'id': 'exp_pending_1', 'tripId': trip.id, 'title': 'Tea', 'amountInPaise': 5000},
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
          expect(find.text('Your device is offline'), findsOneWidget);
          expect(find.textContaining('pending'), findsNothing);
          expect(find.textContaining('Syncing'), findsNothing);
          expect(find.text('Review'), findsNothing);

          // When online (even before outbox flushes), banner immediately hides
          final onlineApi = ApiClient(httpClient: MockClient((_) async => http.Response(jsonEncode({'data': {}}), 201)));
          syncService.attachConnectivityService(connectivity, apiClient: onlineApi);
          connectivity.setOnlineForTesting(true);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 260));
          expect(find.text('Your device is offline'), findsNothing);
          expect(find.textContaining('Unable to sync'), findsNothing);
          expect(find.textContaining('Pending changes'), findsNothing);
          expect(find.byType(SizedBox), findsWidgets);
        });
      });

      testWidgets('3d. GlobalSyncStatusBar & OfflineStatusBanner hide completely when online with pending outbox rows', (tester) async {
        await withUxHarness(tester, ({
          required db,
          required storage,
          required flags,
          required syncService,
          required p2pService,
          required offlineApi,
          required connectivity,
          required expenseRepo,
          required trip,
          required wrap,
        }) async {
          await syncService.enqueueMutation(
            MutationType.addExpense,
            {'id': 'exp_online_hide_1', 'tripId': trip.id, 'title': 'Coffee', 'amountInPaise': 15000},
          );
          connectivity.setOnlineForTesting(true);

          await tester.pumpWidget(
            wrap(
              const Scaffold(
                body: Column(
                  children: [
                    GlobalSyncStatusBar(),
                    OfflineStatusBanner(),
                  ],
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 260));

          expect(find.text('Your device is offline'), findsNothing);
          expect(find.textContaining('Unable to sync'), findsNothing);
          expect(find.textContaining('Pending changes'), findsNothing);
          expect(find.textContaining('Syncing'), findsNothing);
          expect(find.text('Review'), findsNothing);

          // Drop offline -> both banners display strictly "Your device is offline"
          connectivity.setOnlineForTesting(false);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 260));
          expect(find.text('Your device is offline'), findsNWidgets(2));
        });
      });

      testWidgets('3c. OfflineModeNoticeDialog fires once per offline session & resets on reconnect', (tester) async {
        await withUxHarness(tester, ({
          required db,
          required storage,
          required flags,
          required syncService,
          required p2pService,
          required offlineApi,
          required connectivity,
          required expenseRepo,
          required trip,
          required wrap,
        }) async {
          // First offline write shows OfflineModeNoticeDialog ONCE
          await tester.pumpWidget(wrap(AddExpenseView(tripId: trip.id, initialAmountInPaise: 50000, initialTitle: 'Chai First')));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Save Expense'));
          await tester.pumpAndSettle();

          expect(expenseRepo.getCachedExpenses(trip.id).length, 1);
          expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsOneWidget);
          expect(find.text(OfflineModeNoticeDialog.defaultMessage), findsOneWidget);
          await tester.tap(find.text('Got it'));
          await tester.pumpAndSettle();
          expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsNothing);

          // Second offline write in SAME offline session does NOT re-show OfflineModeNoticeDialog
          await tester.pumpWidget(wrap(AddExpenseView(tripId: trip.id, initialAmountInPaise: 60000, initialTitle: 'Chai Second')));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Save Expense'));
          await tester.pumpAndSettle();
          expect(expenseRepo.getCachedExpenses(trip.id).length, 2);
          expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsNothing);

          // Reconnect + drop offline again -> NEW offline session fires notice once cleanly again
          final onlineApi = ApiClient(httpClient: MockClient((_) async => http.Response(jsonEncode({'data': {}}), 201)));
          syncService.attachConnectivityService(connectivity, apiClient: onlineApi);
          connectivity.setOnlineForTesting(true);
          await syncService.flushQueue(onlineApi, force: true);

          connectivity.setOnlineForTesting(false);
          syncService.handleConnectivityChange(false);
          await tester.pumpWidget(wrap(AddExpenseView(tripId: trip.id, initialAmountInPaise: 70000, initialTitle: 'Chai Session 2')));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Save Expense'));
          await tester.pumpAndSettle();
          expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsOneWidget);
          await tester.tap(find.text('Got it'));
          await tester.pump(const Duration(milliseconds: 400));
        });
      });
    });

    test('4. Canonical UUID v4 + deterministic SHA-256 clientMutationId across all 4 entities and all 5 mutex-locked triggers', () async {
      final uuidV4Regex = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      final sha256Regex = RegExp(r'^[a-f0-9]{64}$');

      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);
      final flags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      await storage.saveUser({
        'id': 'usr_alice',
        'displayName': 'Alice',
        'kithId': 'KITH-ALIC-4444',
        'anonymousToken': 'tok_alice',
      });
      await storage.saveDeviceId('dev_alice');

      final now = DateTime.now();
      final trip = Trip(
        id: 'trip_5_triggers',
        name: 'Kazakhstan Loop',
        creatorId: 'usr_alice',
        inviteCode: 'KAZ55',
        p2pTripSecret: '00112233445566778899aabbccddeeff',
        createdAt: now,
        updatedAt: now,
        members: [
          TripMember(id: 'mbr_alice', userId: 'usr_alice', displayName: 'Alice', joinedAt: now),
          TripMember(id: 'mbr_bob', userId: 'usr_bob', displayName: 'Bob', joinedAt: now),
        ],
      );
      await storage.saveTrips([trip.toJson()]);

      bool healthUp = false;
      int healthProbeCount = 0;
      int syncBatchCount = 0;
      int maxConcurrentFlushes = 0;
      int activeFlushes = 0;
      final uploadedClientMutationIds = <String>{};

      final apiClient = ApiClient(
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/health')) {
            healthProbeCount++;
            if (!healthUp) throw const SocketException('Health unreachable');
            return http.Response(jsonEncode({'status': 'healthy'}), 200);
          }
          if (request.url.path.endsWith('/sync-operations')) {
            syncBatchCount++;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final ops = body['operations'] as List<dynamic>;
            return http.Response(
              jsonEncode({
                'data': {
                  'results': [
                    for (final o in ops)
                      {
                        'operationId': o['id'],
                        'clientMutationId': o['clientMutationId'],
                        'status': uploadedClientMutationIds.add(o['clientMutationId'].toString())
                            ? 'APPLIED'
                            : 'ALREADY_PROCESSED',
                      },
                  ],
                },
              }),
              200,
            );
          }

          activeFlushes++;
          if (activeFlushes > maxConcurrentFlushes) {
            maxConcurrentFlushes = activeFlushes;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
          activeFlushes--;

          if (!healthUp) throw const SocketException('Offline');
          if (request.body.isNotEmpty) {
            try {
              final decoded = jsonDecode(request.body) as Map<String, dynamic>;
              final cid = decoded['clientMutationId']?.toString();
              if (cid != null && cid.isNotEmpty) {
                uploadedClientMutationIds.add(cid);
              }
            } catch (_) {}
          }
          if (request.method == 'POST' && request.url.path.endsWith('/members')) {
            return http.Response(
              jsonEncode({'data': trip.toJson()}),
              201,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(jsonEncode({'data': {'success': true}}), 201);
        }),
      );

      final syncService = SyncService(storage);
      final connectivityStreamCtrl = StreamController<List<ConnectivityResult>>.broadcast();
      final connectivity = ConnectivityService(
        apiClient: apiClient,
        syncService: syncService,
        initialOnline: false,
        enableNativeNetworkEvents: false,
        connectivityStream: connectivityStreamCtrl.stream,
      );
      syncService.attachConnectivityService(connectivity, apiClient: apiClient);

      final tripRepo = TripRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
        connectivityService: connectivity,
      );
      final expenseRepo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
        connectivityService: connectivity,
      );

      // Verify all 4 entities generate UUID v4 IDs and SHA-256 client_mutation_id BEFORE SQLite insert:
      // 1) expense
      final exp = await expenseRepo.addExpense(
        Expense(
          id: '',
          tripId: trip.id,
          title: 'Yurt Stay',
          amountInPaise: 500000,
          category: ExpenseCategory.stay,
          paidById: 'mbr_alice',
          splits: const [
            ExpenseSplit(memberId: 'mbr_alice', amountInPaise: 250000),
            ExpenseSplit(memberId: 'mbr_bob', amountInPaise: 250000),
          ],
          createdAt: now,
          updatedAt: now,
          isPartialPaymentEnabled: true,
          paidAmountInPaise: 200000,
          remainingAmountInPaise: 300000,
          paymentStatus: ExpensePaymentStatus.partiallyPaid,
        ),
      );
      expect(exp.id, matches(uuidV4Regex));

      // 2) expense_partial_payment
      final afterPartial = await expenseRepo.recordPartialPayment(
        tripId: trip.id,
        expenseId: exp.id,
        paidByMemberId: 'mbr_bob',
        amountInPaise: 100000,
        note: 'Second installment',
      );
      final latestPayment = afterPartial.partialPayments.last;
      expect(latestPayment.id, matches(uuidV4Regex));

      // 3) settlement
      await expenseRepo.recordSettlement(
        tripId: trip.id,
        fromMemberId: 'mbr_bob',
        toMemberId: 'mbr_alice',
        amountInPaise: 150000,
      );
      final savedStls = storage.getSavedTripSettlements(trip.id);
      expect(savedStls.first['id'], matches(uuidV4Regex));
      expect(savedStls.first['clientMutationId']?.toString() ?? '', matches(sha256Regex));

      // 4) trip_member
      final updatedTrip = await tripRepo.addMember(tripId: trip.id, displayName: 'Charlie');
      final charlie = updatedTrip.members.firstWhere((m) => m.displayName == 'Charlie');
      expect(charlie.id, matches(uuidV4Regex));

      // Verify SQLite tables persisted non-null client_mutation_id columns for all 4 entities
      expect(
        db.rawDb.select('SELECT client_mutation_id FROM expenses WHERE id = ?;', [exp.id]).first['client_mutation_id'],
        matches(sha256Regex),
      );
      expect(
        db.rawDb.select('SELECT client_mutation_id FROM expense_partial_payments WHERE id = ?;', [latestPayment.id]).first['client_mutation_id'],
        matches(sha256Regex),
      );
      expect(
        db.rawDb.select('SELECT client_mutation_id FROM settlements WHERE id = ?;', [savedStls.first['id']]).first['client_mutation_id'],
        matches(sha256Regex),
      );
      expect(
        db.rawDb.select('SELECT client_mutation_id FROM trip_members WHERE id = ?;', [charlie.id]).first['client_mutation_id'],
        matches(sha256Regex),
      );

      // Wait briefly for Trigger 1 (failed offline flush preserves all outbox rows -> NEVER deleted)
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(syncService.pendingCount, greaterThanOrEqualTo(4));
      expect(syncService.reconnectBackoffDelaysMs, equals([500, 1000, 2000, 5000]));

      // Trigger 2 (+ racing flushQueue trigger): connectivity_plus emits wifi restoration ->
      // verifies GET /health -> async mutex serializes all concurrent sync loops
      maxConcurrentFlushes = 0;
      healthUp = true;
      connectivityStreamCtrl.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      unawaited(syncService.flushQueue(apiClient, force: true));
      await Future<void>.delayed(const Duration(milliseconds: 160));
      expect(healthProbeCount, greaterThanOrEqualTo(1));
      expect(syncService.pendingCount, 0);
      expect(maxConcurrentFlushes, 1, reason: 'Async mutex must serialize concurrent triggers');

      // Test syncTripBatchWithServer under mutex lock & state machine
      healthUp = false;
      await syncService.enqueueMutation(
        MutationType.addExpense,
        {
          'id': 'exp_batch_mutex',
          'tripId': trip.id,
          'title': 'Batch Sync Snack',
          'amountInPaise': 25000,
        },
      );
      // Allow Trigger 1 offline attempt to complete under mutex before racing batch calls
      await Future<void>.delayed(const Duration(milliseconds: 30));
      healthUp = true;
      final batchResults = await Future.wait([
        syncService.syncTripBatchWithServer(apiClient, trip.id),
        syncService.syncTripBatchWithServer(apiClient, trip.id),
      ]);
      expect(syncBatchCount, 1);
      expect(batchResults.fold<int>(0, (a, b) => a + b), 1);

      // Trigger 3: P2P completion with needs_cloud_upload = true drains automatically via onP2PSyncCompleted
      final p2pRelayedMutId = SyncMutation.computeClientMutationId(
        tripId: trip.id,
        entityId: 'exp_from_p2p_peer',
        operationType: MutationType.addExpense.name,
        logicalTimestampMs: now.millisecondsSinceEpoch + 999,
      );
      await syncService.applyRemoteP2PMutation(
        SyncMutation(
          id: 'mut_p2p_relay_1',
          clientMutationId: p2pRelayedMutId,
          type: MutationType.addExpense,
          payload: {
            'id': 'exp_from_p2p_peer',
            'tripId': trip.id,
            'title': 'Charyn Canyon Jeep',
            'amountInPaise': 300000,
            'paidById': 'mbr_bob',
            'splits': const [
              {'memberId': 'mbr_alice', 'amountInPaise': 150000},
              {'memberId': 'mbr_bob', 'amountInPaise': 150000},
            ],
            'createdAt': now.toIso8601String(),
            'updatedAt': now.toIso8601String(),
          },
          createdAt: now,
          originDeviceId: 'dev_bob',
        ),
        storage,
      );
      expect(db.getEntitiesNeedingCloudUpload(tripId: trip.id).expenseIds, contains('exp_from_p2p_peer'));
      await syncService.onP2PSyncCompleted(apiClient: apiClient, tripId: trip.id);
      expect(uploadedClientMutationIds, contains(p2pRelayedMutId));
      expect(db.getEntitiesNeedingCloudUpload(tripId: trip.id).expenseIds, isEmpty);

      // Trigger 4: AppLifecycleState.resumed -> onAppResumed()
      await syncService.enqueueMutation(
        MutationType.addExpense,
        {
          'id': 'exp_resume_trigger',
          'tripId': trip.id,
          'title': 'Almaty Espresso',
          'amountInPaise': 12000,
        },
      );
      await syncService.onAppResumed(apiClient: apiClient);
      expect(syncService.pendingCount, 0);

      // Trigger 5: Android WorkManager task identifiers & headless callback entry point verification
      expect(BackgroundSyncWorker.periodicSyncUniqueId, 'com.nirniq.kith.periodic_sync');
      expect(BackgroundSyncWorker.periodicSyncTaskName, 'kithPeriodicSync');

      await connectivityStreamCtrl.close();
      connectivity.dispose();
      syncService.dispose();
      db.dispose();
    });
  });

  group('5. 401 Auth Pause Circuit-Breaker, Silent Refresh & Steady Banner Tests', () {
    test('5a. 401 triggers 1 silent refresh attempt, pauses retries (isAuthPaused=true), and stops reconnect/post-write/periodic loops', () async {
      SharedPreferences.setMockInitialValues({});
      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);

      final user = GuestUser(
        id: 'usr_auth_pause',
        kithId: 'KITH-AUTH-0001',
        displayName: 'Auth User',
        recoveryKey: 'KITH-REC-0001',
        anonymousToken: 'expired_tok_1',
        createdAt: DateTime.now(),
      );
      await storage.saveUser(user.toJson());

      int mutationAttempts = 0;
      int recoverAttempts = 0;
      int healthAttempts = 0;

      final mockClient = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/health')) {
          healthAttempts++;
          return http.Response(jsonEncode({'status': 'ok'}), 200);
        }
        if (path.endsWith('/auth/recover')) {
          recoverAttempts++;
          return http.Response(
            jsonEncode({
              'error': {'code': 'UNAUTHORIZED', 'message': 'Invalid recovery key'}
            }),
            401,
          );
        }
        if (path.contains('/expenses') || path.contains('/trips')) {
          mutationAttempts++;
          return http.Response(
            jsonEncode({
              'error': {'code': 'UNAUTHORIZED', 'message': 'Session token is invalid.'}
            }),
            401,
          );
        }
        return http.Response('{}', 200);
      });

      final apiClient = ApiClient(httpClient: mockClient);
      apiClient.setAuthToken('expired_tok_1');
      final authService = AuthService(storage: storage, apiClient: apiClient);
      final syncService = SyncService(storage);
      final connectivity = ConnectivityService(
        apiClient: apiClient,
        syncService: syncService,
        overrideOnlineForTesting: false,
        enableNativeNetworkEvents: false,
      );
      syncService.attachConnectivityService(connectivity, apiClient: apiClient);
      syncService.attachAuthService(authService, apiClient: apiClient);

      final emittedStatuses = <SyncStatus>[];
      final statusSub = syncService.statusStream.listen(emittedStatuses.add);

      // Enqueue while offline
      await syncService.enqueueMutation(
        MutationType.addExpense,
        {
          'id': 'exp_auth_pause_1',
          'tripId': 'trip_auth_pause',
          'title': 'Ferry Ticket',
          'amountInPaise': 45000,
          'paidById': 'mbr_auth_1',
          'splits': const [
            {'memberId': 'mbr_auth_1', 'amountInPaise': 45000},
          ],
          'createdAt': DateTime.now().toIso8601String(),
        },
      );

      // Transition back online -> attempts flush -> 401 -> attempts 1 refresh -> pauses!
      connectivity.setOnlineForTesting(true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(mutationAttempts, 1);
      expect(recoverAttempts, 1);
      expect(syncService.isAuthPaused, isTrue);
      expect(syncService.isSessionExpired, isTrue);
      expect(syncService.currentStatus, SyncStatus.error);

      final emittedBeforeLoops = emittedStatuses.length;
      final healthBeforeLoops = healthAttempts;

      // Hammer with reconnect flaps, explicit flushQueue, app resume, P2P hook, and post-write enqueue
      syncService.handleConnectivityChange(false);
      syncService.handleConnectivityChange(true);
      await syncService.flushQueue(apiClient, force: true);
      await syncService.onAppResumed(apiClient: apiClient);
      await syncService.onP2PSyncCompleted(apiClient: apiClient, tripId: 'trip_auth_pause');
      await syncService.enqueueMutation(
        MutationType.addExpense,
        {
          'id': 'exp_auth_pause_2',
          'tripId': 'trip_auth_pause',
          'title': 'Juice',
          'amountInPaise': 8000,
          'paidById': 'mbr_auth_1',
          'splits': const [
            {'memberId': 'mbr_auth_1', 'amountInPaise': 8000},
          ],
          'createdAt': DateTime.now().toIso8601String(),
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(mutationAttempts, 1, reason: 'No retries allowed while isAuthPaused == true');
      expect(recoverAttempts, 1);
      expect(healthAttempts, healthBeforeLoops);
      expect(emittedStatuses.length, emittedBeforeLoops,
          reason: 'Zero status flicker transitions while auth-paused');
      expect(syncService.pendingMutationCount, 2);

      await statusSub.cancel();
      authService.dispose();
      connectivity.dispose();
      syncService.dispose();
      db.dispose();
    });

    test('5b. Successful silent refresh retries once immediately; explicit sign-in resumes paused queue once', () async {
      SharedPreferences.setMockInitialValues({});
      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);

      final user = GuestUser(
        id: 'usr_refresh_ok',
        kithId: 'KITH-REFR-0001',
        displayName: 'Refresh User',
        recoveryKey: 'KITH-REC-REFR',
        anonymousToken: 'expired_tok',
        createdAt: DateTime.now(),
      );
      await storage.saveUser(user.toJson());

      bool allowRecoverSuccess = true;
      int mutationPosts = 0;
      int recoverCalls = 0;

      final mockClient = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/recover')) {
          recoverCalls++;
          if (!allowRecoverSuccess) {
            return http.Response(jsonEncode({'error': {'message': 'Rejected'}}), 401);
          }
          return http.Response(
            jsonEncode({
              'data': {
                'user': {
                  ...user.toJson(),
                  'anonymousToken': 'fresh_tok_2',
                },
                'token': 'fresh_tok_2',
              }
            }),
            200,
          );
        }
        if (path.endsWith('/auth/sync-guest')) {
          return http.Response(jsonEncode({'data': {'ok': true}}), 200);
        }
        if (request.method == 'POST' && path.contains('/expenses')) {
          mutationPosts++;
          final authHeader = request.headers['Authorization'] ?? '';
          if (authHeader.contains('fresh_tok_2') || authHeader.contains('signed_in_tok_3')) {
            return http.Response(jsonEncode({'data': {'id': 'ok'}}), 201);
          }
          return http.Response(jsonEncode({'error': {'message': 'Expired'}}), 401);
        }
        return http.Response('{}', 200);
      });

      final apiClient = ApiClient(httpClient: mockClient);
      apiClient.setAuthToken('expired_tok');
      final authService = AuthService(storage: storage, apiClient: apiClient);
      final syncService = SyncService(storage);
      syncService.attachAuthService(authService, apiClient: apiClient);

      // Part 1: Silent refresh succeeds -> immediate single retry succeeds
      await syncService.enqueueMutation(
        MutationType.addExpense,
        {
          'id': 'exp_ref_1',
          'tripId': 'trip_ref_1',
          'title': 'Hotel Deposit',
          'amountInPaise': 90000,
          'paidById': 'mbr_1',
          'splits': const [
            {'memberId': 'mbr_1', 'amountInPaise': 90000},
          ],
          'createdAt': DateTime.now().toIso8601String(),
        },
        backgroundApiClient: apiClient,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(recoverCalls, 1);
      expect(mutationPosts, 2); // 1 failed (401) + 1 retried (201)
      expect(syncService.isAuthPaused, isFalse);
      expect(syncService.isSessionExpired, isFalse);
      expect(syncService.pendingMutationCount, 0);
      expect(syncService.currentStatus, SyncStatus.synced);

      // Part 2: Expire token AND reject silent refresh -> pauses -> explicit recoverUser resumes & flushes once
      allowRecoverSuccess = false;
      apiClient.setAuthToken('expired_again');
      await syncService.enqueueMutation(
        MutationType.addExpense,
        {
          'id': 'exp_ref_2',
          'tripId': 'trip_ref_1',
          'title': 'Taxi Ride',
          'amountInPaise': 25000,
          'paidById': 'mbr_1',
          'splits': const [
            {'memberId': 'mbr_1', 'amountInPaise': 25000},
          ],
          'createdAt': DateTime.now().toIso8601String(),
        },
        backgroundApiClient: apiClient,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(syncService.isAuthPaused, isTrue);
      expect(syncService.pendingMutationCount, 1);

      // User explicitly signs in / recovers session -> auto-resumes & flushes cleanly once
      allowRecoverSuccess = true;
      await authService.recoverUser('KITH-REC-REFR');
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(syncService.isAuthPaused, isFalse);
      expect(syncService.isSessionExpired, isFalse);
      expect(syncService.pendingMutationCount, 0);
      expect(syncService.currentStatus, SyncStatus.synced);

      authService.dispose();
      syncService.dispose();
      db.dispose();
    });

    testWidgets('5c. GlobalSyncStatusBar suppresses transient pending/syncing flicker during rapid 401 failure',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);

      final user = GuestUser(
        id: 'usr_banner_steady',
        kithId: 'KITH-BNR-0001',
        displayName: 'Banner User',
        recoveryKey: 'KITH-REC-BNR1',
        anonymousToken: 'bad_tok',
        createdAt: DateTime.now(),
      );
      await storage.saveUser(user.toJson());

      final apiClient = ApiClient(
        httpClient: MockClient((_) async => http.Response(
              jsonEncode({'error': {'message': 'Session token is invalid.'}}),
              401,
            )),
      );
      final syncService = SyncService(storage);
      final connectivity = ConnectivityService(
        apiClient: apiClient,
        syncService: syncService,
        overrideOnlineForTesting: false,
        enableNativeNetworkEvents: false,
      );
      syncService.attachConnectivityService(connectivity, apiClient: apiClient);

      await syncService.enqueueMutation(
        MutationType.addExpense,
        {
          'id': 'exp_bnr_1',
          'tripId': 'trip_bnr_1',
          'title': 'Train',
          'amountInPaise': 50000,
          'paidById': 'mbr_1',
          'splits': const [
            {'memberId': 'mbr_1', 'amountInPaise': 50000},
          ],
          'createdAt': DateTime.now().toIso8601String(),
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultiProvider(
              providers: [
                Provider<SyncService>.value(value: syncService),
                ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
                Provider<ApiClient>.value(value: apiClient),
              ],
              child: const GlobalSyncStatusBar(),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Your device is offline'), findsOneWidget);

      // Reconnect triggers rapid pending -> syncing -> 401 error inside < 50ms
      await tester.runAsync(() async {
        connectivity.setOnlineForTesting(true);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();

      // When online, GlobalSyncStatusBar hides completely without transient or error banners.
      expect(find.text('Saving & syncing automatically...'), findsNothing);
      expect(find.text('Syncing changes with cloud...'), findsNothing);
      expect(find.text('Your device is offline'), findsNothing);
      expect(find.textContaining('Unable to sync'), findsNothing);

      // Re-flapping connectivity keeps banner calm
      syncService.handleConnectivityChange(false);
      syncService.handleConnectivityChange(true);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Syncing changes with cloud...'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      connectivity.dispose();
      syncService.dispose();
      db.dispose();
    });
  });

  group('Self-Healing Failed/Quarantined Outbox & Review Sheet', () {
    testWidgets(
      '6a. 5 FAILED/QUARANTINED mutations auto-heal on reconnect in topological order (409/200/410) & dismiss GlobalSyncStatusBar',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);
        final user = GuestUser(
          id: 'usr_heal_1',
          kithId: 'KITH-HEAL-0001',
          displayName: 'Darpan',
          recoveryKey: 'KITH-REC-HEAL',
          anonymousToken: 'tok_heal_1',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(user.toJson());

        final trip = Trip(
          id: 'trip_heal_1',
          name: 'Spiti Loop',
          creatorId: user.id,
          inviteCode: 'SPT123',
          members: [
            TripMember(
              id: 'mbr_darpan',
              userId: user.id,
              displayName: 'Darpan',
              role: 'creator',
              joinedAt: DateTime.now(),
              isClaimed: true,
              status: 'claimed',
            ),
          ],
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        await storage.saveTrips([trip.toJson()]);

        final callOrder = <String>[];
        bool serverOnline = false;

        final mockHttp = MockClient((request) async {
          if (!serverOnline) {
            return http.Response('Offline', 503);
          }
          final path = request.url.path;
          if (path.endsWith('/health')) {
            return http.Response('{"status":"ok"}', 200);
          }
          if (request.method == 'POST' && path.endsWith('/trips')) {
            callOrder.add('createTrip');
            return http.Response.bytes(
              utf8.encode(jsonEncode({'data': trip.toJson()})),
              201,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (request.method == 'POST' && path.endsWith('/expenses')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final expId = body['id']?.toString() ?? '';
            callOrder.add('addExpense:$expId');
            if (expId == 'exp_dup_409') {
              return http.Response(
                jsonEncode({'error': {'message': 'Already processed'}}),
                409,
              );
            }
            if (expId == 'exp_gone_410') {
              return http.Response(
                jsonEncode({'error': {'message': 'Trip permanently deleted'}}),
                410,
              );
            }
            return http.Response.bytes(
              utf8.encode(jsonEncode({'data': body})),
              201,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (request.method == 'POST' && path.contains('/partial-payments')) {
            callOrder.add('partialPayment');
            return http.Response(jsonEncode({'data': {'ok': true}}), 201);
          }
          if (request.method == 'GET' && path.endsWith('/trips/${trip.id}')) {
            return http.Response.bytes(
              utf8.encode(jsonEncode({'data': {...trip.toJson(), 'expenses': const [], 'settlements': const []}})),
              200,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('{}', 200);
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final syncService = SyncService(storage);
        final connectivity = ConnectivityService(
          apiClient: apiClient,
          syncService: syncService,
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        syncService.attachConnectivityService(connectivity, apiClient: apiClient);

        // Seed 5 stuck QUARANTINED/FAILED mutations (child queued BEFORE parent to verify topological sort)
        final now = DateTime.now();
        final stuckMutations = [
          SyncMutation(
            id: 'mut_pp_1',
            type: MutationType.recordExpensePartialPayment,
            payload: {'tripId': trip.id, 'expenseId': 'exp_ok_1', 'amountInPaise': 5000},
            createdAt: now.subtract(const Duration(minutes: 5)),
            userId: user.id,
            syncState: SyncState.quarantined,
            retryCount: 6,
            lastError: 'Cold start timeout',
          ),
          SyncMutation(
            id: 'mut_exp_1',
            type: MutationType.addExpense,
            payload: {
              'id': 'exp_ok_1',
              'tripId': trip.id,
              'title': 'Fuel',
              'amountInPaise': 10000,
              'paidById': 'mbr_darpan',
              'splits': [{'memberId': 'mbr_darpan', 'amountInPaise': 10000}],
            },
            createdAt: now.subtract(const Duration(minutes: 4)),
            userId: user.id,
            syncState: SyncState.quarantined,
            retryCount: 6,
            lastError: '401 Unauthorized',
          ),
          SyncMutation(
            id: 'mut_exp_409',
            type: MutationType.addExpense,
            payload: {
              'id': 'exp_dup_409',
              'tripId': trip.id,
              'title': 'Chai',
              'amountInPaise': 2000,
              'paidById': 'mbr_darpan',
              'splits': [{'memberId': 'mbr_darpan', 'amountInPaise': 2000}],
            },
            createdAt: now.subtract(const Duration(minutes: 3)),
            userId: user.id,
            syncState: SyncState.quarantined,
            retryCount: 6,
            lastError: 'SocketException',
          ),
          SyncMutation(
            id: 'mut_exp_410',
            type: MutationType.addExpense,
            payload: {
              'id': 'exp_gone_410',
              'tripId': trip.id,
              'title': 'Stale',
              'amountInPaise': 1000,
              'paidById': 'mbr_darpan',
              'splits': [{'memberId': 'mbr_darpan', 'amountInPaise': 1000}],
            },
            createdAt: now.subtract(const Duration(minutes: 2)),
            userId: user.id,
            syncState: SyncState.quarantined,
            retryCount: 6,
            lastError: 'Stale entity',
          ),
          SyncMutation(
            id: 'mut_trip_1',
            type: MutationType.createTrip,
            payload: trip.toJson(),
            createdAt: now.subtract(const Duration(minutes: 1)),
            userId: user.id,
            syncState: SyncState.quarantined,
            retryCount: 6,
            lastError: 'Cold start timeout',
          ),
        ];
        await storage.saveMutationQueue(stuckMutations.map((m) => m.toJson()).toList());

        syncService.handleConnectivityChange(false);
        // Simulate brief online check with quarantined items -> shows "5 changes could not be synced." before healing
        await syncService.flushQueue(apiClient, force: false);
        expect(syncService.quarantinedCount, 5);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<SyncService>.value(value: syncService),
              Provider<LocalStorageService>.value(value: storage),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [GlobalSyncStatusBar()],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        // Online with failed/quarantined rows: GlobalSyncStatusBar stays hidden (no noisy error banner)
        expect(find.textContaining('could not be synced'), findsNothing);
        expect(find.text('Review'), findsNothing);

        // Device comes online -> auto-healing retries quarantined & failed rows in topological order
        await tester.runAsync(() async {
          serverOnline = true;
          connectivity.setOnlineForTesting(true);
          await Future<void>.delayed(const Duration(milliseconds: 400));
        });
        await tester.pumpAndSettle();

        expect(syncService.quarantinedCount, 0);
        expect(syncService.pendingMutationCount, 0);
        expect(syncService.currentStatus, SyncStatus.synced);
        expect(callOrder.first, 'createTrip');
        expect(callOrder.last, 'partialPayment');
        expect(find.textContaining('could not be synced'), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        connectivity.dispose();
        syncService.dispose();
        db.dispose();
      },
    );

    testWidgets(
      '6b. OfflineSynchronizationSheet shows interactive Review card when offline & All changes synced when online',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);
        final user = GuestUser(
          id: 'usr_sheet_1',
          kithId: 'KITH-SHT-0001',
          displayName: 'Darpan',
          recoveryKey: 'KITH-REC-SHT',
          anonymousToken: 'tok_sht_1',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(user.toJson());

        final mockHttp = MockClient((_) async => http.Response('Offline', 503));
        final apiClient = ApiClient(httpClient: mockHttp);
        final syncService = SyncService(storage);
        final connectivity = ConnectivityService(
          apiClient: apiClient,
          syncService: syncService,
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        syncService.attachConnectivityService(connectivity, apiClient: apiClient);

        await storage.saveMutationQueue([
          SyncMutation(
            id: 'mut_q_1',
            type: MutationType.addExpense,
            payload: {'id': 'exp_q_1', 'tripId': 'trip_q_1', 'title': 'Camp Dinner'},
            createdAt: DateTime.now(),
            userId: user.id,
            syncState: SyncState.quarantined,
            retryCount: 6,
            lastError: 'Server cold-start timeout',
          ).toJson(),
        ]);
        syncService.handleConnectivityChange(false);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<SyncService>.value(value: syncService),
              Provider<LocalStorageService>.value(value: storage),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: OfflineSynchronizationSheet(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('offline_sync_issues_review_card')), findsOneWidget);
        expect(find.text('Add expense: Camp Dinner'), findsOneWidget);
        expect(find.text('Server cold-start timeout'), findsOneWidget);
        expect(find.text('Retry Now'), findsOneWidget);
        expect(find.text('Discard Stale'), findsOneWidget);

        // Tap Discard Stale -> clears issues & when online shows "All changes synced with cloud ✓"
        await tester.tap(find.text('Discard Stale'));
        await tester.pumpAndSettle();
        expect(syncService.quarantinedCount, 0);

        syncService.handleConnectivityChange(true);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('offline_sync_all_synced_card')), findsOneWidget);
        expect(find.text('All changes synced with cloud ✓'), findsOneWidget);
        expect(find.text('CHOOSE HOW TO SYNC OFFLINE'), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        connectivity.dispose();
        syncService.dispose();
        db.dispose();
      },
    );

    test(
      '9. Zero-Data-Loss SQLite onUpgrade Migration: Older schema v1 with trips, virtual members, expenses, pending outbox & Kith ID upgrades cleanly with 0 rows lost',
      () async {
        // 1. Seed legacy v1 SQLite database missing newer sync/partial columns
        final rawDb = sqlite.sqlite3.openInMemory();
        rawDb.execute('PRAGMA user_version = 1;');
        rawDb.execute('''
          CREATE TABLE trips (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            description TEXT,
            emoji TEXT NOT NULL DEFAULT '✈️',
            cover_gradient_index INTEGER NOT NULL DEFAULT 0,
            currency_code TEXT NOT NULL DEFAULT 'INR',
            creator_id TEXT NOT NULL,
            lifecycle_state TEXT NOT NULL DEFAULT 'active',
            invite_code TEXT NOT NULL,
            p2p_trip_secret TEXT,
            trip_mode TEXT NOT NULL DEFAULT 'split_only',
            revision INTEGER NOT NULL DEFAULT 1,
            completion_mode TEXT,
            started_at TEXT NOT NULL,
            completed_at TEXT,
            completed_by TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            raw_json TEXT NOT NULL
          );
        ''');
        rawDb.execute('''
          CREATE TABLE trip_members (
            id TEXT PRIMARY KEY,
            trip_id TEXT NOT NULL,
            user_id TEXT NOT NULL,
            display_name TEXT NOT NULL,
            avatar_url TEXT,
            role TEXT NOT NULL DEFAULT 'member',
            upi_id TEXT,
            is_claimed INTEGER NOT NULL DEFAULT 1,
            is_virtual INTEGER NOT NULL DEFAULT 0,
            status TEXT,
            claim_token TEXT,
            merged_into_member_id TEXT,
            joined_at TEXT NOT NULL,
            raw_json TEXT NOT NULL
          );
        ''');
        rawDb.execute('''
          CREATE TABLE expenses (
            id TEXT PRIMARY KEY,
            trip_id TEXT NOT NULL,
            title TEXT NOT NULL,
            amount REAL NOT NULL,
            currency TEXT NOT NULL DEFAULT 'INR',
            category TEXT NOT NULL DEFAULT 'general',
            paid_by_member_id TEXT NOT NULL,
            split_type TEXT NOT NULL DEFAULT 'equal',
            split_mode TEXT NOT NULL DEFAULT 'default',
            receipt_url TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            revision INTEGER NOT NULL DEFAULT 1,
            raw_json TEXT NOT NULL
          );
        ''');
        rawDb.execute('''
          CREATE TABLE mutation_outbox (
            id TEXT PRIMARY KEY,
            trip_id TEXT,
            type TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'PENDING',
            retry_count INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL,
            raw_json TEXT NOT NULL
          );
        ''');

        final nowIso = '2026-12-01T10:00:00.000Z';
        rawDb.execute(
          '''
          INSERT INTO trips (id, name, creator_id, invite_code, started_at, created_at, updated_at, raw_json)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            'trip_v1_mig',
            'Ladakh Ride',
            'usr_host',
            'LADAKH',
            nowIso,
            nowIso,
            nowIso,
            jsonEncode({
              'id': 'trip_v1_mig',
              'name': 'Ladakh Ride',
              'creatorId': 'usr_host',
              'inviteCode': 'LADAKH',
            }),
          ],
        );
        rawDb.execute(
          '''
          INSERT INTO trip_members (id, trip_id, user_id, display_name, is_claimed, is_virtual, joined_at, raw_json)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            'mbr_virt_1',
            'trip_v1_mig',
            'unclaimed_virt_1',
            'Virtual Kabir',
            0,
            1,
            nowIso,
            jsonEncode({
              'id': 'mbr_virt_1',
              'tripId': 'trip_v1_mig',
              'userId': 'unclaimed_virt_1',
              'displayName': 'Virtual Kabir',
              'isVirtual': true,
            }),
          ],
        );
        rawDb.execute(
          '''
          INSERT INTO expenses (id, trip_id, title, amount, paid_by_member_id, created_at, updated_at, raw_json)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            'exp_v1_1',
            'trip_v1_mig',
            'Leh Fuel',
            2400.0,
            'mbr_virt_1',
            nowIso,
            nowIso,
            jsonEncode({
              'id': 'exp_v1_1',
              'tripId': 'trip_v1_mig',
              'title': 'Leh Fuel',
              'amountInPaise': 240000,
              'paidById': 'mbr_virt_1',
              'createdAt': nowIso,
            }),
          ],
        );
        rawDb.execute(
          '''
          INSERT INTO mutation_outbox (id, trip_id, type, status, created_at, raw_json)
          VALUES (?, ?, ?, ?, ?, ?);
          ''',
          [
            'mut_v1_1',
            'trip_v1_mig',
            'addExpense',
            'PENDING',
            nowIso,
            jsonEncode({
              'id': 'mut_v1_1',
              'tripId': 'trip_v1_mig',
              'type': 'addExpense',
              'status': 'PENDING',
            }),
          ],
        );

        // Preserve Kith ID credentials in local storage across app update
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final db = LocalDatabaseService(rawDb, isInMemory: true);
        final storage = LocalStorageService(prefs, databaseService: db);
        await storage.saveUser({
          'id': 'usr_host',
          'displayName': 'Aarav',
          'kithId': 'KITH-9988-ABCD',
        });

        // 2. Run transactional onUpgrade migration to latest schema version
        db.configureAndUpgradeForTesting();

        expect(db.schemaVersion, LocalDatabaseService.currentSchemaVersion);
        expect(rawDb.select('SELECT COUNT(*) AS c FROM trips;').first['c'], 1);
        expect(
          rawDb.select('SELECT COUNT(*) AS c FROM trip_members WHERE is_virtual = 1;').first['c'],
          1,
        );
        expect(
          rawDb.select('SELECT COUNT(*) AS c FROM expenses;').first['c'],
          1,
        );
        expect(
          rawDb.select('SELECT paid_amount_in_paise, payment_status FROM expenses WHERE id = ?;', ['exp_v1_1']).first['paid_amount_in_paise'],
          240000,
        );
        expect(
          rawDb.select('SELECT COUNT(*) AS c FROM mutation_outbox WHERE status = ?;', ['PENDING']).first['c'],
          1,
        );
        expect(storage.getSavedUser()?['kithId'], 'KITH-9988-ABCD');

        // Re-running upgrade is 100% idempotent
        db.configureAndUpgradeForTesting();
        expect(rawDb.select('SELECT COUNT(*) AS c FROM expenses;').first['c'], 1);

        db.dispose();
      },
    );
  });
}

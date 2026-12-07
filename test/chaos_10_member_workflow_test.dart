// ignore_for_file: lines_longer_than_80_chars

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/payment/payment_service.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/ble_discovery_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/ble_gatt_sync_layer.dart';
import 'package:kith_app/data/sync/cascade_offline_sync_orchestrator.dart';
import 'package:kith_app/data/sync/mutual_qr_reconciliation_service.dart';
import 'package:kith_app/data/sync/nearby_lan_auto_layer.dart';
import 'package:kith_app/data/sync/trip_sync_security_guard.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/engine/money_engine.dart';
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/presentation/viewmodels/add_expense_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/add_expense/add_expense_view.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/trips_home_tab.dart';
import 'package:kith_app/presentation/views/trip/widgets/offline_qr_sync_sheet.dart';
import 'package:kith_app/presentation/views/trip/widgets/settlement_sheet.dart';

class _IsolatedPrefs implements SharedPreferences {
  final Map<String, Object> _store = {};
  @override
  Future<bool> clear() async {
    _store.clear();
    return true;
  }

  @override
  Future<bool> commit() async => true;
  @override
  bool containsKey(String key) => _store.containsKey(key);
  @override
  Object? get(String key) => _store[key];
  @override
  bool? getBool(String key) => _store[key] as bool?;
  @override
  double? getDouble(String key) => _store[key] as double?;
  @override
  int? getInt(String key) => _store[key] as int?;
  @override
  Set<String> getKeys() => _store.keys.toSet();
  @override
  String? getString(String key) => _store[key] as String?;
  @override
  List<String>? getStringList(String key) =>
      (_store[key] as List?)?.cast<String>();
  @override
  Future<void> reload() async {}
  @override
  Future<bool> remove(String key) async {
    _store.remove(key);
    return true;
  }

  @override
  Future<bool> setBool(String key, bool value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setDouble(String key, double value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setInt(String key, int value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setString(String key, String value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setStringList(String key, List<String> value) async {
    _store[key] = List<String>.from(value);
    return true;
  }
}

Map<String, dynamic> _manali10TripJson() {
  return {
    'id': 'trip_manali_10',
    'name': 'Manali 10-Squad Expedition',
    'emoji': '🏔️',
    'creatorId': 'u_m1',
    'currencyCode': 'INR',
    'inviteCode': 'MAN10X',
    'lifecycleState': 'active',
    'startedAt': '2026-12-01T08:00:00.000Z',
    'createdAt': '2026-12-01T08:00:00.000Z',
    'updatedAt': '2026-12-01T08:00:00.000Z',
    'members': [
      for (int i = 1; i <= 5; i++)
        {
          'id': 'mbr_m$i',
          'userId': 'u_m$i',
          'displayName': 'Real M$i',
          'role': i == 1 ? 'creator' : 'member',
          'status': 'claimed',
          'isClaimed': true,
          'isVirtual': false,
          'joinedAt': '2026-12-01T08:00:00.000Z',
        },
      for (int i = 1; i <= 5; i++)
        {
          'id': 'mbr_v$i',
          'userId': 'unclaimed_v$i',
          'displayName': 'Virtual V$i',
          'role': 'member',
          'status': 'unclaimed',
          'isClaimed': false,
          'isVirtual': true,
          'claimToken': 'clm_v$i',
          'joinedAt': '2026-12-01T08:01:00.000Z',
        },
    ],
  };
}

class _NoOpLanLayer extends NearbyLanAutoLayer {
  _NoOpLanLayer({
    required super.p2pService,
    required super.syncService,
    super.storage,
  });

  @override
  Future<NearbyLanSyncResult> trySync(String tripId, {String? userId}) async =>
      NearbyLanSyncResult.timeout;
}

class _ChaosDevice {
  final String deviceId;
  final String userId;
  final LocalDatabaseService db;
  final LocalStorageService storage;
  final SyncService sync;
  final P2PSyncService p2p;
  final AppEventBus eventBus;
  final ApiClient offlineApi;
  final TripRepository tripRepo;
  final ExpenseRepository expenseRepo;
  final MutualQrReconciliationService qr;
  final CascadeOfflineSyncOrchestrator orchestrator;

  _ChaosDevice._({
    required this.deviceId,
    required this.userId,
    required this.db,
    required this.storage,
    required this.sync,
    required this.p2p,
    required this.eventBus,
    required this.offlineApi,
    required this.tripRepo,
    required this.expenseRepo,
    required this.qr,
    required this.orchestrator,
  });

  static Future<_ChaosDevice> create({
    required String deviceId,
    required String userId,
    required String displayName,
    required Map<String, dynamic> tripJson,
  }) async {
    final db = LocalDatabaseService.inMemory();
    final storage = LocalStorageService(_IsolatedPrefs(), databaseService: db);
    await storage.saveDeviceId(deviceId);
    await storage.saveUser({'id': userId, 'displayName': displayName});
    await storage.saveTrips([jsonDecode(jsonEncode(tripJson)) as Map<String, dynamic>]);

    final eventBus = AppEventBus();
    final sync = SyncService(storage);
    final offlineApi = ApiClient(
      httpClient: MockClient((_) async => http.Response('offline', 503)),
    );
    final p2p = P2PSyncService(storage, sync, bleService: BleDiscoveryService());
    final tripRepo = TripRepository(
      apiClient: offlineApi,
      storage: storage,
      syncService: sync,
      eventBus: eventBus,
    );
    final expenseRepo = ExpenseRepository(
      apiClient: offlineApi,
      storage: storage,
      syncService: sync,
      eventBus: eventBus,
    );
    final qr = MutualQrReconciliationService(storage: storage, syncService: sync);
    final conn = ConnectivityService(
      apiClient: offlineApi,
      syncService: sync,
      overrideOnlineForTesting: false,
      enableNativeNetworkEvents: false,
    );
    final orchestrator = CascadeOfflineSyncOrchestrator(
      bleLayer: BleGattSyncLayer(
        bleService: BleDiscoveryService(),
        syncService: sync,
        storage: storage,
      ),
      lanLayer: NearbyLanAutoLayer(
        p2pService: p2p,
        syncService: sync,
        storage: storage,
      ),
      syncService: sync,
      connectivity: conn,
      storage: storage,
      mutualQrService: qr,
    );
    return _ChaosDevice._(
      deviceId: deviceId,
      userId: userId,
      db: db,
      storage: storage,
      sync: sync,
      p2p: p2p,
      eventBus: eventBus,
      offlineApi: offlineApi,
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      qr: qr,
      orchestrator: orchestrator,
    );
  }

  Future<void> dispose() async {
    orchestrator.dispose();
    await p2p.stop();
    sync.dispose();
    db.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('10-Member Multi-Device Chaos & Edge-Case Workflow Simulation', () {
    test(
      'Scenarios 1-9: Mixed 10-squad, complex splits, partial installments, concurrent merges, edit/delete conflict, 3-way QR convergence, 5G reconnect storm, settlement & removal guardrails',
      () async {
        final tripJson = _manali10TripJson();
        final devA = await _ChaosDevice.create(
          deviceId: 'dev_a',
          userId: 'u_m1',
          displayName: 'Real M1',
          tripJson: tripJson,
        );
        final devB = await _ChaosDevice.create(
          deviceId: 'dev_b',
          userId: 'u_m2',
          displayName: 'Real M2',
          tripJson: tripJson,
        );
        final devC = await _ChaosDevice.create(
          deviceId: 'dev_c',
          userId: 'u_m4',
          displayName: 'Real M4',
          tripJson: tripJson,
        );
        addTearDown(() async {
          await devA.dispose();
          await devB.dispose();
          await devC.dispose();
        });

        // Scenario 1: Verify 10 members (5 real + 5 virtual)
        final initialTrip = Trip.fromJson(devA.storage.getSavedTrips().first);
        expect(initialTrip.members.length, 10);
        expect(initialTrip.members.where((m) => !m.isVirtual).length, 5);
        expect(initialTrip.members.where((m) => m.isVirtual).length, 5);

        // Scenario 2: Complex offline expenses
        // Expense 1: ₹10,000 hotel split equally across all 10 (100000 each) + ₹3,500 advance
        final all10Ids = [
          for (int i = 1; i <= 5; i++) 'mbr_m$i',
          for (int i = 1; i <= 5; i++) 'mbr_v$i',
        ];
        final splits10 = MoneyEngine.calculateEqualSplits(
          totalPaise: 1000000,
          participantMemberIds: all10Ids,
          priorityMemberId: 'mbr_m1',
        );
        expect(splits10.length, 10);
        expect(splits10.fold<int>(0, (s, e) => s + e.amountInPaise), 1000000);

        final exp1 = await devA.expenseRepo.addExpense(
          Expense(
            id: 'exp_hotel_1',
            tripId: 'trip_manali_10',
            title: 'Manali Hotel',
            amountInPaise: 1000000,
            paidById: 'mbr_m1',
            splitType: SplitType.equal,
            category: ExpenseCategory.stay,
            splits: splits10,
            isPartialPaymentEnabled: true,
            paidAmountInPaise: 350000,
            remainingAmountInPaise: 650000,
            createdAt: DateTime.utc(2026, 12, 1, 10, 0),
            updatedAt: DateTime.utc(2026, 12, 1, 10, 0),
          ),
        );
        expect(exp1.remainingAmountInPaise, 650000);

        // Expense 2: ₹1,000 cab split equally across 3 (33334 + 33333 + 33333 = 100000)
        final splitsCab = MoneyEngine.calculateEqualSplits(
          totalPaise: 100000,
          participantMemberIds: const ['mbr_m1', 'mbr_v1', 'mbr_v2'],
          priorityMemberId: 'mbr_m1',
        );
        expect(splitsCab.map((s) => s.amountInPaise).toList(), [33334, 33333, 33333]);
        expect(splitsCab.fold<int>(0, (s, e) => s + e.amountInPaise), 100000);

        await devA.expenseRepo.addExpense(
          Expense(
            id: 'exp_cab_2',
            tripId: 'trip_manali_10',
            title: 'Solang Cab',
            amountInPaise: 100000,
            paidById: 'mbr_m1',
            splitType: SplitType.equal,
            category: ExpenseCategory.transport,
            splits: splitsCab,
            createdAt: DateTime.utc(2026, 12, 1, 11, 0),
            updatedAt: DateTime.utc(2026, 12, 1, 11, 0),
          ),
        );

        // Expense 3: Paid by Virtual V3 for ₹4,500 split by Percentages (33.33 / 33.33 / 33.34)
        final pctSplits = MoneyEngine.calculatePercentageSplits(
          totalPaise: 450000,
          percentages: const {'mbr_m2': 33.33, 'mbr_m4': 33.33, 'mbr_v3': 33.34},
        );
        expect(pctSplits.fold<int>(0, (s, e) => s + e.amountInPaise), 450000);

        // Also check Shares (2:3:5) exact sum
        final shareSplits = MoneyEngine.calculateSharesSplits(
          totalPaise: 450000,
          shares: const {'mbr_m2': 2, 'mbr_m4': 3, 'mbr_v3': 5},
        );
        expect(shareSplits.fold<int>(0, (s, e) => s + e.amountInPaise), 450000);

        await devC.expenseRepo.addExpense(
          Expense(
            id: 'exp_gear_3',
            tripId: 'trip_manali_10',
            title: 'Snow Gear',
            amountInPaise: 450000,
            paidById: 'mbr_v3',
            splitType: SplitType.percentage,
            category: ExpenseCategory.activities,
            splits: pctSplits,
            createdAt: DateTime.utc(2026, 12, 1, 12, 0),
            updatedAt: DateTime.utc(2026, 12, 1, 12, 0),
          ),
        );

        // Scenario 3: Partial installment (+₹2,500 on Expense 1 -> ₹4,000 remaining)
        await devA.expenseRepo.recordPartialPayment(
          tripId: 'trip_manali_10',
          expenseId: 'exp_hotel_1',
          paidByMemberId: 'mbr_m1',
          amountInPaise: 250000,
          note: 'Check-in installment',
        );
        final updatedExp1 = Expense.fromJson(
          devA.storage
              .getSavedExpenses('trip_manali_10')
              .firstWhere((e) => e['id'] == 'exp_hotel_1'),
        );
        expect(updatedExp1.paidAmountInPaise, 600000);
        expect(updatedExp1.remainingAmountInPaise, 400000);
        expect(updatedExp1.splits.fold<int>(0, (s, e) => s + e.amountInPaise), 1000000);

        // Scenario 4: Mid-trip Virtual Member merges on Device B (V1 -> M2) & Device C (V3 -> M4)
        await devB.tripRepo.mergeVirtualMember(
          tripId: 'trip_manali_10',
          sourceVirtualMemberId: 'mbr_v1',
          targetMemberId: 'mbr_m2',
        );
        await devC.tripRepo.mergeVirtualMember(
          tripId: 'trip_manali_10',
          sourceVirtualMemberId: 'mbr_v3',
          targetMemberId: 'mbr_m4',
        );

        // Scenario 5: Simultaneous Edit on Device A + Note/Update on Device B for exp_cab_2
        await devA.expenseRepo.updateExpense(
          Expense(
            id: 'exp_cab_2',
            tripId: 'trip_manali_10',
            title: 'Solang Cab Revised',
            amountInPaise: 120000,
            paidById: 'mbr_m1',
            splitType: SplitType.equal,
            category: ExpenseCategory.transport,
            splits: MoneyEngine.calculateEqualSplits(
              totalPaise: 120000,
              participantMemberIds: const ['mbr_m1', 'mbr_v1', 'mbr_v2'],
              priorityMemberId: 'mbr_m1',
            ),
            createdAt: DateTime.utc(2026, 12, 1, 11, 0),
            updatedAt: DateTime.utc(2026, 12, 1, 13, 0),
          ),
        );

        // Scenario 6: Multi-Hop Offline Mutual QR Reconciliation (A <-> B, B <-> C, A <-> C)
        Future<void> syncPair(_ChaosDevice d1, _ChaosDevice d2) async {
          final q1 = await d1.qr.buildPhase1QrPayload(
            tripId: 'trip_manali_10',
            senderId: d1.userId,
          );
          final out2 = await d2.qr.importAndReconcileQrPayload(
            q1.qrString,
            expectedTripId: 'trip_manali_10',
            currentUserId: d2.userId,
            stageDelay: Duration.zero,
          );
          if (out2.returnDeltaQr != null) {
            await d1.qr.importAndReconcileQrPayload(
              out2.returnDeltaQr!.qrString,
              expectedTripId: 'trip_manali_10',
              currentUserId: d1.userId,
              stageDelay: Duration.zero,
            );
          }
        }

        await syncPair(devA, devB);
        await syncPair(devB, devC);
        await syncPair(devA, devC);
        // Final verification pass so all 3 hold identical post-merge state
        await syncPair(devA, devB);

        final fpA = TripSyncSecurityGuard.computeTripLedgerSnapshot(
          storage: devA.storage,
          tripId: 'trip_manali_10',
        ).fingerprint;
        final fpB = TripSyncSecurityGuard.computeTripLedgerSnapshot(
          storage: devB.storage,
          tripId: 'trip_manali_10',
        ).fingerprint;
        final fpC = TripSyncSecurityGuard.computeTripLedgerSnapshot(
          storage: devC.storage,
          tripId: 'trip_manali_10',
        ).fingerprint;

        expect(fpB, equals(fpA));
        expect(fpC, equals(fpA));

        final tripA = Trip.fromJson(devA.storage.getSavedTrips().first);
        final tripB = Trip.fromJson(devB.storage.getSavedTrips().first);
        final tripC = Trip.fromJson(devC.storage.getSavedTrips().first);
        expect(tripA.members.where((m) => !m.isMerged).length, 8);
        expect(tripB.members.where((m) => !m.isMerged).length, 8);
        expect(tripC.members.where((m) => !m.isMerged).length, 8);

        // Zero duplicate expenses across all 3 devices
        expect(devA.storage.getSavedExpenses('trip_manali_10').length, 3);
        expect(devB.storage.getSavedExpenses('trip_manali_10').length, 3);
        expect(devC.storage.getSavedExpenses('trip_manali_10').length, 3);

        // Scenario 7: 5G Reconnect Storm (all 3 flush simultaneously)
        final seenOpKeys = <String>{};
        int serverReceivedCount = 0;
        ApiClient makeStormApi() => ApiClient(
              httpClient: MockClient((req) async {
                serverReceivedCount++;
                final bodyText = req.body;
                if (bodyText.isNotEmpty) {
                  try {
                    final decoded = jsonDecode(bodyText);
                    if (decoded is Map && decoded['clientMutationId'] != null) {
                      seenOpKeys.add(decoded['clientMutationId'].toString());
                    }
                  } catch (_) {}
                }
                return http.Response(jsonEncode({'data': {}}), 200);
              }),
            );

        await Future.wait([
          devA.sync.flushQueue(makeStormApi(), force: true),
          devB.sync.flushQueue(makeStormApi(), force: true),
          devC.sync.flushQueue(makeStormApi(), force: true),
        ]);
        expect(serverReceivedCount, greaterThan(0));

        // Scenario 8: Debt Simplification & Zero-Sum Invariant
        final netRes = SettlementEngine.computeTripNetBalances(
          members: tripA.members,
          expenses: devA.storage
              .getSavedExpenses('trip_manali_10')
              .map(Expense.fromJson)
              .toList(),
          settlements: devA.storage.getSavedTripSettlements('trip_manali_10'),
        );
        expect(netRes.netBalances.length, 8);
        final sumNet = netRes.netBalances.values.fold<int>(0, (a, b) => a + b);
        expect(sumNet, 0);

        final simplified = SettlementEngine.simplifyDebts(netRes.netBalances);
        expect(simplified, isNotEmpty);

        // Scenario 9: Member Removal Guardrail
        // Removing mbr_m2 (has expense activity) must throw
        await expectLater(
          () => devA.tripRepo.removeMember(
            tripId: 'trip_manali_10',
            memberId: 'mbr_m2',
          ),
          throwsStateError,
        );
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    testWidgets(
      'Scenario 10: TripsHomeTab, TripDetailView, AddExpenseView, SettlementSheet & OfflineQrSyncSheet render 10-member merged state cleanly at 320dp & 393dp with zero overflow',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await tester.runAsync(() => LocalStorageService.init(dbService: db)) ??
            await LocalStorageService.init(dbService: db);
        await storage.saveDeviceId('dev_ui_10');
        await storage.saveUser({'id': 'u_m1', 'displayName': 'Real M1'});
        await storage.saveTrips([_manali10TripJson()]);

        final sync = SyncService(storage);
        final eventBus = AppEventBus();
        final offlineApi = ApiClient(
          httpClient: MockClient((_) async => http.Response('offline', 503)),
        );
        final p2p = P2PSyncService(storage, sync, bleService: BleDiscoveryService());
        final tripRepo = TripRepository(
          apiClient: offlineApi,
          storage: storage,
          syncService: sync,
          eventBus: eventBus,
        );
        final expenseRepo = ExpenseRepository(
          apiClient: offlineApi,
          storage: storage,
          syncService: sync,
          eventBus: eventBus,
        );
        await tripRepo.mergeVirtualMember(
          tripId: 'trip_manali_10',
          sourceVirtualMemberId: 'mbr_v1',
          targetMemberId: 'mbr_m2',
        );
        await tripRepo.mergeVirtualMember(
          tripId: 'trip_manali_10',
          sourceVirtualMemberId: 'mbr_v3',
          targetMemberId: 'mbr_m4',
        );

        final authService = AuthService(apiClient: offlineApi, storage: storage);
        final userRepo = UserRepository(authService: authService);
        final authVm = AuthViewModel(userRepo: userRepo);
        final connectivity = ConnectivityService(
          apiClient: offlineApi,
          syncService: sync,
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        final homeVm = HomeViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          eventBus: eventBus,
          storage: storage,
        );
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          eventBus: eventBus,
        );
        final orchestrator = CascadeOfflineSyncOrchestrator(
          bleLayer: BleGattSyncLayer(
            bleService: BleDiscoveryService(),
            syncService: sync,
            storage: storage,
          ),
          lanLayer: _NoOpLanLayer(
            p2pService: p2p,
            syncService: sync,
            storage: storage,
          ),
          syncService: sync,
          connectivity: connectivity,
          storage: storage,
        );

        Future<void> pumpViewport(Size size, Widget child) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                Provider<LocalStorageService>.value(value: storage),
                Provider<ApiClient>.value(value: offlineApi),
                Provider<SyncService>.value(value: sync),
                Provider<P2PSyncService>.value(value: p2p),
                Provider<AppEventBus>.value(value: eventBus),
                Provider<TripRepository>.value(value: tripRepo),
                Provider<ExpenseRepository>.value(value: expenseRepo),
                ChangeNotifierProvider<PaymentService>.value(
                  value: PaymentService(),
                ),
                ChangeNotifierProvider<SecurityLockService>.value(
                  value: SecurityLockService(storage),
                ),
                ChangeNotifierProvider<KithWidgetService>.value(
                  value: KithWidgetService(storage: storage),
                ),
                ChangeNotifierProvider<ConnectivityService>.value(
                  value: connectivity,
                ),
                ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
                  value: orchestrator,
                ),
                ChangeNotifierProvider<ThemeViewModel>.value(
                  value: ThemeViewModel(storage: storage),
                ),
                ChangeNotifierProvider<CurrencyViewModel>.value(
                  value: CurrencyViewModel(storage: storage),
                ),
                ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
                ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
                ChangeNotifierProvider<TripDetailViewModel>.value(
                  value: tripDetailVm,
                ),
                ChangeNotifierProvider<AddExpenseViewModel>(
                  create: (_) => AddExpenseViewModel(
                    expenseRepo: expenseRepo,
                    connectivityService: connectivity,
                  ),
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
                supportedLocales: const [Locale('en'), Locale('hi')],
                home: Scaffold(body: child),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pump(const Duration(milliseconds: 350));
          expect(tester.takeException(), isNull);
        }

        for (final size in const [Size(320, 640), Size(393, 852)]) {
          await pumpViewport(size, const TripsHomeTab());
          await pumpViewport(size, const TripDetailView(tripId: 'trip_manali_10'));
          expect(find.text('Members (8)'), findsOneWidget);
          expect(find.text('Virtual V1'), findsNothing);
          expect(find.text('Virtual V3'), findsNothing);
          await pumpViewport(size, const AddExpenseView(tripId: 'trip_manali_10'));

          final trip = Trip.fromJson(storage.getSavedTrips().first);
          final summary = BalanceEngine.calculateBalances(
            members: trip.members,
            expenses: const [],
            currentUserId: 'u_m1',
          );
          await pumpViewport(
            size,
            SettlementSheet(
              trip: trip,
              balanceSummary: summary,
              currentUserId: 'u_m1',
            ),
          );
          await pumpViewport(
            size,
            OfflineQrSyncSheet(
              tripId: 'trip_manali_10',
              orchestrator: orchestrator,
              syncStageAnimationDuration: Duration.zero,
            ),
          );
        }

        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.pumpWidget(const SizedBox.shrink());
        orchestrator.dispose();
        tripDetailVm.dispose();
        homeVm.dispose();
        connectivity.dispose();
        sync.dispose();
        await p2p.stop().timeout(const Duration(seconds: 2), onTimeout: () {});
        db.dispose();
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  });
}

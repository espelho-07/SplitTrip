// ignore_for_file: lines_longer_than_80_chars

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/config/app_config.dart';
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
import 'package:kith_app/data/sync/mutual_qr_reconciliation_service.dart';
import 'package:kith_app/data/sync/trip_sync_security_guard.dart';
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';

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

Map<String, dynamic> _buildThreeMemberTripJson() => {
      'id': 'trip-vma-1',
      'name': 'Goa Merge Test',
      'emoji': '🌴',
      'creatorId': 'u_dp',
      'currencyCode': 'INR',
      'inviteCode': 'VMA123',
      'lifecycleState': 'active',
      'startedAt': '2026-12-01T08:00:00.000Z',
      'createdAt': '2026-12-01T08:00:00.000Z',
      'updatedAt': '2026-12-01T08:00:00.000Z',
      'members': [
        {
          'id': 'mbr_dp',
          'userId': 'u_dp',
          'displayName': 'Dp',
          'role': 'creator',
          'status': 'claimed',
          'isClaimed': true,
          'isVirtual': false,
          'joinedAt': '2026-12-01T08:00:00.000Z',
        },
        {
          'id': 'mbr_neel',
          'userId': 'u_neel',
          'displayName': 'Neel',
          'role': 'member',
          'status': 'claimed',
          'isClaimed': true,
          'isVirtual': false,
          'joinedAt': '2026-12-01T08:00:00.000Z',
        },
        {
          'id': 'mbr_rand',
          'userId': 'unclaimed_rand01',
          'displayName': 'Rand',
          'role': 'member',
          'status': 'unclaimed',
          'isClaimed': false,
          'isVirtual': true,
          'claimToken': 'clm_rand01',
          'joinedAt': '2026-12-01T08:05:00.000Z',
        },
      ],
    };

Map<String, dynamic> _buildThreeWayExpenseJson() => {
      'id': 'exp_vma_1',
      'tripId': 'trip-vma-1',
      'title': 'Beach Shack Dinner',
      'amountInPaise': 90000,
      'paidById': 'mbr_rand',
      'paidByMemberId': 'mbr_rand',
      'splitType': 'equal',
      'splits': [
        {'memberId': 'mbr_dp', 'amountInPaise': 30000},
        {'memberId': 'mbr_neel', 'amountInPaise': 30000},
        {'memberId': 'mbr_rand', 'amountInPaise': 30000},
      ],
      'isPartialPaymentEnabled': true,
      'paidAmountInPaise': 90000,
      'remainingAmountInPaise': 0,
      'partialPayments': [
        {
          'id': 'pp_vma_1',
          'expenseId': 'exp_vma_1',
          'tripId': 'trip-vma-1',
          'paidByMemberId': 'mbr_rand',
          'amountInPaise': 90000,
          'paidAt': '2026-12-01T09:00:00.000Z',
          'createdAt': '2026-12-01T09:00:00.000Z',
        },
      ],
      'createdAt': '2026-12-01T09:00:00.000Z',
      'updatedAt': '2026-12-01T09:00:00.000Z',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    '1. Atomic local mergeVirtualMember remaps expenses, merges splits without paise drift, deletes self-settlements, tombstones source, and enqueues MERGE_VIRTUAL_MEMBER',
    () async {
      final dbA = LocalDatabaseService.inMemory();
      final storageA = LocalStorageService(_IsolatedPrefs(), databaseService: dbA);
      await storageA.saveDeviceId('dev-dp');
      await storageA.saveUser({'id': 'u_dp', 'displayName': 'Dp'});
      await storageA.saveTrips([_buildThreeMemberTripJson()]);
      await storageA.saveExpenses('trip-vma-1', [_buildThreeWayExpenseJson()]);
      await storageA.saveTripSettlements('trip-vma-1', [
        {
          'id': 'stl_self_1',
          'tripId': 'trip-vma-1',
          'fromMemberId': 'mbr_rand',
          'toMemberId': 'mbr_neel',
          'amountInPaise': 10000,
          'status': 'paid',
          'isSettled': true,
          'createdAt': '2026-12-01T09:30:00.000Z',
        },
      ]);

      final syncA = SyncService(storageA);
      final offlineApi = ApiClient(
        httpClient: MockClient((_) async => http.Response('offline', 503)),
      );
      final repoA = TripRepository(
        apiClient: offlineApi,
        storage: storageA,
        syncService: syncA,
      );

      final mergedTrip = await repoA.mergeVirtualMember(
        tripId: 'trip-vma-1',
        sourceVirtualMemberId: 'mbr_rand',
        targetMemberId: 'mbr_neel',
      );

      final activeMembers = mergedTrip.members.where((m) => !m.isMerged).toList();
      expect(activeMembers.map((m) => m.id).toSet(), equals({'mbr_dp', 'mbr_neel'}));
      expect(activeMembers.length, 2);

      final tombstone = mergedTrip.members.firstWhere((m) => m.id == 'mbr_rand');
      expect(tombstone.isMerged, isTrue);
      expect(tombstone.mergedIntoMemberId, 'mbr_neel');
      expect(tombstone.claimToken, isNull);

      final savedExpenses = storageA.getSavedExpenses('trip-vma-1');
      expect(savedExpenses.length, 1);
      expect(savedExpenses.first['paidById'], 'mbr_neel');

      final splits = savedExpenses.first['splits'] as List<dynamic>;
      expect(splits.length, 2);
      final dpSplit = splits.firstWhere((s) => s['memberId'] == 'mbr_dp')['amountInPaise'];
      final neelSplit = splits.firstWhere((s) => s['memberId'] == 'mbr_neel')['amountInPaise'];
      expect(dpSplit, 30000);
      expect(neelSplit, 60000);
      expect((dpSplit as int) + (neelSplit as int), 90000);

      // Self-settlement (mbr_neel -> mbr_neel) was cleaned up
      expect(storageA.getSavedTripSettlements('trip-vma-1'), isEmpty);

      // Outbox has idempotent MERGE_VIRTUAL_MEMBER mutation
      final mergeMut = syncA
          .getAllMutations()
          .where((m) => m.type == MutationType.mergeVirtualMember)
          .toList();
      expect(mergeMut.length, 1);
      expect(mergeMut.first.payload['sourceMemberId'], 'mbr_rand');
      expect(mergeMut.first.payload['targetMemberId'], 'mbr_neel');

      syncA.dispose();
      dbA.dispose();
    },
  );

  test(
    '2. Cloud Delta Pull converges Device B to identical 2 active members, merged splits, balances, and LEDGER-XXXXXX (A = B)',
    () async {
      final dbA = LocalDatabaseService.inMemory();
      final dbB = LocalDatabaseService.inMemory();
      final storageA = LocalStorageService(_IsolatedPrefs(), databaseService: dbA);
      final storageB = LocalStorageService(_IsolatedPrefs(), databaseService: dbB);

      await storageA.saveDeviceId('dev-dp');
      await storageB.saveDeviceId('dev-neel');
      await storageA.saveUser({'id': 'u_dp', 'displayName': 'Dp'});
      await storageB.saveUser({'id': 'u_neel', 'displayName': 'Neel'});

      await storageA.saveTrips([_buildThreeMemberTripJson()]);
      await storageB.saveTrips([_buildThreeMemberTripJson()]);
      await storageA.saveExpenses('trip-vma-1', [_buildThreeWayExpenseJson()]);
      await storageB.saveExpenses('trip-vma-1', [_buildThreeWayExpenseJson()]);

      final syncA = SyncService(storageA);
      final syncB = SyncService(storageB);
      final offlineApi = ApiClient(
        httpClient: MockClient((_) async => http.Response('offline', 503)),
      );
      final repoA = TripRepository(
        apiClient: offlineApi,
        storage: storageA,
        syncService: syncA,
      );

      final mergedTripA = await repoA.mergeVirtualMember(
        tripId: 'trip-vma-1',
        sourceVirtualMemberId: 'mbr_rand',
        targetMemberId: 'mbr_neel',
      );

      // Simulate server returning merged trip + remapped expense during Device B pullTripDelta
      final serverApiForB = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/trips/trip-vma-1')) {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'data': {
                    'trip': mergedTripA.toJson(),
                    'expenses': storageA.getSavedExpenses('trip-vma-1'),
                    'settlements': const [],
                    'revision': 2,
                  },
                }),
              ),
              200,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('{}', 200);
        }),
      );

      await syncB.pullTripDelta('trip-vma-1', apiClient: serverApiForB);

      final tripB = Trip.fromJson(storageB.getSavedTrips().first);
      final activeMembersB = tripB.members.where((m) => !m.isMerged).toList();
      expect(activeMembersB.map((m) => m.id).toSet(), equals({'mbr_dp', 'mbr_neel'}));
      expect(activeMembersB.length, 2);

      final snapA = TripSyncSecurityGuard.computeTripLedgerSnapshot(
        storage: storageA,
        tripId: 'trip-vma-1',
      );
      final snapB = TripSyncSecurityGuard.computeTripLedgerSnapshot(
        storage: storageB,
        tripId: 'trip-vma-1',
      );
      expect(snapB.fingerprint, equals(snapA.fingerprint));

      final netB = SettlementEngine.computeTripNetBalances(
        members: tripB.members,
        expenses: storageB.getSavedExpenses('trip-vma-1').map(Expense.fromJson).toList(),
      );
      expect(netB.netBalances.containsKey('mbr_rand'), isFalse);
      expect(netB.netBalances['mbr_dp'], -30000);
      expect(netB.netBalances['mbr_neel'], 30000);

      syncA.dispose();
      syncB.dispose();
      dbA.dispose();
      dbB.dispose();
    },
  );

  test(
    '3. Offline Mutual QR sync propagates MERGE_VIRTUAL_MEMBER from Device A to Device B and converges A = B',
    () async {
      final dbA = LocalDatabaseService.inMemory();
      final dbB = LocalDatabaseService.inMemory();
      final storageA = LocalStorageService(_IsolatedPrefs(), databaseService: dbA);
      final storageB = LocalStorageService(_IsolatedPrefs(), databaseService: dbB);

      await storageA.saveDeviceId('dev-dp');
      await storageB.saveDeviceId('dev-neel');
      await storageA.saveUser({'id': 'u_dp', 'displayName': 'Dp'});
      await storageB.saveUser({'id': 'u_neel', 'displayName': 'Neel'});

      await storageA.saveTrips([_buildThreeMemberTripJson()]);
      await storageB.saveTrips([_buildThreeMemberTripJson()]);
      await storageA.saveExpenses('trip-vma-1', [_buildThreeWayExpenseJson()]);
      await storageB.saveExpenses('trip-vma-1', [_buildThreeWayExpenseJson()]);

      final syncA = SyncService(storageA);
      final syncB = SyncService(storageB);
      final offlineApi = ApiClient(
        httpClient: MockClient((_) async => http.Response('offline', 503)),
      );
      final repoA = TripRepository(
        apiClient: offlineApi,
        storage: storageA,
        syncService: syncA,
      );

      await repoA.mergeVirtualMember(
        tripId: 'trip-vma-1',
        sourceVirtualMemberId: 'mbr_rand',
        targetMemberId: 'mbr_neel',
      );

      final qrA = MutualQrReconciliationService(storage: storageA, syncService: syncA);
      final qrB = MutualQrReconciliationService(storage: storageB, syncService: syncB);

      final payloadA = await qrA.buildPhase1QrPayload(
        tripId: 'trip-vma-1',
        senderId: 'u_dp',
      );
      final outcomeB = await qrB.importAndReconcileQrPayload(
        payloadA.qrString,
        expectedTripId: 'trip-vma-1',
        currentUserId: 'u_neel',
        stageDelay: Duration.zero,
      );

      final tripB = Trip.fromJson(storageB.getSavedTrips().first);
      final activeMembersB = tripB.members.where((m) => !m.isMerged).toList();
      expect(activeMembersB.length, 2);
      expect(activeMembersB.map((m) => m.id).toSet(), equals({'mbr_dp', 'mbr_neel'}));

      final snapA = TripSyncSecurityGuard.computeTripLedgerSnapshot(
        storage: storageA,
        tripId: 'trip-vma-1',
      );
      expect(outcomeB.localFingerprint, equals(snapA.fingerprint));

      final netB = SettlementEngine.computeTripNetBalances(
        members: tripB.members,
        expenses: storageB.getSavedExpenses('trip-vma-1').map(Expense.fromJson).toList(),
      );
      expect(netB.netBalances.containsKey('mbr_rand'), isFalse);
      expect(netB.netBalances['mbr_dp'], -30000);
      expect(netB.netBalances['mbr_neel'], 30000);

      syncA.dispose();
      syncB.dispose();
      dbA.dispose();
      dbB.dispose();
    },
  );

  testWidgets(
    '4. TripDetailView immediately removes Rand VIRTUAL and updates Members (3) -> Members (2) after merge',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);
      await storage.saveDeviceId('dev-dp-ui');
      await storage.saveUser({'id': 'u_dp', 'displayName': 'Dp'});
      await storage.saveTrips([_buildThreeMemberTripJson()]);
      await storage.saveExpenses('trip-vma-1', [_buildThreeWayExpenseJson()]);

      final eventBus = AppEventBus();
      final syncService = SyncService(storage);
      final offlineApi = ApiClient(
        httpClient: MockClient((_) async => http.Response('offline', 503)),
      );
      final p2pService = P2PSyncService(
        storage,
        syncService,
        bleService: BleDiscoveryService(),
      );
      final tripRepo = TripRepository(
        apiClient: offlineApi,
        storage: storage,
        syncService: syncService,
        eventBus: eventBus,
      );
      final expenseRepo = ExpenseRepository(
        apiClient: offlineApi,
        storage: storage,
        syncService: syncService,
        eventBus: eventBus,
      );
      final authService = AuthService(apiClient: offlineApi, storage: storage);
      final userRepo = UserRepository(authService: authService);
      final authVm = AuthViewModel(userRepo: userRepo);
      final connectivity = ConnectivityService(
        apiClient: offlineApi,
        syncService: syncService,
        overrideOnlineForTesting: false,
        enableNativeNetworkEvents: false,
      );
      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        eventBus: eventBus,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: storage),
            Provider<ApiClient>.value(value: offlineApi),
            Provider<SyncService>.value(value: syncService),
            Provider<P2PSyncService>.value(value: p2pService),
            Provider<AppEventBus>.value(value: eventBus),
            Provider<TripRepository>.value(value: tripRepo),
            Provider<ExpenseRepository>.value(value: expenseRepo),
            ChangeNotifierProvider<PaymentService>.value(value: PaymentService()),
            ChangeNotifierProvider<SecurityLockService>.value(
              value: SecurityLockService(storage),
            ),
            ChangeNotifierProvider<KithWidgetService>.value(
              value: KithWidgetService(storage: storage),
            ),
            ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
            ChangeNotifierProvider<ThemeViewModel>.value(value: ThemeViewModel(storage: storage)),
            ChangeNotifierProvider<CurrencyViewModel>.value(
              value: CurrencyViewModel(storage: storage),
            ),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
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
            home: const TripDetailView(tripId: 'trip-vma-1'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Members (3)'), findsOneWidget);
      expect(find.text('Rand'), findsOneWidget);
      expect(find.text('VIRTUAL'), findsOneWidget);

      await tripDetailVm.mergeMembers(
        sourceMemberId: 'mbr_rand',
        canonicalMemberId: 'mbr_neel',
        currentUserId: 'u_dp',
      );
      await tester.pumpAndSettle();

      expect(find.text('Members (2)'), findsOneWidget);
      expect(find.text('Members (3)'), findsNothing);
      expect(find.text('Rand'), findsNothing);
      expect(find.text('VIRTUAL'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      tripDetailVm.dispose();
      connectivity.dispose();
      syncService.dispose();
      await p2pService.stop();
      db.dispose();
    },
  );
}

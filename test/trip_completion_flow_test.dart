// ignore_for_file: lines_longer_than_80_chars

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/mutual_qr_reconciliation_service.dart';
import 'package:kith_app/domain/engine/money_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/trip_sync_status.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_completion_sheet.dart';

class _MemPrefs implements SharedPreferences {
  final Map<String, Object> _data = <String, Object>{};
  @override
  Future<bool> clear() async {
    _data.clear();
    return true;
  }

  @override
  Future<bool> commit() async => true;
  @override
  bool containsKey(String key) => _data.containsKey(key);
  @override
  Object? get(String key) => _data[key];
  @override
  bool? getBool(String key) => _data[key] as bool?;
  @override
  double? getDouble(String key) => _data[key] as double?;
  @override
  int? getInt(String key) => _data[key] as int?;
  @override
  Set<String> getKeys() => _data.keys.toSet();
  @override
  String? getString(String key) => _data[key] as String?;
  @override
  List<String>? getStringList(String key) => _data[key] as List<String>?;
  @override
  Future<void> reload() async {}
  @override
  Future<bool> remove(String key) async {
    _data.remove(key);
    return true;
  }

  @override
  Future<bool> setBool(String key, bool value) async {
    _data[key] = value;
    return true;
  }

  @override
  Future<bool> setDouble(String key, double value) async {
    _data[key] = value;
    return true;
  }

  @override
  Future<bool> setInt(String key, int value) async {
    _data[key] = value;
    return true;
  }

  @override
  Future<bool> setString(String key, String value) async {
    _data[key] = value;
    return true;
  }

  @override
  Future<bool> setStringList(String key, List<String> value) async {
    _data[key] = value;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _tripSeed() => {
      'id': 'trip_hybrid_1',
      'name': 'Spiti Valley Run',
      'emoji': '🏔️',
      'creatorId': 'u_host',
      'inviteCode': 'SPITI9',
      'currencyCode': 'INR',
      'lifecycleState': 'active',
      'syncSecret':
          '6677889900aabbccddeeff00112233445566778899aabbccddeeff0011223344',
      'revision': 2,
      'startedAt': '2026-12-01T09:00:00.000Z',
      'updatedAt': '2026-12-01T09:00:00.000Z',
      'members': [
        {
          'id': 'mbr_host',
          'tripId': 'trip_hybrid_1',
          'userId': 'u_host',
          'displayName': 'Aarav (Host)',
          'role': 'creator',
          'status': 'active',
          'isVirtual': false,
        },
        {
          'id': 'mbr_f1',
          'tripId': 'trip_hybrid_1',
          'userId': 'u_f1',
          'displayName': 'Kabir',
          'role': 'member',
          'status': 'active',
          'isVirtual': false,
        },
        {
          'id': 'mbr_lost',
          'tripId': 'trip_hybrid_1',
          'userId': 'u_lost',
          'displayName': 'Rohan (Lost Phone)',
          'role': 'member',
          'status': 'active',
          'isVirtual': false,
        },
      ],
    };

TripSyncStatus _unsyncedStatus() => TripSyncStatus(
      tripId: 'trip_hybrid_1',
      tripName: 'Spiti Valley Run',
      currentRevision: 2,
      lifecycleState: 'active',
      isFullySynced: false,
      canCompleteNormally: false,
      totalParticipants: 3,
      syncedParticipantsCount: 1,
      unsyncedParticipantsCount: 2,
      participants: const [
        ParticipantSyncInfo(
          memberId: 'mbr_host',
          userId: 'u_host',
          displayName: 'Aarav (Host)',
          isCreator: true,
          isCurrentUser: true,
          isOnline: true,
          syncStatus: ParticipantSyncState.synced,
        ),
        ParticipantSyncInfo(
          memberId: 'mbr_f1',
          userId: 'u_f1',
          displayName: 'Kabir',
          isOnline: false,
          syncStatus: ParticipantSyncState.offline,
          pendingCount: 1,
        ),
        ParticipantSyncInfo(
          memberId: 'mbr_lost',
          userId: 'u_lost',
          displayName: 'Rohan (Lost Phone)',
          isOnline: false,
          syncStatus: ParticipantSyncState.offline,
          pendingCount: 1,
        ),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Smart Hybrid Trip Completion Flow', () {
    testWidgets(
      '1. Offline Host Sweep: owner scans 1 friend QR, skips 1 lost-account member, and generates Final Master QR',
      (tester) async {
        final hostDb = LocalDatabaseService.inMemory();
        final hostStorage = LocalStorageService(_MemPrefs(), databaseService: hostDb);
        await hostStorage.saveDeviceId('dev_host');
        await hostStorage.saveUser({'id': 'u_host', 'displayName': 'Aarav (Host)'});
        await hostStorage.saveTrips([_tripSeed()]);

        final f1Db = LocalDatabaseService.inMemory();
        final f1Storage = LocalStorageService(_MemPrefs(), databaseService: f1Db);
        await f1Storage.saveDeviceId('dev_f1');
        await f1Storage.saveUser({'id': 'u_f1', 'displayName': 'Kabir'});
        await f1Storage.saveTrips([_tripSeed()]);

        final f1Sync = SyncService(f1Storage);
        final offlineApi = ApiClient(
          httpClient: MockClient((_) async => http.Response('offline', 503)),
        );
        final f1ExpRepo = ExpenseRepository(
          apiClient: offlineApi,
          storage: f1Storage,
          syncService: f1Sync,
        );
        await f1ExpRepo.addExpense(
          Expense(
            id: 'exp_spiti_fuel',
            tripId: 'trip_hybrid_1',
            title: 'Kaza Diesel',
            amountInPaise: 300000,
            paidById: 'mbr_f1',
            splitType: SplitType.equal,
            category: ExpenseCategory.transport,
            splits: MoneyEngine.calculateEqualSplits(
              totalPaise: 300000,
              participantMemberIds: const ['mbr_host', 'mbr_f1', 'mbr_lost'],
              priorityMemberId: 'mbr_f1',
            ),
            createdAt: DateTime.utc(2026, 12, 1, 14, 0),
            updatedAt: DateTime.utc(2026, 12, 1, 14, 0),
          ),
        );
        final f1Qr = await MutualQrReconciliationService(
          storage: f1Storage,
          syncService: f1Sync,
        ).buildPhase1QrPayload(tripId: 'trip_hybrid_1', senderId: 'u_f1');

        final hostSync = SyncService(hostStorage);
        final hostEventBus = AppEventBus();
        final hostTripRepo = TripRepository(
          apiClient: offlineApi,
          storage: hostStorage,
          syncService: hostSync,
          eventBus: hostEventBus,
        );
        final hostExpRepo = ExpenseRepository(
          apiClient: offlineApi,
          storage: hostStorage,
          syncService: hostSync,
          eventBus: hostEventBus,
        );
        final connectivity = ConnectivityService(
          apiClient: offlineApi,
          syncService: hostSync,
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        final authVm = AuthViewModel(
          userRepo: UserRepository(
            authService: AuthService(apiClient: offlineApi, storage: hostStorage),
          ),
        );
        await authVm.initSession();
        final homeVm = HomeViewModel(
          tripRepo: hostTripRepo,
          expenseRepo: hostExpRepo,
          eventBus: hostEventBus,
          storage: hostStorage,
        );
        final detailVm = TripDetailViewModel(
          tripRepo: hostTripRepo,
          expenseRepo: hostExpRepo,
          eventBus: hostEventBus,
        );

        Future<void> Function(String rawCode)? capturedOnDetect;

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: hostStorage),
              Provider<SyncService>.value(value: hostSync),
              Provider<TripRepository>.value(value: hostTripRepo),
              ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: detailVm),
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
                body: TripCompletionSheet(
                  tripId: 'trip_hybrid_1',
                  initialSyncStatus: _unsyncedStatus(),
                  scannerBuilder: (_, onDetect) {
                    capturedOnDetect = onDetect;
                    return const SizedBox(key: ValueKey('mock-qr-scanner'));
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text("Scan Friends' QRs to Merge"), findsOneWidget);
        await tester.tap(find.text("Scan Friends' QRs to Merge"));
        await tester.pumpAndSettle();

        // Tap Scan QR for Kabir and deliver Kabir's signed offline QR
        await tester.tap(find.text('Scan QR').first);
        await tester.pumpAndSettle();
        expect(capturedOnDetect, isNotNull);
        await capturedOnDetect!(f1Qr.qrString);
        await tester.pumpAndSettle();

        // Host now has Kabir's offline expense merged
        final mergedExpenses = hostStorage.getSavedExpenses('trip_hybrid_1');
        expect(mergedExpenses.length, 1);
        expect(mergedExpenses.first['id'], 'exp_spiti_fuel');

        // Skip Rohan (Lost Phone) -> transitions to Final Master QR
        await tester.tap(find.text('Skip Member').first);
        await tester.pumpAndSettle();

        expect(find.text('Final Master QR'), findsOneWidget);
        expect(find.byType(QrImageView), findsOneWidget);
        expect(find.text('Complete Trip Now'), findsOneWidget);

        detailVm.dispose();
        homeVm.dispose();
        connectivity.dispose();
        hostSync.dispose();
        f1Sync.dispose();
        hostDb.dispose();
        f1Db.dispose();
      },
    );

    testWidgets(
      '2. Online TRIP_COMPLETION_REQUESTED popup auto-flushes member pending outbox on tap',
      (tester) async {
        final db = LocalDatabaseService.inMemory();
        final storage = LocalStorageService(_MemPrefs(), databaseService: db);
        await storage.saveDeviceId('dev_f1');
        await storage.saveUser({'id': 'u_f1', 'displayName': 'Kabir'});
        await storage.saveTrips([_tripSeed()]);

        int flushedRequests = 0;
        final onlineApi = ApiClient(
          httpClient: MockClient((req) async {
            flushedRequests++;
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }),
        );
        final sync = SyncService(storage);
        final expRepo = ExpenseRepository(
          apiClient: onlineApi,
          storage: storage,
          syncService: sync,
        );
        // Queue a pending offline expense
        await expRepo.addExpense(
          Expense(
            id: 'exp_pending_1',
            tripId: 'trip_hybrid_1',
            title: 'Maggi Point',
            amountInPaise: 60000,
            paidById: 'mbr_f1',
            splitType: SplitType.equal,
            category: ExpenseCategory.food,
            splits: MoneyEngine.calculateEqualSplits(
              totalPaise: 60000,
              participantMemberIds: const ['mbr_host', 'mbr_f1', 'mbr_lost'],
              priorityMemberId: 'mbr_f1',
            ),
            createdAt: DateTime.utc(2026, 12, 1, 15, 0),
            updatedAt: DateTime.utc(2026, 12, 1, 15, 0),
          ),
        );
        expect(sync.hasPendingMutationsForTrip('trip_hybrid_1'), isTrue);

        final tripRepo = TripRepository(
          apiClient: onlineApi,
          storage: storage,
          syncService: sync,
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<SyncService>.value(value: sync),
              Provider<TripRepository>.value(value: tripRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => TripCompletionSyncPrompt.show(
                        ctx,
                        tripId: 'trip_hybrid_1',
                        tripName: 'Spiti Valley Run',
                      ),
                      child: const Text('Trigger Popup'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Trigger Popup'));
        await tester.pumpAndSettle();

        expect(
          find.text('Host is closing Spiti Valley Run — Sync your expenses now'),
          findsOneWidget,
        );
        await tester.tap(find.text('Sync Now'));
        await tester.pumpAndSettle();

        expect(flushedRequests, greaterThanOrEqualTo(1));
        expect(sync.hasPendingMutationsForTrip('trip_hybrid_1'), isFalse);

        sync.dispose();
        db.dispose();
      },
    );

    testWidgets(
      '3. Force-completing a trip when a member is unreachable sends forceComplete=true and transitions trip to completed',
      (tester) async {
        final db = LocalDatabaseService.inMemory();
        final storage = LocalStorageService(_MemPrefs(), databaseService: db);
        await storage.saveDeviceId('dev_host');
        await storage.saveUser({'id': 'u_host', 'displayName': 'Aarav (Host)'});
        await storage.saveTrips([_tripSeed()]);

        Map<String, dynamic>? capturedCompleteBody;
        final onlineApi = ApiClient(
          httpClient: MockClient((req) async {
            if (req.url.path.endsWith('/complete')) {
              capturedCompleteBody =
                  jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'data': {
                      ..._tripSeed(),
                      'lifecycleState': 'completed_with_pending_changes',
                      'completionMode': 'forced_with_pending_sync',
                      'forceComplete': true,
                      'revision': 3,
                    },
                  }),
                ),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (req.url.path.endsWith('/trips')) {
              return http.Response(jsonEncode({'data': []}), 200);
            }
            return http.Response(jsonEncode({'data': {}}), 200);
          }),
        );

        final sync = SyncService(storage);
        final eventBus = AppEventBus();
        final tripRepo = TripRepository(
          apiClient: onlineApi,
          storage: storage,
          syncService: sync,
          eventBus: eventBus,
        );
        final expRepo = ExpenseRepository(
          apiClient: onlineApi,
          storage: storage,
          syncService: sync,
          eventBus: eventBus,
        );
        final connectivity = ConnectivityService(
          apiClient: onlineApi,
          syncService: sync,
          overrideOnlineForTesting: true,
          enableNativeNetworkEvents: false,
        );
        final authVm = AuthViewModel(
          userRepo: UserRepository(
            authService: AuthService(apiClient: onlineApi, storage: storage),
          ),
        );
        await authVm.initSession();
        final homeVm = HomeViewModel(
          tripRepo: tripRepo,
          expenseRepo: expRepo,
          eventBus: eventBus,
          storage: storage,
        );
        final detailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expRepo,
          eventBus: eventBus,
        );

        bool completedCallbackFired = false;

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<SyncService>.value(value: sync),
              Provider<TripRepository>.value(value: tripRepo),
              ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: detailVm),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => TripCompletionSheet.show(
                        ctx,
                        tripId: 'trip_hybrid_1',
                        initialSyncStatus: _unsyncedStatus(),
                        onTripCompleted: () => completedCallbackFired = true,
                      ),
                      child: const Text('Open Completion'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open Completion'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('End Trip Now (Force Complete)'));
        await tester.pumpAndSettle();

        expect(find.text('End Trip Now?'), findsOneWidget);
        await tester.tap(find.text('End Trip Now'));
        await tester.pumpAndSettle();

        expect(capturedCompleteBody, isNotNull);
        expect(capturedCompleteBody!['forceComplete'], isTrue);
        expect(
          capturedCompleteBody!['completionMode'],
          'FORCED_WITH_PENDING_SYNC',
        );
        expect(completedCallbackFired, isTrue);

        final cached = tripRepo.getCachedTrips().first;
        expect(cached.lifecycleState.isCompleted, isTrue);
        expect(cached.lifecycleState.allowsExpenses, isFalse);
        expect(
          cached.lifecycleState,
          TripLifecycle.completedWithPendingChanges,
        );

        detailVm.dispose();
        homeVm.dispose();
        connectivity.dispose();
        sync.dispose();
        db.dispose();
      },
    );
  });
}

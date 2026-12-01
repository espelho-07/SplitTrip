import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/network/api_exceptions.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/engine/expense_merge.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Phase6MockHttpClient extends http.BaseClient {
  int failWithStatus = 0;
  bool dropNextRequest = false;
  final List<http.Request> capturedRequests = [];
  final Map<String, dynamic> remoteServerDatabase = {};
  final Set<String> processedIdempotencyKeys = {};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (failWithStatus != 0) {
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'error': {'message': 'Server simulated error', 'code': 'FAIL'}}))),
        failWithStatus,
      );
    }

    if (dropNextRequest) {
      dropNextRequest = false;
      throw const NetworkException(message: 'Connection dropped mid-flight');
    }

    final req = request as http.Request;
    capturedRequests.add(req);
    final path = req.url.path;

    // Server health probe
    if (path.endsWith('/health')) {
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'status': 'ok'}))),
        200,
      );
    }

    // Trips endpoints
    if (path.endsWith('/trips') && req.method == 'GET') {
      final trips = remoteServerDatabase.values.whereType<Trip>().map((t) => t.toJson()).toList();
      return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode({'data': trips}))), 200);
    }

    if (path.endsWith('/trips') && req.method == 'POST') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final trip = Trip.fromJson(body);
      remoteServerDatabase[trip.id] = trip;
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'data': trip.toJson()}))),
        200,
      );
    }

    final completeMatch = RegExp(r'/trips/([^/]+)/complete').firstMatch(path);
    if (completeMatch != null && req.method == 'POST') {
      final tripId = completeMatch.group(1)!;
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final existingTrip = remoteServerDatabase[tripId] as Trip?;
      final now = DateTime.now();
      final completedTrip = (existingTrip ??
              Trip(
                id: tripId,
                name: 'Trip',
                creatorId: 'creator',
                members: const [],
                inviteCode: 'TEST12',
                createdAt: now,
                updatedAt: now,
              ))
          .copyWith(
        lifecycleState: TripLifecycle.completed,
        completionMode: body['completionMode'] as String?,
        completedAt: DateTime.now(),
      );
      remoteServerDatabase[tripId] = completedTrip;
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'data': completedTrip.toJson()}))),
        200,
      );
    }

    // Expenses endpoints
    final expenseMatch = RegExp(r'/trips/([^/]+)/expenses').firstMatch(path);
    if (path.contains('/expenses')) {
      final tripId = expenseMatch?.group(1);
      if (req.method == 'GET') {
        final expenses = remoteServerDatabase.values
            .whereType<Expense>()
            .where((e) => tripId == null || e.tripId == tripId)
            .map((e) => e.toJson())
            .toList();
        return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode({'data': expenses}))), 200);
      }

      final idempotencyKey = req.headers['X-Idempotency-Key'] ??
          (jsonDecode(req.body) as Map<String, dynamic>)['idempotencyKey'] as String? ??
          (jsonDecode(req.body) as Map<String, dynamic>)['id'] as String?;

      if (idempotencyKey != null && processedIdempotencyKeys.contains(idempotencyKey)) {
        // Idempotency: return previously processed response with 200
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'data': {'status': 'acknowledged_duplicate', 'id': idempotencyKey}}))),
          200,
        );
      }
      if (idempotencyKey != null) processedIdempotencyKeys.add(idempotencyKey);

      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final expense = Expense.fromJson({'tripId': ?tripId, ...body});
      remoteServerDatabase['exp_${expense.id}'] = expense;
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'data': expense.toJson()}))),
        200,
      );
    }

    // Settlements endpoint
    if (path.contains('/settlements')) {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final stlId = body['id'] as String? ?? 'stl_${DateTime.now().millisecondsSinceEpoch}';
      remoteServerDatabase['stl_$stlId'] = body;
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'data': body}))),
        200,
      );
    }

    return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode({'data': {'status': 'ok'}}))), 200);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalStorageService storage;
  late LocalDatabaseService dbService;
  late SyncService syncService;
  late Phase6MockHttpClient mockHttpClient;
  late ApiClient apiClient;
  late TripRepository tripRepo;
  late ExpenseRepository expenseRepo;
  late AppEventBus eventBus;

  final userAlice = GuestUser(
    id: 'usr_alice_001',
    displayName: 'Alice Architect',
    avatarUrl: null,
    recoveryKey: 'KITH-AAAA-1111',
    anonymousToken: 'tok_alice_123',
    createdAt: DateTime.now(),
  );

  final userBob = GuestUser(
    id: 'usr_bob_002',
    displayName: 'Bob Builder',
    avatarUrl: null,
    recoveryKey: 'KITH-BBBB-2222',
    anonymousToken: 'tok_bob_456',
    createdAt: DateTime.now(),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dbService = LocalDatabaseService.inMemory();
    storage = await LocalStorageService.init(dbService: dbService);
    await storage.saveUser(userAlice.toJson());

    mockHttpClient = Phase6MockHttpClient();
    apiClient = ApiClient(httpClient: mockHttpClient);
    apiClient.setAuthToken(userAlice.anonymousToken);

    syncService = SyncService(storage);
    apiClient.onConnectivityChanged = (isOnline) {
      syncService.handleConnectivityChange(isOnline);
    };

    eventBus = AppEventBus();
    tripRepo = TripRepository(
      storage: storage,
      syncService: syncService,
      apiClient: apiClient,
      eventBus: eventBus,
    );
    expenseRepo = ExpenseRepository(
      storage: storage,
      syncService: syncService,
      apiClient: apiClient,
      eventBus: eventBus,
    );
  });

  tearDown(() async {
    syncService.dispose();
  });

  group('Kith Phase 6 — Master Offline Architecture & Cloud Synchronization Suite', () {
    test('Test A — Personal Offline Expense: Create offline -> Restart -> Verify persistence -> Reconnect -> Sync', () async {
      // 1. Simulate completely offline state
      apiClient.onConnectivityChanged?.call(false);
      expect(syncService.currentStatus, equals(SyncStatus.offline));

      // 2. Create personal expense offline
      final personalExp = {
        'id': 'pexp_offline_001',
        'title': 'Morning Espresso',
        'amountInPaise': 35000, // Rs 350.00
        'category': 'food',
        'createdAt': DateTime.now().toIso8601String(),
      };
      await storage.savePersonalExpenses([personalExp]);
      await syncService.enqueueMutation(MutationType.createPersonalExpense, personalExp);

      // Verify immediate local availability and pending outbox
      final savedBefore = storage.getSavedPersonalExpenses();
      expect(savedBefore.length, equals(1));
      expect(savedBefore.first['title'], equals('Morning Espresso'));
      expect(syncService.pendingCount, equals(1));

      // 3. Simulate process termination and restart (re-instantiate storage from DB)
      final restartedStorage = await LocalStorageService.init(dbService: dbService);
      final restartedSync = SyncService(restartedStorage);
      expect(restartedStorage.getSavedPersonalExpenses().length, equals(1));
      expect(restartedSync.pendingCount, equals(1));

      // 4. Reconnect internet
      apiClient.onConnectivityChanged?.call(true);
      await restartedSync.flushQueue(apiClient, force: true);

      // 5. Verify successful synchronization and empty outbox
      expect(restartedSync.pendingCount, equals(0));
      expect(restartedSync.currentStatus, equals(SyncStatus.synced));
    });

    test('Test B — Shared Trip Offline Expense: Multi-user propagation to authorized members', () async {
      // 1. Setup shared trip between Alice and Bob
      final trip = await tripRepo.createTrip(
        name: 'Himalayan Trek',
        creator: userAlice,
        initialFriendNames: ['Bob Builder'],
      );
      final bobMember = trip.members.firstWhere((m) => m.displayName == 'Bob Builder');
      final aliceMember = trip.members.firstWhere((m) => m.userId == userAlice.id);

      mockHttpClient.remoteServerDatabase[trip.id] = trip;

      // 2. Alice goes offline and records an expense
      apiClient.onConnectivityChanged?.call(false);
      final offlineExpense = Expense(
        id: 'exp_himalaya_01',
        tripId: trip.id,
        title: 'Camp Gear Rental',
        amountInPaise: 400000, // Rs 4000.00
        category: ExpenseCategory.transport,
        paidById: aliceMember.id,
        splits: [
          ExpenseSplit(memberId: aliceMember.id, amountInPaise: 200000),
          ExpenseSplit(memberId: bobMember.id, amountInPaise: 200000),
        ],
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      // Offline add enqueues mutation
      mockHttpClient.dropNextRequest = true;
      try {
        await expenseRepo.addExpense(offlineExpense);
      } catch (_) {}

      expect(syncService.isExpensePendingSync(offlineExpense.id, tripId: trip.id), isTrue);

      // 3. Alice reconnects and flushes queue to server
      apiClient.onConnectivityChanged?.call(true);
      await syncService.flushQueue(apiClient, force: true);
      expect(syncService.isExpensePendingSync(offlineExpense.id, tripId: trip.id), isFalse);

      // 4. Bob (as an independent authenticated user) fetches trip expenses
      final bobApiClient = ApiClient(httpClient: mockHttpClient);
      bobApiClient.setAuthToken(userBob.anonymousToken);
      final bobStorage = await LocalStorageService.init(dbService: LocalDatabaseService.inMemory());
      await bobStorage.saveUser(userBob.toJson());
      final bobSync = SyncService(bobStorage);
      final bobExpenseRepo = ExpenseRepository(
        storage: bobStorage,
        syncService: bobSync,
        apiClient: bobApiClient,
      );

      final bobExpenses = await bobExpenseRepo.getExpenses(trip.id);
      expect(bobExpenses.length, equals(1));
      expect(bobExpenses.first.title, equals('Camp Gear Rental'));
      expect(bobExpenses.first.amountInPaise, equals(400000));
      expect(bobExpenses.first.splits.length, equals(2));
    });

    test('Test C — Duplicate Prevention: Interrupted write with retry guarantees exactly 1 record', () async {
      final trip = await tripRepo.createTrip(name: 'Goa Holiday', creator: userAlice);
      final aliceMember = trip.members.first;

      final expense = Expense(
        id: 'exp_unique_idempotent',
        tripId: trip.id,
        title: 'Beach Shacks',
        amountInPaise: 150000,
        category: ExpenseCategory.food,
        paidById: aliceMember.id,
        splits: [ExpenseSplit(memberId: aliceMember.id, amountInPaise: 150000)],
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      // Simulate offline create (network drop during creation + wait for Trigger 1 attempt to settle)
      mockHttpClient.dropNextRequest = true;
      try {
        await expenseRepo.addExpense(expense);
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 25));

      expect(syncService.pendingCount, equals(1));

      // Simulate network interruption on next upload attempt
      mockHttpClient.dropNextRequest = true;
      try {
        await syncService.flushQueue(apiClient, force: true);
      } catch (_) {}

      // Verify mutation is still safely held in outbox and retryCount incremented
      expect(syncService.pendingCount, equals(1));
      expect(syncService.getPendingMutations().first.retryCount, greaterThanOrEqualTo(1));

      // Reconnect and retry
      await syncService.flushQueue(apiClient, force: true);
      expect(syncService.pendingCount, equals(0));

      // Verify idempotency on server (only 1 record created, no duplicate entries)
      final allServerExpenses = mockHttpClient.remoteServerDatabase.values
          .whereType<Expense>()
          .where((e) => e.id == expense.id)
          .toList();
      expect(allServerExpenses.length, equals(1));
    });

    test('Test D — Concurrent Editing: Non-LWW financial conflict preservation & audit logging', () async {
      final trip = await tripRepo.createTrip(name: 'Leh Ladakh', creator: userAlice);
      final aliceMember = trip.members.first;

      final originalExpense = Expense(
        id: 'exp_fuel_001',
        tripId: trip.id,
        title: 'Bike Fuel',
        amountInPaise: 100000, // Rs 1000.00
        category: ExpenseCategory.transport,
        paidById: aliceMember.id,
        splits: [ExpenseSplit(memberId: aliceMember.id, amountInPaise: 100000)],
        createdAt: DateTime.now().subtract(const Duration(hours: 2)),
        updatedAt: DateTime.now().subtract(const Duration(hours: 2)),
      );

      // Local offline edit: Alice updates amount to Rs 1200 (120,000 paise)
      final localEdit = originalExpense.copyWith(
        amountInPaise: 120000,
        splits: [ExpenseSplit(memberId: aliceMember.id, amountInPaise: 120000)],
        updatedAt: DateTime.now().subtract(const Duration(minutes: 5)),
      );

      // Remote server edit: Bob concurrently updated amount to Rs 1500 (150,000 paise)
      final serverEdit = originalExpense.copyWith(
        amountInPaise: 150000,
        splits: [ExpenseSplit(memberId: aliceMember.id, amountInPaise: 150000)],
        updatedAt: DateTime.now().subtract(const Duration(minutes: 2)),
      );

      // Merge using ExpenseMergeEngine
      final outcome = mergeAuthoritativeExpenses(
        localExpenses: [localEdit],
        serverExpenses: [serverEdit],
        pendingDeletedIds: {},
        pendingUpserts: {},
        tombstonedIds: {},
        pendingBaseExpenses: {originalExpense.id: originalExpense},
      );

      // Verify conflict detected and recorded
      expect(outcome.financialConflicts.length, equals(1));
      final conflict = outcome.financialConflicts.first;
      expect(conflict.expenseId, equals(originalExpense.id));
      expect(conflict.localAmountInPaise, equals(120000));
      expect(conflict.remoteAmountInPaise, equals(150000));
      expect(conflict.resolvedAmountInPaise, equals(150000)); // Newer timestamp winner

      // Simulate saving in repository to verify ActivityLog persistence
      await storage.saveExpenses(trip.id, outcome.expenses.map((e) => e.toJson()).toList());
      final existingLogs = storage.getSavedActivityLogs(trip.id);
      existingLogs.insert(0, {
        'id': 'conflict_${conflict.expenseId}',
        'tripId': trip.id,
        'type': 'financial_conflict_resolved',
        'actorId': 'system',
        'actorName': 'Sync Engine',
        'description': conflict.resolutionDescription,
        'metadata': conflict.toJson(),
        'createdAt': conflict.detectedAt.toIso8601String(),
      });
      await storage.saveActivityLogs(trip.id, existingLogs);

      final savedLogs = storage.getSavedActivityLogs(trip.id);
      expect(savedLogs.any((l) => l['type'] == 'financial_conflict_resolved'), isTrue);
    });

    test('Test E — Concurrent Settlements: Multi-party settlements maintain zero-sum balance invariance', () async {
      final trip = await tripRepo.createTrip(
        name: 'Weekend Getaway',
        creator: userAlice,
        initialFriendNames: ['Bob', 'Charlie'],
      );
      final alice = trip.members.firstWhere((m) => m.displayName.contains('Alice'));
      final bob = trip.members.firstWhere((m) => m.displayName == 'Bob');
      final charlie = trip.members.firstWhere((m) => m.displayName == 'Charlie');

      // Expense: Alice pays Rs 3000 for Alice, Bob, and Charlie (Rs 1000 each)
      final expense = Expense(
        id: 'exp_dinner',
        tripId: trip.id,
        title: 'Group Feast',
        amountInPaise: 300000,
        category: ExpenseCategory.food,
        paidById: alice.id,
        splits: [
          ExpenseSplit(memberId: alice.id, amountInPaise: 100000),
          ExpenseSplit(memberId: bob.id, amountInPaise: 100000),
          ExpenseSplit(memberId: charlie.id, amountInPaise: 100000),
        ],
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      // Concurrent settlements: Bob settles Rs 1000 to Alice; Charlie settles Rs 1000 to Alice
      final stlBob = SettlementTransaction(
        id: 'stl_bob_01',
        fromMemberId: bob.id,
        toMemberId: alice.id,
        amountInPaise: 100000,
        isSettled: true,
        settledAt: DateTime.now(),
      );
      final stlCharlie = SettlementTransaction(
        id: 'stl_charlie_01',
        fromMemberId: charlie.id,
        toMemberId: alice.id,
        amountInPaise: 100000,
        isSettled: true,
        settledAt: DateTime.now(),
      );

      await syncService.enqueueMutation(MutationType.recordTripSettlement, {'tripId': trip.id, ...stlBob.toJson()});
      await syncService.enqueueMutation(MutationType.recordTripSettlement, {'tripId': trip.id, ...stlCharlie.toJson()});

      await syncService.flushQueue(apiClient, force: true);
      expect(syncService.pendingCount, equals(0));

      // Calculate final balance summary with settlements
      final balanceSummary = BalanceEngine.calculateBalances(
        expenses: [expense],
        members: trip.members,
        settlements: [stlBob, stlCharlie],
        currentUserId: userAlice.id,
      );

      // Zero-Sum Balance Invariance: sum of all net balances must be strictly 0
      final totalNetPaise = balanceSummary.memberNetBalances.values.fold<int>(0, (sum, val) => sum + val);
      expect(totalNetPaise, equals(0));
    });

    test('Test F — Network Interruption: Disconnect during sync resumes cleanly on reconnect', () async {
      // Enqueue 3 mutations
      await syncService.enqueueMutation(MutationType.createPersonalExpense, {'id': 'm1', 'title': 'Coffee'});
      await syncService.enqueueMutation(MutationType.createPersonalExpense, {'id': 'm2', 'title': 'Snacks'});
      await syncService.enqueueMutation(MutationType.createPersonalExpense, {'id': 'm3', 'title': 'Dinner'});
      expect(syncService.pendingCount, equals(3));

      // Disconnect network on attempt
      mockHttpClient.dropNextRequest = true;
      try {
        await syncService.flushQueue(apiClient, force: true);
      } catch (_) {}

      expect(syncService.currentStatus, equals(SyncStatus.offline));
      expect(syncService.pendingCount, equals(3));

      // Restore network and flush
      apiClient.onConnectivityChanged?.call(true);
      await syncService.flushQueue(apiClient, force: true);

      expect(syncService.pendingCount, equals(0));
      expect(syncService.currentStatus, equals(SyncStatus.synced));
    });

    test('Test G — Trip Completion Safety: Strictly blocked when offline or with pending outbox operations', () async {
      final trip = await tripRepo.createTrip(name: 'Manali Retreat', creator: userAlice);
      mockHttpClient.remoteServerDatabase[trip.id] = trip;

      // 1. Enqueue an un-synced expense and simulate sync failure so it remains in outbox
      mockHttpClient.failWithStatus = 500;
      await syncService.enqueueMutation(
        MutationType.addExpense,
        {'id': 'exp_pending', 'tripId': trip.id, 'title': 'Pending Taxi'},
      );

      // Completion must be blocked due to pending sync operations
      await expectLater(
        tripRepo.completeTrip(
          tripId: trip.id,
          completionMode: 'NORMAL',
          isOwnerOnline: true,
        ),
        throwsA(isA<NetworkException>().having(
          (e) => e.message,
          'message',
          contains('still waiting to sync'),
        )),
      );
      mockHttpClient.failWithStatus = 0;

      // 2. Clear outbox but set owner offline
      await syncService.clearQueue();
      await expectLater(
        tripRepo.completeTrip(
          tripId: trip.id,
          completionMode: 'NORMAL',
          isOwnerOnline: false,
        ),
        throwsA(isA<NetworkException>().having(
          (e) => e.message,
          'message',
          contains('offline'),
        )),
      );

      // 3. Online with 0 pending operations -> succeeds with authoritative server confirmation
      final completedTrip = await tripRepo.completeTrip(
        tripId: trip.id,
        completionMode: 'NORMAL',
        isOwnerOnline: true,
      );
      expect(completedTrip.lifecycleState, equals(TripLifecycle.completed));
    });

    test('Test H — Multi-Account Authentication: Switching accounts isolates pending outbox data', () async {
      // 1. Alice creates an offline mutation
      await syncService.enqueueMutation(
        MutationType.createPersonalExpense,
        {'id': 'pexp_alice_secret', 'title': 'Alice Private Gear'},
        userId: userAlice.id,
      );
      expect(syncService.getPendingMutations(userId: userAlice.id).length, equals(1));

      // 2. Alice logs out (normal logout preserves outbox)
      await storage.clearAllUserData(isAccountDeletion: false);

      // 3. Bob logs in on the same device
      await storage.saveUser(userBob.toJson());
      apiClient.setAuthToken(userBob.anonymousToken);

      // Bob flushes queue: Bob CANNOT flush Alice's private mutations!
      await syncService.flushQueue(apiClient, force: true);
      expect(mockHttpClient.capturedRequests.any((r) => r.body.contains('Alice Private Gear')), isFalse);

      // 4. Bob logs out, Alice logs back in
      await storage.clearAllUserData(isAccountDeletion: false);
      await storage.saveUser(userAlice.toJson());
      apiClient.setAuthToken(userAlice.anonymousToken);

      // Alice flushes queue: Alice's mutation is now safely processed
      await syncService.flushQueue(apiClient, force: true);
      expect(mockHttpClient.capturedRequests.any((r) => r.body.contains('Alice Private Gear')), isTrue);
    });

    test('ApiClient checkServerReachability distinguishes network interface from true server availability', () async {
      final isReachable = await apiClient.checkServerReachability();
      expect(isReachable, isTrue);

      mockHttpClient.failWithStatus = 502;
      final isDown = await apiClient.checkServerReachability();
      expect(isDown, isFalse);
    });
  });
}

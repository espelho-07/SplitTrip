import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/events/app_events.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.utc(2026, 12, 14, 14, 0);
  final user = GuestUser(
    id: 'u_darpan',
    kithId: 'KITH-DARP-0001',
    displayName: 'Darpan',
    recoveryKey: 'KITH-DARP-1111',
    anonymousToken: 'tok_darpan',
    createdAt: now,
  );
  final trip = Trip(
    id: 'trip_goa',
    name: 'Goa Beach Trip',
    creatorId: user.id,
    inviteCode: 'GOA123',
    currencyCode: 'INR',
    members: [
      TripMember(
        id: 'm_darpan',
        userId: user.id,
        displayName: 'Darpan',
        role: 'creator',
        joinedAt: now,
      ),
      TripMember(
        id: 'm_meet',
        userId: 'u_meet',
        displayName: 'Meet',
        role: 'member',
        joinedAt: now,
      ),
    ],
    createdAt: now,
    updatedAt: now,
  );

  Expense buildExpense({
    required String id,
    required String title,
    required String payerId,
    required int amountInPaise,
  }) {
    final half = amountInPaise ~/ 2;
    return Expense(
      id: id,
      tripId: trip.id,
      title: title,
      amountInPaise: amountInPaise,
      category: ExpenseCategory.food,
      paidById: payerId,
      splits: [
        ExpenseSplit(memberId: 'm_darpan', amountInPaise: half),
        ExpenseSplit(memberId: 'm_meet', amountInPaise: amountInPaise - half),
      ],
      createdAt: now,
      updatedAt: now,
    );
  }

  test(
    'addExpense commits locally immediately, coalesces rapid writes, pushes & pulls friend expense, and emits TripUpdatedEvent',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorageService(prefs);
      await storage.saveUser(user.toJson());
      await storage.saveTrips([trip.toJson()]);

      final friendExpense = buildExpense(
        id: 'exp_friend_meet',
        title: 'Scooty Fuel',
        payerId: 'm_meet',
        amountInPaise: 40000,
      );

      int pushPosts = 0;
      int expensePulls = 0;
      final pushedPayloads = <Map<String, dynamic>>[];

      final mockClient = MockClient((req) async {
        if (req.method == 'POST' && req.url.path.contains('/expenses')) {
          pushPosts++;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          pushedPayloads.add(body);
          return http.Response(jsonEncode({'data': body}), 201);
        }
        if (req.method == 'GET' && req.url.path.endsWith('/trips/trip_goa/expenses')) {
          expensePulls++;
          return http.Response(
            jsonEncode({
              'data': [
                friendExpense.toJson(),
                ...pushedPayloads,
              ],
            }),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path.endsWith('/settlements')) {
          return http.Response(jsonEncode({'data': []}), 200);
        }
        if (req.method == 'GET' && req.url.path.endsWith('/settlements/pending')) {
          return http.Response(
            jsonEncode({
              'data': {
                'pending': [
                  {
                    'id': 'pvr_sync_1',
                    'settlementId': 'set_sync_1',
                    'tripId': 'trip_goa',
                    'tripName': 'Goa Beach Trip',
                    'payerName': 'Meet',
                    'receiverName': 'Darpan',
                    'receiverUserId': 'u_darpan',
                    'amountInPaise': 25000,
                    'status': 'pending_verification',
                  },
                ],
                'disputed': [],
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'data': {}}), 200);
      });

      final apiClient = ApiClient(httpClient: mockClient);
      apiClient.setAuthToken('tok_darpan');
      final eventBus = AppEventBus();
      final syncService = SyncService(storage);
      syncService.setPostWriteCoalesceWindowForTesting(
        const Duration(milliseconds: 250),
      );
      final connectivity = ConnectivityService(
        enableNativeNetworkEvents: false,
        observeLifecycle: false,
        overrideOnlineForTesting: true,
      );

      final repo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: eventBus,
        connectivityService: connectivity,
      );

      final tripUpdatedEvents = <TripUpdatedEvent>[];
      final sub = eventBus.on<TripUpdatedEvent>().listen(tripUpdatedEvents.add);

      // Rapidly add 2 expenses back-to-back -> commits locally immediately
      await repo.addExpense(
        buildExpense(
          id: 'exp_local_1',
          title: 'Breakfast',
          payerId: 'm_darpan',
          amountInPaise: 30000,
        ),
      );
      await repo.addExpense(
        buildExpense(
          id: 'exp_local_2',
          title: 'Coffee',
          payerId: 'm_darpan',
          amountInPaise: 20000,
        ),
      );

      // Immediately available in local SQLite before network completes
      expect(repo.getCachedExpenses(trip.id).length, 2);

      // Wait for 250ms coalesce window + async push/pull completion
      await Future<void>.delayed(const Duration(milliseconds: 450));

      expect(pushPosts, 2);
      expect(tripUpdatedEvents.length, 1); // Coalesced into 1 post-write cycle!
      expect(expensePulls, greaterThanOrEqualTo(1));
      final merged = repo.getCachedExpenses(trip.id);
      expect(merged.any((e) => e.id == 'exp_friend_meet'), isTrue);
      expect(merged.any((e) => e.id == 'exp_local_1'), isTrue);
      expect(merged.any((e) => e.id == 'exp_local_2'), isTrue);
      expect(syncService.lastSyncedAt, isNotNull);
      expect(
        storage.getSavedPaymentVerifications().any((v) => v['id'] == 'pvr_sync_1'),
        isTrue,
      );

      await sub.cancel();
      syncService.dispose();
      connectivity.dispose();
    },
  );

  test('addExpense while offline saves locally with zero HTTP calls or errors', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    await storage.saveUser(user.toJson());
    await storage.saveTrips([trip.toJson()]);

    int httpCalls = 0;
    final mockClient = MockClient((req) async {
      httpCalls++;
      return http.Response(jsonEncode({'data': {}}), 200);
    });

    final apiClient = ApiClient(httpClient: mockClient);
    apiClient.setAuthToken('tok_darpan');
    final syncService = SyncService(storage);
    syncService.setPostWriteCoalesceWindowForTesting(
      const Duration(milliseconds: 30),
    );
    final connectivity = ConnectivityService(
      enableNativeNetworkEvents: false,
      observeLifecycle: false,
      overrideOnlineForTesting: false,
    );

    final repo = ExpenseRepository(
      storage: storage,
      syncService: syncService,
      apiClient: apiClient,
      connectivityService: connectivity,
    );

    await repo.addExpense(
      buildExpense(
        id: 'exp_offline_1',
        title: 'Offline Snacks',
        payerId: 'm_darpan',
        amountInPaise: 15000,
      ),
    );

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(httpCalls, 0);
    expect(repo.getCachedExpenses(trip.id).length, 1);
    expect(syncService.pendingCount, 1);

    syncService.dispose();
    connectivity.dispose();
  });
}

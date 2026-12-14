import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/background_sync_worker.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Free-tier quota-saving sync strategy', () {
    test('enqueueMutation stays local without firing HTTP requests', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorageService(prefs);

      int httpCalls = 0;
      final mockClient = MockClient((req) async {
        httpCalls++;
        return http.Response(jsonEncode({'data': {}}), 200);
      });
      final apiClient = ApiClient(httpClient: mockClient);
      apiClient.setAuthToken('tok_123');

      final syncService = SyncService(storage);

      await syncService.enqueueMutation(
        MutationType.addExpense,
        {
          'id': 'exp_1',
          'tripId': 'trip_goa',
          'title': 'Dinner',
          'amountInPaise': 50000,
        },
        backgroundApiClient: apiClient,
      );

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(httpCalls, 0);
      expect(syncService.pendingCount, 1);
      expect(syncService.currentStatus, SyncStatus.pending);
    });

    test('computeDelayUntilNextMidnight calculates exact duration to 00:00', () {
      expect(
        BackgroundSyncWorker.computeDelayUntilNextMidnight(
          now: DateTime(2026, 12, 14, 23, 30, 0),
        ),
        const Duration(minutes: 30),
      );
      expect(
        BackgroundSyncWorker.computeDelayUntilNextMidnight(
          now: DateTime(2026, 12, 14, 0, 15, 0),
        ),
        const Duration(hours: 23, minutes: 45),
      );
    });

    test('hasMissedMidnightSyncToday detects pending items with stale lastSync', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorageService(prefs);
      final syncService = SyncService(storage);
      await syncService.enqueueMutation(
        MutationType.addExpense,
        {'id': 'exp_2', 'tripId': 'trip_goa', 'amountInPaise': 1000},
      );

      // Last sync was yesterday before midnight -> missed!
      await storage.saveLastSyncTime(DateTime(2026, 12, 13, 22, 0));
      expect(
        BackgroundSyncWorker.hasMissedMidnightSyncToday(
          storage,
          now: DateTime(2026, 12, 14, 9, 0),
        ),
        isTrue,
      );

      // Last sync was today after midnight -> already synced today!
      await storage.saveLastSyncTime(DateTime(2026, 12, 14, 0, 5));
      expect(
        BackgroundSyncWorker.hasMissedMidnightSyncToday(
          storage,
          now: DateTime(2026, 12, 14, 9, 0),
        ),
        isFalse,
      );
    });

    testWidgets(
      'TripDetailView Sync Now button runs single mutex-locked sync and updates caption',
      (tester) async {
        final now = DateTime.now().toUtc();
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
          ],
          createdAt: now,
          updatedAt: now,
        );

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        await storage.saveUser(user.toJson());
        await storage.saveTrips([trip.toJson()]);

        int healthHits = 0;
        final mockClient = MockClient((req) async {
          if (req.url.path.endsWith('/health')) {
            healthHits++;
            return http.Response(jsonEncode({'status': 'ok'}), 200);
          }
          if (req.url.path.endsWith('/trips/trip_goa')) {
            return http.Response(jsonEncode({'data': trip.toJson()}), 200);
          }
          return http.Response(jsonEncode({'data': []}), 200);
        });
        final apiClient = ApiClient(httpClient: mockClient);
        apiClient.setAuthToken('tok_darpan');

        final syncService = SyncService(storage);
        final connectivity = ConnectivityService(
          enableNativeNetworkEvents: false,
          observeLifecycle: false,
          overrideOnlineForTesting: true,
        );
        final eventBus = AppEventBus();
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
          eventBus: eventBus,
        );
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
          eventBus: eventBus,
        );
        final authVm =
            AuthViewModel(userRepo: UserRepository(authService: authService));
        await authVm.initSession();

        final notifService = NotificationService(storage);
        final p2pService =
            P2PSyncService(storage, syncService, autoStartEnabled: false);
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          eventBus: eventBus,
          storage: storage,
          enablePeriodicHeartbeat: false,
        );
        await tripDetailVm.loadTrip('trip_goa', user.id);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ApiClient>.value(value: apiClient),
              Provider<SyncService>.value(value: syncService),
              Provider<NotificationService>.value(value: notifService),
              Provider<P2PSyncService>.value(value: p2pService),
              ChangeNotifierProvider<ConnectivityService>.value(
                value: connectivity,
              ),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(
                value: tripDetailVm,
              ),
            ],
            child: const MaterialApp(
              home: TripDetailView(tripId: 'trip_goa'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final syncBtn = find.byKey(const Key('trip_sync_now_btn'));
        await tester.scrollUntilVisible(
          syncBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(syncBtn, findsOneWidget);
        expect(find.text('Sync Now'), findsOneWidget);

        // Rapid double-tap should only trigger 1 sync batch due to 5s mutex
        await tester.tap(syncBtn);
        await tester.tap(syncBtn);
        await tester.pumpAndSettle();

        expect(healthHits, 1);
        expect(find.text('Last synced: Just now'), findsOneWidget);
        expect(find.text('Trip synced ✓'), findsOneWidget);
      },
    );
  });
}

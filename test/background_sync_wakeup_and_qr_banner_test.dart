import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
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
import 'package:kith_app/presentation/views/trip/widgets/offline_qr_sync_sheet.dart';
import 'package:kith_app/presentation/widgets/progress/global_sync_status_bar.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Cold-Start Wake-Up, Global Sync Bar & Missing Expenses QR Banner', () {
    test('1. SyncService.onAppResumed wakes cold-starting backend with backoff and triggers immediate delta pull', () async {
      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);
      final connectivity = ConnectivityService(initialOnline: true, overrideOnlineForTesting: true);

      int healthCalls = 0;
      bool deltaPulled = false;
      final mockHttp = MockClient((req) async {
        if (req.url.path.endsWith('/health')) {
          healthCalls++;
          // First attempt returns 503 (cold start), second returns 200 OK
          if (healthCalls == 1) {
            return http.Response('waking', 503);
          }
          return http.Response(jsonEncode({'status': 'ok'}), 200);
        }
        return http.Response(jsonEncode({'data': {'ok': true}}), 200);
      });

      final apiClient = ApiClient(httpClient: mockHttp);
      final syncService = SyncService(storage);
      syncService.attachConnectivityService(connectivity);
      syncService.onDeltaPullRequested = (_) async {
        deltaPulled = true;
      };

      await syncService.onAppResumed(apiClient: apiClient);

      expect(healthCalls, greaterThanOrEqualTo(2));
      expect(deltaPulled, isTrue);
      expect(connectivity.isOnline, isTrue);

      syncService.dispose();
      connectivity.dispose();
      db.dispose();
    });

    testWidgets('2. GlobalSyncStatusBar shows Syncing latest expenses & settlements when online & syncing (never offline)', (tester) async {
      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);
      final connectivity = ConnectivityService(initialOnline: true, overrideOnlineForTesting: true);
      final syncService = SyncService(storage);
      syncService.setStatusForTesting(SyncStatus.syncing);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<SyncService>.value(value: syncService),
            ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: GlobalSyncStatusBar(),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('global_waking_sync_banner')), findsOneWidget);
      expect(find.text('Syncing latest expenses & settlements...'), findsOneWidget);
      expect(find.text('Your device is offline'), findsNothing);

      syncService.dispose();
      connectivity.dispose();
      db.dispose();
    });

    testWidgets('3. TripDetailView pull-to-refresh shows Missing Expenses Scan Friend QR banner and opens OfflineQrSyncSheet', (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);
      final now = DateTime(2026, 12, 14, 11, 0);

      final user = GuestUser(
        id: 'u_darpan',
        kithId: 'KITH-DARP-0001',
        displayName: 'Darpan',
        recoveryKey: 'KITH-DARP-1111',
        anonymousToken: 'tok_darpan',
        createdAt: now,
      );
      await storage.saveUser(user.toJson());

      final trip = Trip(
        id: 'trip_qr_banner',
        name: 'Kasol Trip',
        creatorId: user.id,
        inviteCode: 'KASOL1',
        currencyCode: 'INR',
        members: [
          TripMember(id: 'm1', userId: user.id, displayName: 'Darpan', role: 'creator', joinedAt: now),
          TripMember(id: 'm2', userId: 'u_meet', displayName: 'Meet', role: 'member', joinedAt: now),
        ],
        createdAt: now,
        updatedAt: now,
      );
      await storage.saveTrips([trip.toJson()]);

      final mockHttp = MockClient((req) async {
        if (req.url.path.endsWith('/health')) {
          return http.Response(jsonEncode({'status': 'ok'}), 200);
        }
        if (req.url.path.endsWith('/trips/${trip.id}')) {
          return http.Response(
            jsonEncode({'data': trip.toJson()}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.url.path.endsWith('/expenses') || req.url.path.endsWith('/settlements')) {
          return http.Response(
            jsonEncode({'data': []}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(jsonEncode({'data': {'ok': true}}), 200);
      });

      final apiClient = ApiClient(httpClient: mockHttp);
      final connectivity = ConnectivityService(initialOnline: true, overrideOnlineForTesting: true);
      final syncService = SyncService(storage);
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
      final notifService = NotificationService(storage);
      final p2pService = P2PSyncService(storage, syncService, autoStartEnabled: false);
      final authVm = AuthViewModel(userRepo: UserRepository(authService: authService));
      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        eventBus: eventBus,
        enablePeriodicHeartbeat: false,
      );
      await tripDetailVm.loadTrip(trip.id, user.id);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: storage),
            Provider<ApiClient>.value(value: apiClient),
            Provider<SyncService>.value(value: syncService),
            Provider<TripRepository>.value(value: tripRepo),
            Provider<ExpenseRepository>.value(value: expenseRepo),
            Provider<NotificationService>.value(value: notifService),
            Provider<P2PSyncService>.value(value: p2pService),
            ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
          ],
          child: MaterialApp(
            home: TripDetailView(tripId: trip.id),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Trigger pull-to-refresh
      await tester.fling(find.byType(SingleChildScrollView).first, const Offset(0, 320), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      // Verify Missing Expenses QR banner appears cleanly
      expect(find.byKey(const Key('missing_expenses_qr_banner')), findsOneWidget);
      expect(find.text('Looking like some expenses are missing?'), findsOneWidget);
      expect(find.text("Scan Friend's QR"), findsOneWidget);

      // Tap Scan Friend's QR -> opens OfflineQrSyncSheet
      await tester.tap(find.byKey(const Key('scan_friends_qr_banner_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(OfflineQrSyncSheet), findsOneWidget);

      tripDetailVm.dispose();
      authVm.dispose();
      syncService.dispose();
      connectivity.dispose();
      eventBus.dispose();
      db.dispose();
    });
  });
}

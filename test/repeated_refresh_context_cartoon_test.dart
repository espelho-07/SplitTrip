import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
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
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/trips_home_tab.dart';
import 'package:kith_app/presentation/views/trip/widgets/offline_qr_sync_sheet.dart';
import 'package:kith_app/presentation/widgets/refresh/context_refresh_cartoon_dialog.dart';
import 'package:kith_app/presentation/widgets/refresh/repeated_refresh_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.now();
  final user = GuestUser(
    id: 'u_darpan',
    kithId: 'KITH-DARP-0001',
    displayName: 'Darpan',
    recoveryKey: 'KITH-DARP-1111',
    anonymousToken: 'tok_darpan',
    createdAt: now,
  );

  final testTrip = Trip(
    id: 'trip_goa',
    name: 'Goa Squad',
    creatorId: user.id,
    inviteCode: 'GOA123',
    currencyCode: 'INR',
    members: [
      TripMember(
        id: 'm1',
        userId: user.id,
        displayName: 'Darpan',
        role: 'creator',
        joinedAt: now,
      ),
      TripMember(
        id: 'm2',
        userId: 'u_meet',
        displayName: 'Meet',
        role: 'member',
        joinedAt: now,
      ),
    ],
    createdAt: now,
    updatedAt: now,
  );

  setUp(() {
    RepeatedRefreshHelperTracker.instance.reset();
  });

  group('RepeatedRefreshHelperTracker + ContextRefreshCartoonDialog', () {
    test('1. Triggers on 2+ refreshes within 12s and suppresses for 15 minutes', () {
      final tracker = RepeatedRefreshHelperTracker.instance;
      final t0 = DateTime.utc(2026, 12, 14, 12, 0, 0);

      expect(
        tracker.recordRefreshAndShouldShowHelper(
          RefreshContextKey.tripDetail,
          now: t0,
        ),
        isFalse,
      );
      expect(
        tracker.recordRefreshAndShouldShowHelper(
          RefreshContextKey.tripDetail,
          now: t0.add(const Duration(seconds: 5)),
        ),
        isTrue,
      );
      // 3rd refresh immediately -> suppressed by 15m cooldown
      expect(
        tracker.recordRefreshAndShouldShowHelper(
          RefreshContextKey.tripDetail,
          now: t0.add(const Duration(seconds: 8)),
        ),
        isFalse,
      );
      expect(
        tracker.recordRefreshAndShouldShowHelper(
          RefreshContextKey.tripDetail,
          now: t0.add(const Duration(seconds: 10)),
        ),
        isFalse,
      );

      // After 16 minutes -> can trigger again
      final t16 = t0.add(const Duration(minutes: 16));
      expect(
        tracker.recordRefreshAndShouldShowHelper(
          RefreshContextKey.tripDetail,
          now: t16,
        ),
        isFalse,
      );
      expect(
        tracker.recordRefreshAndShouldShowHelper(
          RefreshContextKey.tripDetail,
          now: t16.add(const Duration(seconds: 4)),
        ),
        isTrue,
      );
    });

    testWidgets(
      '2. TripDetailView: 1st pull does not trigger; 2nd pull shows Missing Expenses cartoon and Scan Friend QR opens OfflineQrSyncSheet; 3rd pull is cooled down',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'kith_user': jsonEncode(user.toJson()),
          'kith_trips': jsonEncode([testTrip.toJson()]),
        });
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        await storage.saveUser(user.toJson());
        await storage.saveTrips([testTrip.toJson()]);

        final mockHttp = MockClient((req) async {
          if (req.url.path.endsWith('/health')) {
            return http.Response(jsonEncode({'status': 'ok'}), 200);
          }
          return http.Response(jsonEncode({'data': testTrip.toJson()}), 200);
        });
        final apiClient = ApiClient(httpClient: mockHttp);
        final syncService = SyncService(storage);
        final connectivity = ConnectivityService(
          initialOnline: true,
          overrideOnlineForTesting: true,
          observeLifecycle: false,
          enableNativeNetworkEvents: false,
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
        final notifService = NotificationService(storage);
        final p2pService =
            P2PSyncService(storage, syncService, autoStartEnabled: false);
        final authVm =
            AuthViewModel(userRepo: UserRepository(authService: authService));
        await authVm.initSession();
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
          eventBus: eventBus,
          enablePeriodicHeartbeat: false,
        );
        await tripDetailVm.loadTrip(testTrip.id, user.id);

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
              ChangeNotifierProvider<ConnectivityService>.value(
                value: connectivity,
              ),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(
                value: tripDetailVm,
              ),
            ],
            child: MaterialApp(home: TripDetailView(tripId: testTrip.id)),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // 1st pull-to-refresh -> NO popup
        await tester.fling(
          find.byType(SingleChildScrollView).first,
          const Offset(0, 320),
          1000,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(find.byType(ContextRefreshCartoonDialog), findsNothing);

        // 2nd pull-to-refresh within 12s -> shows Missing Expenses sweet cartoon
        await tester.fling(
          find.byType(SingleChildScrollView).first,
          const Offset(0, 320),
          1000,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();

        expect(find.byType(ContextRefreshCartoonDialog), findsOneWidget);
        expect(
          find.byKey(const Key('context_refresh_cartoon_paint')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(ContextRefreshCartoonDialog),
            matching: find.text('Looking like some expenses are missing?'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(ContextRefreshCartoonDialog),
            matching: find.text("Scan Friend's QR"),
          ),
          findsOneWidget,
        );

        // Tap "Scan Friend's QR" -> opens OfflineQrSyncSheet
        await tester.tap(find.byKey(const Key('context_refresh_primary_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(ContextRefreshCartoonDialog), findsNothing);
        expect(find.byType(OfflineQrSyncSheet), findsOneWidget);

        // Close OfflineQrSyncSheet & do 3rd pull-to-refresh -> cooldown suppresses
        Navigator.of(tester.element(find.byType(OfflineQrSyncSheet))).pop();
        await tester.pumpAndSettle();
        await tester.fling(
          find.byType(SingleChildScrollView).first,
          const Offset(0, 320),
          1000,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(find.byType(ContextRefreshCartoonDialog), findsNothing);

        tripDetailVm.dispose();
        authVm.dispose();
        connectivity.dispose();
        syncService.dispose();
      },
    );

    testWidgets(
      '3. TripsHomeTab: 2 rapid pull-to-refreshes show Waiting for a friend trip to appear? cartoon with Join Trip via QR',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'kith_user': jsonEncode(user.toJson()),
          'kith_trips': jsonEncode([testTrip.toJson()]),
        });
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        await storage.saveUser(user.toJson());
        await storage.saveTrips([testTrip.toJson()]);

        final mockHttp = MockClient(
          (req) async => http.Response(jsonEncode({'data': [testTrip.toJson()]}), 200),
        );
        final apiClient = ApiClient(httpClient: mockHttp);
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
        final authVm =
            AuthViewModel(userRepo: UserRepository(authService: authService));
        await authVm.initSession();
        final homeVm = HomeViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
          eventBus: eventBus,
        );
        await homeVm.loadTrips(user.id);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<SyncService>.value(value: syncService),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
            ],
            child: const MaterialApp(
              home: Scaffold(body: TripsHomeTab()),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // 1st pull -> no dialog
        await tester.fling(find.byType(ListView).first, const Offset(0, 320), 1000);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(find.byType(ContextRefreshCartoonDialog), findsNothing);

        // 2nd pull -> Waiting for a friend's trip to appear?
        await tester.fling(find.byType(ListView).first, const Offset(0, 320), 1000);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();

        expect(find.byType(ContextRefreshCartoonDialog), findsOneWidget);
        expect(
          find.text("Waiting for a friend's trip to appear?"),
          findsOneWidget,
        );
        expect(find.text('Join Trip via QR'), findsOneWidget);

        homeVm.dispose();
        authVm.dispose();
        syncService.dispose();
      },
    );
  });
}

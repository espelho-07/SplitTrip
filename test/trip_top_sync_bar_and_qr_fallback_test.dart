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
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/offline_qr_sync_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.now();
  final user = GuestUser(
    id: 'user_darpan',
    displayName: 'Darpan',
    anonymousToken: 'valid-token',
    kithId: 'KITH-DARP-1234',
    recoveryKey: 'KITH-DARP-1111',
    createdAt: now,
  );

  final testTrip = Trip(
    id: 'trip_goa',
    name: 'Goa Squad',
    inviteCode: 'GOA123',
    creatorId: 'user_darpan',
    createdAt: now,
    updatedAt: now,
    members: [
      TripMember(
        id: 'm_darpan',
        userId: 'user_darpan',
        displayName: 'Darpan',
        role: 'creator',
        joinedAt: now,
      ),
      TripMember(
        id: 'm_meet',
        userId: 'user_meet',
        displayName: 'Meet',
        role: 'member',
        joinedAt: now,
      ),
    ],
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'kith_user': jsonEncode(user.toJson()),
      'kith_trips': jsonEncode([testTrip.toJson()]),
    });
  });

  testWidgets(
    'Top Sync Bar shows during active sync, collapses on completion, and pull-to-refresh surfaces Scan Friend QR -> OfflineQrSyncSheet',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorageService(prefs);
      await storage.saveUser(user.toJson());
      await storage.saveTrips([testTrip.toJson()]);
      final mockHttp = MockClient((request) async {
        if (request.url.path.endsWith('/health')) {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response(jsonEncode({'data': testTrip.toJson()}), 200);
      });
      final apiClient = ApiClient(httpClient: mockHttp);
      final syncService = SyncService(storage);
      final connectivityService = ConnectivityService(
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
              value: connectivityService,
            ),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<TripDetailViewModel>.value(
              value: tripDetailVm,
            ),
          ],
          child: MaterialApp(
            home: TripDetailView(tripId: testTrip.id),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 1. Active sync shows the top bar with "Syncing trip ledger & settlements..."
      syncService.setStatusForTesting(SyncStatus.syncing);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('trip_detail_top_sync_bar')), findsOneWidget);
      expect(find.text('Syncing trip ledger & settlements...'), findsOneWidget);

      // Collapses once sync completes
      syncService.setStatusForTesting(SyncStatus.synced);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.byKey(const Key('trip_detail_top_sync_bar')), findsNothing);

      // 2. Pull-to-refresh surfaces "Looking like some expenses are missing?" + Scan Friend's QR
      await tester.fling(
        find.byType(SingleChildScrollView).first,
        const Offset(0, 320),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('missing_expenses_qr_banner')), findsOneWidget);
      expect(find.text('Looking like some expenses are missing?'), findsOneWidget);
      expect(find.text("Scan Friend's QR"), findsOneWidget);

      // 3. Tapping "Scan Friend's QR" opens OfflineQrSyncSheet
      await tester.tap(find.byKey(const Key('scan_friends_qr_banner_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(OfflineQrSyncSheet), findsOneWidget);

      tripDetailVm.dispose();
      authVm.dispose();
      connectivityService.dispose();
      syncService.dispose();
    },
  );
}

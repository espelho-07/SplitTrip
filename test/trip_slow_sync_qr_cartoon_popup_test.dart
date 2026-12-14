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
import 'package:kith_app/presentation/widgets/offline/slow_sync_qr_tip_dialog.dart';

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

  final trip1 = Trip(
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

  final trip2 = Trip(
    id: 'trip_manali',
    name: 'Manali Squad',
    creatorId: user.id,
    inviteCode: 'MAN123',
    currencyCode: 'INR',
    members: trip1.members,
    createdAt: now,
    updatedAt: now,
  );

  Future<({
    LocalStorageService storage,
    ApiClient apiClient,
    SyncService syncService,
    ConnectivityService connectivity,
    TripRepository tripRepo,
    ExpenseRepository expenseRepo,
    NotificationService notifService,
    P2PSyncService p2pService,
    AuthViewModel authVm,
    TripDetailViewModel tripDetailVm,
  })> buildDeps(Trip activeTrip) async {
    SharedPreferences.setMockInitialValues({
      'kith_user': jsonEncode(user.toJson()),
      'kith_trips': jsonEncode([trip1.toJson(), trip2.toJson()]),
    });
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    await storage.saveUser(user.toJson());
    await storage.saveTrips([trip1.toJson(), trip2.toJson()]);

    final mockHttp = MockClient((req) async {
      if (req.url.path.endsWith('/health')) {
        return http.Response(jsonEncode({'status': 'ok'}), 200);
      }
      return http.Response(jsonEncode({'data': activeTrip.toJson()}), 200);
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
    await tripDetailVm.loadTrip(activeTrip.id, user.id);

    return (
      storage: storage,
      apiClient: apiClient,
      syncService: syncService,
      connectivity: connectivity,
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      notifService: notifService,
      p2pService: p2pService,
      authVm: authVm,
      tripDetailVm: tripDetailVm,
    );
  }

  Widget wrapTripDetail(
    String tripId,
    dynamic d,
  ) {
    return MultiProvider(
      providers: [
        Provider<LocalStorageService>.value(value: d.storage),
        Provider<ApiClient>.value(value: d.apiClient),
        Provider<SyncService>.value(value: d.syncService),
        Provider<TripRepository>.value(value: d.tripRepo),
        Provider<ExpenseRepository>.value(value: d.expenseRepo),
        Provider<NotificationService>.value(value: d.notifService),
        Provider<P2PSyncService>.value(value: d.p2pService),
        ChangeNotifierProvider<ConnectivityService>.value(value: d.connectivity),
        ChangeNotifierProvider<AuthViewModel>.value(value: d.authVm),
        ChangeNotifierProvider<TripDetailViewModel>.value(value: d.tripDetailVm),
      ],
      child: MaterialApp(home: TripDetailView(tripId: tripId)),
    );
  }

  group('Smart-Timed 4s Slow Sync QR Cartoon Pop-up', () {
    testWidgets(
      '1. Does NOT show SlowSyncQrTipDialog when sync finishes within 2 seconds',
      (tester) async {
        final d = await buildDeps(trip1);
        await tester.pumpWidget(wrapTripDetail(trip1.id, d));
        await tester.pump();

        // Sync completes at 2s
        await tester.pump(const Duration(seconds: 2));
        d.syncService.setStatusForTesting(SyncStatus.synced);
        await tester.pump(const Duration(seconds: 3));

        expect(find.byType(SlowSyncQrTipDialog), findsNothing);

        d.tripDetailVm.dispose();
        d.authVm.dispose();
        d.connectivity.dispose();
        d.syncService.dispose();
      },
    );

    testWidgets(
      '2. Shows SlowSyncQrTipDialog after 4s ongoing sync, opens OfflineQrSyncSheet on Scan Friend QR Now, and does not spam second trip',
      (tester) async {
        final d = await buildDeps(trip1);
        d.syncService.setProgressForTesting(0.65);

        await tester.pumpWidget(wrapTripDetail(trip1.id, d));
        await tester.pump();

        // Keep sync active past the 4-second grace window
        d.syncService.setStatusForTesting(SyncStatus.syncing);
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.byType(SlowSyncQrTipDialog), findsOneWidget);
        expect(find.byKey(const Key('slow_sync_qr_cartoon_paint')), findsOneWidget);
        expect(find.text('Cloud sync in progress • 65%'), findsOneWidget);
        expect(
          find.text('Cloud taking a moment? Sync instantly via QR!'),
          findsOneWidget,
        );

        // Tap "Scan Friend's QR Now" -> closes dialog and opens OfflineQrSyncSheet
        await tester.tap(find.byKey(const Key('slow_sync_scan_qr_now_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(SlowSyncQrTipDialog), findsNothing);
        expect(find.byType(OfflineQrSyncSheet), findsOneWidget);

        // Close OfflineQrSyncSheet and open second trip in same session -> no repeat spam
        Navigator.of(tester.element(find.byType(OfflineQrSyncSheet))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await d.tripDetailVm.loadTrip(trip2.id, user.id);
        await tester.pumpWidget(wrapTripDetail(trip2.id, d));
        await tester.pump();
        d.syncService.setStatusForTesting(SyncStatus.syncing);
        await tester.pump(const Duration(seconds: 5));

        expect(find.byType(SlowSyncQrTipDialog), findsNothing);

        d.tripDetailVm.dispose();
        d.authVm.dispose();
        d.connectivity.dispose();
        d.syncService.dispose();
      },
    );
  });
}

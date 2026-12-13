import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/views/notifications/notifications_view.dart';
import 'package:kith_app/presentation/views/trip/creator_deleted_trip_view.dart';
import 'package:kith_app/presentation/views/trip/deleted_trips_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<({
    LocalDatabaseService db,
    LocalStorageService storage,
    SyncService syncService,
    AppEventBus eventBus,
    TripRepository tripRepo,
    AuthViewModel authVm,
    HomeViewModel homeVm,
    NotificationService notifService,
    Trip trip,
    GuestUser creator,
  })> buildHarness({bool asCreator = true}) async {
    final db = LocalDatabaseService.inMemory();
    final storage = await LocalStorageService.init(dbService: db);
    final now = DateTime.now();

    final creator = GuestUser(
      id: 'usr_creator',
      kithId: 'KITH-CREA-0001',
      displayName: 'Darpan',
      recoveryKey: 'KITH-CREA-1111',
      anonymousToken: 'tok_creator',
      createdAt: now,
    );
    final member = GuestUser(
      id: 'usr_member',
      kithId: 'KITH-MEMB-0002',
      displayName: 'Nil',
      recoveryKey: 'KITH-MEMB-2222',
      anonymousToken: 'tok_member',
      createdAt: now,
    );
    await storage.saveUser((asCreator ? creator : member).toJson());

    final trip = Trip(
      id: 'trip_bin_01',
      name: 'Goa Reunion',
      creatorId: creator.id,
      inviteCode: 'GOAREU',
      currencyCode: 'INR',
      createdAt: now,
      updatedAt: now,
      members: [
        TripMember(id: 'm1', userId: creator.id, displayName: 'Darpan', role: 'creator', joinedAt: now),
        TripMember(id: 'm2', userId: member.id, displayName: 'Nil', role: 'member', joinedAt: now),
      ],
    );
    await storage.saveTrips([trip.toJson()]);

    final mockHttp = MockClient((req) async {
      if (req.url.path.endsWith('/trips/deleted')) {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path.endsWith('/reopen')) {
        final reopened = trip.copyWith(
          lifecycleState: TripLifecycle.active,
          isDeletedByCreator: false,
        );
        return http.Response(jsonEncode({'data': reopened.toJson()}), 200);
      }
      if (req.url.path.endsWith('/reopen-request')) {
        return http.Response(jsonEncode({'data': {'id': 'trr_1', 'status': 'PENDING'}}), 201);
      }
      if (req.url.path.endsWith('/notifications')) {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      return http.Response(jsonEncode({'data': {'deleted': true}}), 200);
    });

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
    final authVm = AuthViewModel(userRepo: UserRepository(authService: authService));
    final homeVm = HomeViewModel(
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      eventBus: eventBus,
    );
    final notifService = NotificationService(storage);

    return (
      db: db,
      storage: storage,
      syncService: syncService,
      eventBus: eventBus,
      tripRepo: tripRepo,
      authVm: authVm,
      homeVm: homeVm,
      notifService: notifService,
      trip: trip,
      creator: creator,
    );
  }

  group('Creator Deleted Trips Bin & Reopen Flow', () {
    testWidgets('1. Creator deletes active trip -> appears in DeletedTripsView -> 1-tap Reopen restores active trip', (tester) async {
      final h = await buildHarness(asCreator: true);

      // Creator soft-deletes trip
      await h.tripRepo.deleteTrip(h.trip.id);
      expect(h.tripRepo.getCachedTrips().where((t) => t.id == h.trip.id), isEmpty);
      final bin = await h.tripRepo.getDeletedTrips(syncRemote: false);
      expect(bin.length, 1);
      expect(bin.first.isDeletedByCreator, isTrue);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: h.storage),
            Provider<TripRepository>.value(value: h.tripRepo),
            ChangeNotifierProvider<AuthViewModel>.value(value: h.authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: h.homeVm),
          ],
          child: const MaterialApp(home: DeletedTripsView()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Deleted Trips'), findsOneWidget);
      expect(find.text('Goa Reunion'), findsOneWidget);
      expect(find.text('Reopen Trip'), findsOneWidget);
      expect(find.text('Delete Forever'), findsOneWidget);

      await tester.tap(find.byKey(Key('reopen_trip_btn_${h.trip.id}')));
      await tester.pumpAndSettle();

      expect(find.text('No Deleted Trips'), findsOneWidget);
      final restored = h.tripRepo.getCachedTrips().firstWhere((t) => t.id == h.trip.id);
      expect(restored.lifecycleState, TripLifecycle.active);
      expect(restored.isDeletedByCreator, isFalse);

      h.homeVm.dispose();
      h.authVm.dispose();
      h.syncService.dispose();
      h.eventBus.dispose();
      h.db.dispose();
    });

    testWidgets('2. Joined member sees cartoon + Request Owner to Reopen -> disables to Reopen Request Sent', (tester) async {
      final h = await buildHarness(asCreator: false);
      bool requested = false;

      await tester.pumpWidget(
        MaterialApp(
          home: CreatorDeletedTripView(
            tripName: 'Goa Reunion',
            requestAlreadySent: h.storage.hasSentReopenRequest(h.trip.id),
            onRequestReopen: () async {
              requested = true;
              await h.tripRepo.requestReopenFromDeletedTrip(h.trip.id);
            },
            onViewSummary: () {},
            onBackToTrips: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Uff! Looking like this trip has been deleted'), findsOneWidget);
      expect(find.text('Request Owner to Reopen'), findsOneWidget);
      expect(find.text('View Final Hisab & Summary'), findsOneWidget);
      expect(find.text('Back to Trips'), findsOneWidget);

      await tester.tap(find.byKey(const Key('request_owner_reopen_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(requested, isTrue);
      expect(h.storage.hasSentReopenRequest(h.trip.id), isTrue);
      expect(find.text('Reopen Request Sent ✓'), findsOneWidget);

      h.homeVm.dispose();
      h.authVm.dispose();
      h.syncService.dispose();
      h.eventBus.dispose();
      h.db.dispose();
    });

    testWidgets('3. Creator taps TRIP_REOPEN_REQUESTED notification -> taps Reopen Trip -> restores trip to active', (tester) async {
      final h = await buildHarness(asCreator: true);
      await h.tripRepo.deleteTrip(h.trip.id);

      final notifItem = AppNotificationItem(
        id: 'notif_reopen_1',
        title: 'Reopen Request',
        description: "Nil requested to reopen 'Goa Reunion'",
        type: NotificationType.trip,
        subtype: 'TRIP_REOPEN_REQUESTED',
        actorName: 'Nil',
        tripName: 'Goa Reunion',
        tripId: h.trip.id,
        route: '/trip/${h.trip.id}?action=review_reopen&requestId=trr_1',
        timestamp: DateTime.now(),
      );
      await h.storage.saveNotifications([notifItem.toJson()]);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: h.storage),
            Provider<TripRepository>.value(value: h.tripRepo),
            Provider<NotificationService>.value(value: h.notifService),
            ChangeNotifierProvider<AuthViewModel>.value(value: h.authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: h.homeVm),
          ],
          child: const MaterialApp(home: NotificationsView()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text("Nil requested to reopen 'Goa Reunion'"), findsOneWidget);
      await tester.tap(find.text("Nil requested to reopen 'Goa Reunion'"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Reopen "Goa Reunion"?'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);
      expect(find.text('Reopen Trip'), findsOneWidget);

      await tester.tap(find.byKey(const Key('reopen_notif_approve_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final restored = h.tripRepo.getCachedTrips().firstWhere((t) => t.id == h.trip.id);
      expect(restored.lifecycleState, TripLifecycle.active);
      expect(restored.isDeletedByCreator, isFalse);

      h.homeVm.dispose();
      h.authVm.dispose();
      h.syncService.dispose();
      h.eventBus.dispose();
      h.db.dispose();
    });
  });
}

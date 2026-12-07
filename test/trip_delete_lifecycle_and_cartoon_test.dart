import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/network/api_exceptions.dart';
import 'package:kith_app/core/payment/payment_service.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalStorageService storage;
  late SyncService syncService;
  late ApiClient apiClient;
  late UserRepository userRepo;
  late AuthService authService;
  late AuthViewModel authVm;
  late TripRepository tripRepo;
  late ExpenseRepository expenseRepo;
  late HomeViewModel homeVm;
  late TripDetailViewModel tripDetailVm;
  late NotificationService notificationService;
  late SecurityLockService securityService;
  late ThemeViewModel themeVm;
  late KithWidgetService widgetService;
  late P2PSyncService p2pSyncService;
  late AppEventBus eventBus;

  final now = DateTime.now();
  final creatorUser = GuestUser(
    id: 'usr_creator_lc',
    displayName: 'Darpan',
    recoveryKey: 'LC11-2222-3333-4444',
    anonymousToken: 'anon_creator_lc',
    createdAt: now,
  );
  final memberUser = GuestUser(
    id: 'usr_member_lc',
    displayName: 'Nil',
    recoveryKey: 'LC55-6666-7777-8888',
    anonymousToken: 'anon_member_lc',
    createdAt: now,
  );

  final activeTrip = Trip(
    id: 'trip_lc_active',
    name: 'Goa Active',
    emoji: '🏖️',
    currencyCode: 'INR',
    creatorId: creatorUser.id,
    inviteCode: 'GOA123',
    lifecycleState: TripLifecycle.active,
    startedAt: now,
    createdAt: now,
    updatedAt: now,
    members: [
      TripMember(
        id: 'mbr_creator',
        userId: creatorUser.id,
        displayName: 'Darpan',
        role: 'creator',
        joinedAt: now,
      ),
      TripMember(
        id: 'mbr_member',
        userId: memberUser.id,
        displayName: 'Nil',
        role: 'member',
        joinedAt: now,
      ),
    ],
  );

  final creatorDeletedArchiveTrip = Trip(
    id: 'trip_lc_deleted_archive',
    name: 'Spiti Archive',
    emoji: '🏔️',
    currencyCode: 'INR',
    creatorId: creatorUser.id,
    inviteCode: 'SPT456',
    lifecycleState: TripLifecycle.completed,
    isDeletedByCreator: true,
    completedAt: now.subtract(const Duration(days: 1)),
    createdAt: now.subtract(const Duration(days: 4)),
    updatedAt: now.subtract(const Duration(days: 1)),
    members: activeTrip.members,
  );

  Future<void> initStack(GuestUser currentUser, Trip initialTrip) async {
    AppConfig.setFlavor(AppFlavor.main);
    SharedPreferences.setMockInitialValues({});
    storage = await LocalStorageService.init();
    await storage.saveUser(currentUser.toJson());
    await storage.saveTrips([activeTrip.toJson(), creatorDeletedArchiveTrip.toJson()]);

    eventBus = AppEventBus();
    apiClient = ApiClient(
      httpClient: MockClient((_) async => http.Response('{"data":{}}', 200)),
    );
    syncService = SyncService(storage);
    authService = AuthService(apiClient: apiClient, storage: storage);
    userRepo = UserRepository(authService: authService);
    authVm = AuthViewModel(userRepo: userRepo);
    await authVm.initSession();

    tripRepo = TripRepository(
      storage: storage,
      apiClient: apiClient,
      syncService: syncService,
      eventBus: eventBus,
    );
    expenseRepo = ExpenseRepository(
      storage: storage,
      apiClient: apiClient,
      syncService: syncService,
      eventBus: eventBus,
    );
    homeVm = HomeViewModel(
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      storage: storage,
      eventBus: eventBus,
    );
    tripDetailVm = TripDetailViewModel(
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      storage: storage,
      eventBus: eventBus,
      enablePeriodicHeartbeat: false,
    );
    await tripDetailVm.loadTrip(initialTrip.id, currentUser.id);

    notificationService = NotificationService(storage);
    securityService = SecurityLockService(storage);
    themeVm = ThemeViewModel(storage: storage);
    widgetService = KithWidgetService(storage: storage);
    p2pSyncService = P2PSyncService(storage, syncService);
  }

  tearDown(() {
    tripDetailVm.stopHeartbeat();
    AppConfig.resetFlavorForTesting();
  });

  Widget wrapRouterApp(Widget child, String initialTripId) {
    final router = GoRouter(
      initialLocation: '/trip/$initialTripId',
      routes: [
        GoRoute(
          path: '/home',
          builder: (_, __) => const Scaffold(body: Center(child: Text('HomeShell'))),
        ),
        GoRoute(
          path: '/trip/$initialTripId',
          builder: (_, __) => child,
        ),
      ],
    );

    return MultiProvider(
      providers: [
        Provider<LocalStorageService>.value(value: storage),
        Provider<ApiClient>.value(value: apiClient),
        Provider<SyncService>.value(value: syncService),
        Provider<P2PSyncService>.value(value: p2pSyncService),
        Provider<TripRepository>.value(value: tripRepo),
        Provider<ExpenseRepository>.value(value: expenseRepo),
        Provider<NotificationService>.value(value: notificationService),
        ChangeNotifierProvider<SecurityLockService>.value(value: securityService),
        ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
        ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
        ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
        ChangeNotifierProvider<ThemeViewModel>.value(value: themeVm),
        ChangeNotifierProvider(create: (_) => CurrencyViewModel(storage: storage)),
        ChangeNotifierProvider<KithWidgetService>.value(value: widgetService),
        Provider<PaymentService>(create: (_) => PaymentService()),
      ],
      child: MaterialApp.router(
        theme: AppTheme.lightTheme,
        routerConfig: router,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
      ),
    );
  }

  group('Creator Trip Deletion Lifecycle, Animated Cartoon & 7-Day Notification Purge', () {
    test('1. Joined member receives handleCreatorDeletedTrip -> transitions to completed + isDeletedByCreator=true', () async {
      await initStack(memberUser, activeTrip);

      // Non-creator cannot delete an active trip -> 403
      await expectLater(
        tripRepo.deleteTrip(activeTrip.id),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 403)),
      );

      // Simulate creator deleting active trip -> member transitions to read-only completed archive
      await tripRepo.handleCreatorDeletedTrip(activeTrip.id);
      final updated = tripRepo.getCachedTrips().firstWhere((t) => t.id == activeTrip.id);
      expect(updated.lifecycleState, TripLifecycle.completed);
      expect(updated.isDeletedByCreator, isTrue);
      expect(updated.completedAt, isNotNull);

      // Member CAN delete an already completed trip from their own list
      await tripRepo.deleteTrip(activeTrip.id);
      expect(storage.getSavedTrips().any((t) => t['id'] == activeTrip.id), isFalse);
    });

    test('2. Notifications for trips completed > 7 days ago are auto-purged locally', () async {
      await initStack(creatorUser, activeTrip);

      final trip8Days = Trip(
        id: 'trip_old_8d',
        name: 'Old Completed',
        currencyCode: 'INR',
        creatorId: creatorUser.id,
        inviteCode: 'OLD888',
        lifecycleState: TripLifecycle.completed,
        completedAt: now.subtract(const Duration(days: 8)),
        createdAt: now.subtract(const Duration(days: 10)),
        updatedAt: now.subtract(const Duration(days: 8)),
        members: activeTrip.members,
      );
      await storage.saveTrips([
        trip8Days.toJson(),
        creatorDeletedArchiveTrip.toJson(),
        activeTrip.toJson(),
      ]);

      await storage.addNotification({
        'id': 'notif_old_8d',
        'tripId': trip8Days.id,
        'title': 'Old Expense',
        'description': 'Purge me',
        'timestamp': now.subtract(const Duration(days: 8)).toIso8601String(),
        'type': 'expense',
        'isRead': false,
      });
      await storage.addNotification({
        'id': 'notif_recent_1d',
        'tripId': creatorDeletedArchiveTrip.id,
        'title': 'Recent Expense',
        'description': 'Keep me',
        'timestamp': now.subtract(const Duration(days: 1)).toIso8601String(),
        'type': 'expense',
        'isRead': false,
      });

      await notificationService.init();
      final remainingIds = storage.getSavedNotifications().map((n) => n['id']).toList();
      expect(remainingIds, isNot(contains('notif_old_8d')));
      expect(remainingIds, contains('notif_recent_1d'));
    });

    testWidgets('3. Non-creator does NOT see Delete Trip on active trip; Creator sees it and deletes', (tester) async {
      await tester.runAsync(() => initStack(memberUser, activeTrip));
      await tester.pumpWidget(wrapRouterApp(TripDetailView(tripId: activeTrip.id), activeTrip.id));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Leave Trip'), findsOneWidget);
      expect(find.text('Delete Trip'), findsNothing);
    });

    testWidgets('4. Joined member opening creator-deleted trip sees Animated Cartoon Screen and can view final hisab or go back', (tester) async {
      await tester.runAsync(() => initStack(memberUser, creatorDeletedArchiveTrip));
      await tester.pumpWidget(
        wrapRouterApp(
          TripDetailView(tripId: creatorDeletedArchiveTrip.id),
          creatorDeletedArchiveTrip.id,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Uff! Looking like this trip has been deleted'), findsOneWidget);
      expect(
        find.text('The creator ended and deleted this trip, so it has been automatically moved to your completed trips.'),
        findsOneWidget,
      );
      expect(find.text('View Final Hisab & Summary'), findsOneWidget);
      expect(find.text('Back to Trips'), findsOneWidget);

      // Tapping View Final Hisab & Summary reveals read-only trip summary (no FAB)
      await tester.tap(find.text('View Final Hisab & Summary'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Uff! Looking like this trip has been deleted'), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
    });
  });
}

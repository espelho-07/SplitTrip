import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/payment/payment_service.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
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
import 'package:kith_app/presentation/views/trip/manage_members_view.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/trip_members_view.dart';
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

  final now = DateTime.now();
  final darpanUser = GuestUser(
    id: 'usr_darpan_add_member',
    displayName: 'Darpan Parmar',
    recoveryKey: 'AM11-2222-3333-4444',
    anonymousToken: 'anon_am_token',
    createdAt: now,
  );

  final sampleTrip = Trip(
    id: 'trip_add_member_reg',
    name: 'Manali Roadtrip',
    emoji: '🏔️',
    creatorId: 'usr_darpan_add_member',
    coverGradientIndex: 0,
    currencyCode: 'INR',
    inviteCode: 'MAN777',
    lifecycleState: TripLifecycle.active,
    startedAt: now,
    members: [
      TripMember(
        id: 'mbr_darpan',
        userId: 'usr_darpan_add_member',
        displayName: 'Darpan Parmar',
        role: 'creator',
        joinedAt: now,
      ),
    ],
    createdAt: now,
    updatedAt: now,
  );

  setUp(() async {
    AppConfig.setFlavor(AppFlavor.main);
    SharedPreferences.setMockInitialValues({});
    storage = await LocalStorageService.init();
    syncService = SyncService(storage);
    apiClient = ApiClient();
    authService = AuthService(apiClient: apiClient, storage: storage);
    userRepo = UserRepository(authService: authService);
    authVm = AuthViewModel(userRepo: userRepo);

    await storage.saveUser(darpanUser.toJson());
    await authVm.initSession();

    tripRepo = TripRepository(
      storage: storage,
      syncService: syncService,
      apiClient: apiClient,
    );
    expenseRepo = ExpenseRepository(
      storage: storage,
      syncService: syncService,
      apiClient: apiClient,
    );
    await storage.saveTrips([sampleTrip.toJson()]);

    homeVm = HomeViewModel(
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      storage: storage,
    );
    tripDetailVm = TripDetailViewModel(
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      storage: storage,
      enablePeriodicHeartbeat: false,
    );
    await tripDetailVm.loadTrip(sampleTrip.id, darpanUser.id);

    notificationService = NotificationService(storage);
    securityService = SecurityLockService(storage);
    themeVm = ThemeViewModel(storage: storage);
    widgetService = KithWidgetService(storage: storage);
    p2pSyncService = P2PSyncService(storage, syncService);
  });

  tearDown(() {
    tripDetailVm.stopHeartbeat();
    AppConfig.resetFlavorForTesting();
  });

  Widget wrapApp(Widget child) {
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
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        home: child,
      ),
    );
  }

  Future<void> runWithoutFrameworkErrors(Future<void> Function() body) async {
    final errors = <FlutterErrorDetails>[];
    final prev = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details);
    try {
      await body();
    } finally {
      FlutterError.onError = prev;
    }
    expect(errors, isEmpty, reason: 'Unexpected FlutterErrors: $errors');
  }

  group('Add Member lifecycle & _dependents.isEmpty crash regression tests', () {
    testWidgets('TripDetailView Add Friend sheet submits, pops, and pumps frames with zero errors', (tester) async {
      await runWithoutFrameworkErrors(() async {
        await tester.pumpWidget(wrapApp(TripDetailView(tripId: sampleTrip.id)));
        await tester.pumpAndSettle();

        await tester.tap(find.text('+ Add'));
        await tester.pumpAndSettle();

        expect(find.text('Add Friend to Trip'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Rohan Verma');
        await tester.tap(find.text('Add Member'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();

        expect(find.text('Add Friend to Trip'), findsNothing);
        expect(
          tripDetailVm.trip?.members.any((m) => m.displayName == 'Rohan Verma'),
          isTrue,
        );
      });
    });

    testWidgets('TripMembersView Quick Add sheet submits, pops, and pumps frames with zero errors', (tester) async {
      await runWithoutFrameworkErrors(() async {
        await tester.pumpWidget(wrapApp(TripMembersView(tripId: sampleTrip.id)));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Add friend'));
        await tester.pumpAndSettle();

        expect(find.text('Add friend'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Kabir Nair');
        await tester.tap(find.text('Add to trip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();

        expect(find.text('Kabir Nair'), findsOneWidget);
      });
    });

    testWidgets('ManageMembersView Add Member sheet submits, pops, and pumps frames with zero errors', (tester) async {
      await runWithoutFrameworkErrors(() async {
        await tester.pumpWidget(wrapApp(ManageMembersView(tripId: sampleTrip.id)));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.person_add_alt_1_rounded));
        await tester.pumpAndSettle();

        expect(find.text('Add Trip Member'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Ananya Roy');
        await tester.tap(find.text('Add'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();

        expect(find.text('Ananya Roy'), findsOneWidget);
      });
    });

    test('5G/Wi-Fi connectivity clears offline status even when Render cold-start probe is slow', () async {
      final slowBackendApi = ApiClient();
      final conn = ConnectivityService(
        apiClient: slowBackendApi,
        syncService: syncService,
        internetProbe: () async => true,
        enableNativeNetworkEvents: false,
      );
      syncService.attachConnectivityService(conn, apiClient: slowBackendApi);

      // Simulate earlier offline drop
      await conn.handleConnectivityPlusResults([ConnectivityResult.none]);
      expect(conn.isOnline, isFalse);
      expect(syncService.currentStatus, SyncStatus.offline);

      // Simulate 5G/Wi-Fi active while backend is cold-starting
      final online = await conn.handleConnectivityPlusResults([ConnectivityResult.mobile]);
      expect(online, isTrue);
      expect(conn.isOnline, isTrue);
      expect(syncService.currentStatus, isNot(SyncStatus.offline));

      conn.dispose();
    });
  });
}

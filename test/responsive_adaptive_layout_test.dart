import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/design_system/kith_responsive.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/ble_discovery_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/ble_gatt_sync_layer.dart';
import 'package:kith_app/data/sync/cascade_offline_sync_orchestrator.dart';
import 'package:kith_app/data/sync/nearby_lan_auto_layer.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/add_expense_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/create_trip_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/add_expense/add_expense_view.dart';
import 'package:kith_app/presentation/views/trip/create_trip_view.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/trips_home_tab.dart';
import 'package:kith_app/presentation/views/trip/widgets/offline_qr_sync_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ViewportSpec {
  final String label;
  final Size size;
  final double textScaleFactor;
  final KithSizeClass expectedSizeClass;

  const _ViewportSpec({
    required this.label,
    required this.size,
    required this.textScaleFactor,
    required this.expectedSizeClass,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const viewports = <_ViewportSpec>[
    _ViewportSpec(
      label: 'Compact Phone (320x640 @ 1.2x)',
      size: Size(320, 640),
      textScaleFactor: 1.2,
      expectedSizeClass: KithSizeClass.compactPhone,
    ),
    _ViewportSpec(
      label: 'Standard Phone (393x852 @ 1.0x)',
      size: Size(393, 852),
      textScaleFactor: 1.0,
      expectedSizeClass: KithSizeClass.standardPhone,
    ),
    _ViewportSpec(
      label: 'Foldable / Tablet (768x1024 @ 1.0x)',
      size: Size(768, 1024),
      textScaleFactor: 1.0,
      expectedSizeClass: KithSizeClass.tabletOrFoldable,
    ),
  ];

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
  late CreateTripViewModel createTripVm;
  late AddExpenseViewModel addExpenseVm;
  late NotificationService notificationService;
  late SecurityLockService securityService;
  late ThemeViewModel themeVm;
  late KithWidgetService widgetService;
  late P2PSyncService p2pSyncService;
  late CascadeOfflineSyncOrchestrator orchestrator;

  final now = DateTime.now();
  final darpanUser = GuestUser(
    id: 'usr_darpan_resp',
    displayName: 'Darpan Parmar',
    recoveryKey: 'RESP-1111-2222-3333',
    anonymousToken: 'anon_resp_token',
    createdAt: now,
  );

  final activeTrip = Trip(
    id: 'trip_goa_resp',
    name: 'Goa & Gokarna Long Weekend Roadtrip',
    emoji: '🌴',
    creatorId: 'usr_darpan_resp',
    coverGradientIndex: 1,
    currencyCode: 'INR',
    inviteCode: 'GOA999',
    lifecycleState: TripLifecycle.active,
    startedAt: now,
    members: [
      TripMember(
        id: 'mbr_darpan',
        userId: 'usr_darpan_resp',
        displayName: 'Darpan Parmar',
        role: 'creator',
        joinedAt: now,
      ),
      TripMember(
        id: 'mbr_rahul',
        userId: 'usr_rahul_resp',
        displayName: 'Rahul Sharma',
        role: 'member',
        joinedAt: now,
      ),
    ],
    createdAt: now,
    updatedAt: now,
  );

  final pastTrip1 = Trip(
    id: 'trip_manali_resp',
    name: 'Manali Snow Retreat',
    emoji: '🏔️',
    creatorId: 'usr_darpan_resp',
    coverGradientIndex: 2,
    currencyCode: 'INR',
    inviteCode: 'MNL111',
    lifecycleState: TripLifecycle.completed,
    startedAt: now.subtract(const Duration(days: 30)),
    completedAt: now.subtract(const Duration(days: 25)),
    members: activeTrip.members,
    createdAt: now.subtract(const Duration(days: 30)),
    updatedAt: now.subtract(const Duration(days: 25)),
  );

  final pastTrip2 = Trip(
    id: 'trip_coorg_resp',
    name: 'Coorg Coffee Trails',
    emoji: '☕',
    creatorId: 'usr_darpan_resp',
    coverGradientIndex: 3,
    currencyCode: 'INR',
    inviteCode: 'CRG222',
    lifecycleState: TripLifecycle.completed,
    startedAt: now.subtract(const Duration(days: 60)),
    completedAt: now.subtract(const Duration(days: 55)),
    members: activeTrip.members,
    createdAt: now.subtract(const Duration(days: 60)),
    updatedAt: now.subtract(const Duration(days: 55)),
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
    createTripVm = CreateTripViewModel(
      tripRepo: tripRepo,
    );
    addExpenseVm = AddExpenseViewModel(expenseRepo: expenseRepo);
    notificationService = NotificationService(storage);
    securityService = SecurityLockService(storage);
    themeVm = ThemeViewModel(storage: storage);
    widgetService = KithWidgetService(storage: storage);
    p2pSyncService = P2PSyncService(storage, syncService);
    final connectivity = ConnectivityService();
    orchestrator = CascadeOfflineSyncOrchestrator(
      bleLayer: BleGattSyncLayer(
        bleService: BleDiscoveryService(),
        syncService: syncService,
        storage: storage,
      ),
      lanLayer: NearbyLanAutoLayer(
        p2pService: p2pSyncService,
        syncService: syncService,
        storage: storage,
      ),
      syncService: syncService,
      connectivity: connectivity,
      storage: storage,
    );

    await storage.saveTrips([
      activeTrip.toJson(),
      pastTrip1.toJson(),
      pastTrip2.toJson(),
    ]);
    final dinner = Expense(
      id: 'exp_dinner_resp',
      tripId: activeTrip.id,
      title: 'Beach Shack Dinner & Drinks',
      amountInPaise: 325000,
      category: ExpenseCategory.food,
      paidById: 'mbr_darpan',
      splits: const [
        ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 162500),
        ExpenseSplit(memberId: 'mbr_rahul', amountInPaise: 162500),
      ],
      createdAt: now,
      updatedAt: now,
    );
    await storage.saveExpenses(activeTrip.id, [dinner.toJson()]);
    await homeVm.loadTrips(darpanUser.id);
    await tripDetailVm.loadTrip(activeTrip.id, darpanUser.id);
  });

  tearDown(() {
    tripDetailVm.stopHeartbeat();
    orchestrator.dispose();
    AppConfig.resetFlavorForTesting();
  });

  Widget wrapApp(Widget child, {double textScaleFactor = 1.0}) {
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
        ChangeNotifierProvider<CreateTripViewModel>.value(value: createTripVm),
        ChangeNotifierProvider<AddExpenseViewModel>.value(value: addExpenseVm),
        ChangeNotifierProvider<ThemeViewModel>.value(value: themeVm),
        ChangeNotifierProvider(create: (_) => CurrencyViewModel(storage: storage)),
        ChangeNotifierProvider<KithWidgetService>.value(value: widgetService),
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
        builder: (context, inner) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(textScaleFactor)),
            child: inner ?? const SizedBox.shrink(),
          );
        },
        home: child,
      ),
    );
  }

  Future<void> pumpAndAssertNoOverflow(
    WidgetTester tester,
    _ViewportSpec vp,
    Widget screen,
    Type expectedType,
  ) async {
    tester.view.physicalSize = vp.size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final errors = <FlutterErrorDetails>[];
    final prevHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };
    try {
      await tester.pumpWidget(wrapApp(screen, textScaleFactor: vp.textScaleFactor));
      await tester.pump(const Duration(milliseconds: 350));
    } finally {
      FlutterError.onError = prevHandler;
    }

    expect(
      errors,
      isEmpty,
      reason: 'Flutter errors on ${vp.label}:\n${errors.map((e) => e.exceptionAsString()).join('\n')}',
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(expectedType), findsOneWidget);

    // Flush any short-lived focus/field timers before tearing down the test.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }

  group('KithBreakpoints & Multi-Viewport Adaptive Layout Suite', () {
    test('KithBreakpoints resolves size classes and clamps textScaler', () {
      expect(KithBreakpoints.sizeClassForWidth(320), KithSizeClass.compactPhone);
      expect(KithBreakpoints.sizeClassForWidth(393), KithSizeClass.standardPhone);
      expect(KithBreakpoints.sizeClassForWidth(768), KithSizeClass.tabletOrFoldable);
      expect(
        KithBreakpoints.clampTextScaler(const TextScaler.linear(2.0)).scale(1.0),
        1.35,
      );
      expect(
        KithBreakpoints.clampTextScaler(const TextScaler.linear(0.5)).scale(1.0),
        0.85,
      );
    });

    for (final vp in viewports) {
      testWidgets('TripsHomeTab renders with zero overflow on ${vp.label}',
          (tester) async {
        await pumpAndAssertNoOverflow(
          tester,
          vp,
          const Scaffold(body: TripsHomeTab()),
          TripsHomeTab,
        );
      });

      testWidgets(
          'CreateTripView renders cleanly, updates destination icon & manages crew chips on ${vp.label}',
          (tester) async {
        await pumpAndAssertNoOverflow(
          tester,
          vp,
          const CreateTripView(),
          CreateTripView,
        );

        // Re-pump CreateTripView to verify interactive destination icon & crew chips
        tester.view.physicalSize = vp.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        await tester.pumpWidget(
          wrapApp(const CreateTripView(), textScaleFactor: vp.textScaleFactor),
        );
        await tester.pumpAndSettle();

        expect(find.text('Manali Trek'), findsOneWidget);
        expect(find.text('TRIP DATES (OPTIONAL)'), findsOneWidget);

        // Dynamic destination icon updates as user types
        final nameField = find.byKey(const Key('create_trip_name_field'));
        await tester.enterText(nameField, 'Manali Trek');
        await tester.pumpAndSettle();
        expect(createTripVm.emoji, '🏔️');

        await tester.enterText(nameField, 'Goa Trip');
        await tester.pumpAndSettle();
        expect(createTripVm.emoji, '🏖️');

        // Add & remove crew member chips
        final friendField = find.byKey(const Key('create_trip_friend_field'));
        final addBtn = find.byKey(const Key('create_trip_add_friend_btn'));

        await tester.ensureVisible(addBtn);
        await tester.pumpAndSettle();

        await tester.enterText(friendField, 'Neel');
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await tester.enterText(friendField, 'Rahul');
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        expect(find.text('3 crew'), findsOneWidget);
        expect(find.text('Neel'), findsOneWidget);
        expect(find.text('Rahul'), findsOneWidget);

        // Remove Neel
        final neelChip = find.ancestor(
          of: find.text('Neel'),
          matching: find.byType(Container),
        ).first;
        await tester.tap(
          find.descendant(of: neelChip, matching: find.byIcon(Icons.close_rounded)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Neel'), findsNothing);
        expect(find.text('2 crew'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('TripDetailView renders with zero overflow on ${vp.label}',
          (tester) async {
        await pumpAndAssertNoOverflow(
          tester,
          vp,
          TripDetailView(tripId: activeTrip.id),
          TripDetailView,
        );
      });

      testWidgets('AddExpenseView renders with zero overflow on ${vp.label}',
          (tester) async {
        await pumpAndAssertNoOverflow(
          tester,
          vp,
          AddExpenseView(tripId: activeTrip.id),
          AddExpenseView,
        );
      });

      testWidgets('OfflineQrSyncSheet renders with zero overflow on ${vp.label}',
          (tester) async {
        await pumpAndAssertNoOverflow(
          tester,
          vp,
          Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: OfflineQrSyncSheet(
                tripId: activeTrip.id,
                orchestrator: orchestrator,
              ),
            ),
          ),
          OfflineQrSyncSheet,
        );
      });
    }
  });
}

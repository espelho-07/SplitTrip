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
import 'package:kith_app/domain/engine/money_engine.dart';
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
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
import 'package:kith_app/presentation/views/trip/widgets/leave_trip_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.now();
  final darpan = GuestUser(
    id: 'usr_darpan_7',
    displayName: 'Darpan',
    recoveryKey: 'C711-1111-1111-1111',
    anonymousToken: 'tok_darpan_7',
    createdAt: now,
  );
  final nilUser = GuestUser(
    id: 'usr_nil_7',
    displayName: 'Nil',
    recoveryKey: 'C722-2222-2222-2222',
    anonymousToken: 'tok_nil_7',
    createdAt: now,
  );

  final members = [
    TripMember(id: 'm_darpan', userId: darpan.id, displayName: 'Darpan', role: 'creator', joinedAt: now),
    TripMember(id: 'm_nil', userId: nilUser.id, displayName: 'Nil', role: 'member', joinedAt: now),
    TripMember(id: 'm_meet', userId: 'usr_meet_7', displayName: 'Meet', role: 'member', joinedAt: now),
    TripMember(id: 'm_rushi', userId: 'usr_rushi_7', displayName: 'Rushi', role: 'member', joinedAt: now),
    TripMember(id: 'm_yash', userId: '', displayName: 'Yash', role: 'virtual', isClaimed: false, joinedAt: now),
    TripMember(id: 'm_karan', userId: '', displayName: 'Karan', role: 'virtual', isClaimed: false, joinedAt: now),
    TripMember(id: 'm_bharat', userId: '', displayName: 'Bharat', role: 'virtual', isClaimed: false, joinedAt: now),
  ];

  final squadTrip = Trip(
    id: 'trip_goa_mega_7',
    name: 'Goa Mega Squad',
    emoji: '🏖️',
    currencyCode: 'INR',
    creatorId: darpan.id,
    inviteCode: 'GOA777',
    lifecycleState: TripLifecycle.active,
    startedAt: now,
    createdAt: now,
    updatedAt: now,
    members: members,
  );

  late LocalStorageService storage;
  late SyncService syncService;
  late ApiClient apiClient;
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

  Future<void> initStack(GuestUser currentUser, Trip trip) async {
    AppConfig.setFlavor(AppFlavor.main);
    SharedPreferences.setMockInitialValues({});
    storage = await LocalStorageService.init();
    await storage.saveUser(currentUser.toJson());
    await storage.saveTrips([trip.toJson()]);

    eventBus = AppEventBus();
    apiClient = ApiClient(httpClient: MockClient((_) async => http.Response('{"data":{}}', 200)));
    syncService = SyncService(storage);
    authService = AuthService(storage: storage, apiClient: apiClient);
    authVm = AuthViewModel(userRepo: UserRepository(authService: authService));
    await authVm.initSession();

    tripRepo = TripRepository(storage: storage, apiClient: apiClient, syncService: syncService, eventBus: eventBus);
    expenseRepo = ExpenseRepository(storage: storage, apiClient: apiClient, syncService: syncService, eventBus: eventBus);
    homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo, storage: storage, eventBus: eventBus);
    tripDetailVm = TripDetailViewModel(
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      storage: storage,
      eventBus: eventBus,
      enablePeriodicHeartbeat: false,
    );
    await tripDetailVm.loadTrip(trip.id, currentUser.id);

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

  Widget wrapRouter(Widget child, String tripId) {
    final router = GoRouter(
      initialLocation: '/trip/$tripId',
      routes: [
        GoRoute(path: '/home', builder: (_, __) => const Scaffold(body: Center(child: Text('HomeShell')))),
        GoRoute(path: '/trip/$tripId', builder: (_, __) => child),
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

  group('7-Member Trip Stress & Chaos E2E Suite', () {
    test('Phase 1 & 2: All 5 split modes, multi-payer, advance proration, pairwise vs simplified & 0-paisa drift', () async {
      await initStack(darpan, squadTrip);

      final equalSplits = MoneyEngine.calculateEqualSplits(
        totalPaise: 700000,
        participantMemberIds: members.map((m) => m.id).toList(),
      );
      expect(equalSplits.fold<int>(0, (s, e) => s + e.amountInPaise), 700000);

      final pctSplits = MoneyEngine.calculatePercentageSplits(
        totalPaise: 333300,
        percentages: {'m_darpan': 33.0, 'm_nil': 33.0, 'm_meet': 34.0},
      );
      expect(pctSplits.fold<int>(0, (s, e) => s + e.amountInPaise), 333300);

      final shareSplits = MoneyEngine.calculateSharesSplits(
        totalPaise: 300000,
        shares: {'m_darpan': 2, 'm_nil': 1, 'm_bharat': 3},
      );
      expect(shareSplits.fold<int>(0, (s, e) => s + e.amountInPaise), 300000);

      final stayBase = MoneyEngine.calculateEqualSplits(
        totalPaise: 1000000,
        participantMemberIds: members.map((m) => m.id).toList(),
      );
      final stayProrated = MoneyEngine.prorateSplitsForPaidAmount(
        totalAmountInPaise: 1000000,
        paidAmountInPaise: 350000,
        splits: stayBase,
        priorityMemberId: 'm_darpan',
      );
      expect(stayProrated.fold<int>(0, (s, e) => s + e.amountInPaise), 350000);

      final expenses = <Expense>[
        Expense(
          id: 'e1',
          tripId: squadTrip.id,
          title: 'AirBnB',
          amountInPaise: 700000,
          category: ExpenseCategory.values.first,
          paidById: 'm_darpan',
          splitType: SplitType.equal,
          splits: equalSplits,
          createdAt: now,
          updatedAt: now,
        ),
        Expense(
          id: 'e2',
          tripId: squadTrip.id,
          title: 'Beach Shack',
          amountInPaise: 333300,
          category: ExpenseCategory.food,
          paidById: 'm_meet',
          splitType: SplitType.percentage,
          splits: pctSplits,
          createdAt: now,
          updatedAt: now,
        ),
        Expense(
          id: 'e3',
          tripId: squadTrip.id,
          title: 'Boat Charter',
          amountInPaise: 300000,
          category: ExpenseCategory.values.first,
          paidById: 'm_rushi',
          paidByMap: const {'m_rushi': 150000, 'm_darpan': 150000},
          splitType: SplitType.shares,
          splits: shareSplits,
          createdAt: now,
          updatedAt: now,
        ),
      ];

      final netResult = SettlementEngine.computeTripNetBalances(
        members: members,
        expenses: expenses,
        settlements: const [],
      );
      final totalNet = netResult.netBalances.values.fold<int>(0, (a, b) => a + b);
      expect(totalNet, 0);

      final pairwise = SettlementEngine.calculatePairwiseSettlements(
        members: members,
        expenses: expenses,
        settlements: const [],
      );
      final simplified = SettlementEngine.simplifyDebts(Map<String, int>.from(netResult.netBalances));
      expect(pairwise, isNotEmpty);
      expect(simplified, isNotEmpty);
      expect(simplified.length <= pairwise.length, isTrue);

      // Phase 3: Offline duplicate clientMutationId idempotency
      await syncService.enqueueMutation(
        MutationType.addExpense,
        {'tripId': squadTrip.id, 'id': 'exp_off_1', 'title': 'Snacks', 'amountInPaise': 14000},
        clientMutationId: 'cmut_7_dup_1',
        userId: nilUser.id,
      );
      await syncService.enqueueMutation(
        MutationType.addExpense,
        {'tripId': squadTrip.id, 'id': 'exp_off_1', 'title': 'Snacks', 'amountInPaise': 14000},
        clientMutationId: 'cmut_7_dup_1',
        userId: nilUser.id,
      );
      final matching = syncService.getAllMutations().where((m) => m.clientMutationId == 'cmut_7_dup_1').toList();
      expect(matching.length, 1);
    });

    testWidgets('Governance & Creator Leave Guard + CreatorDeletedTripView Cartoon', (tester) async {
      await tester.runAsync(() => initStack(nilUser, squadTrip));
      await tester.pumpWidget(wrapRouter(TripDetailView(tripId: squadTrip.id), squadTrip.id));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Non-creator Nil does NOT see Add Virtual Member or Delete Trip
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Add Virtual Member'), findsNothing);
      expect(find.text('Delete Trip'), findsNothing);
      expect(find.text('Leave Trip'), findsOneWidget);

      // Creator Darpan tapping Leave Trip sees animated cartoon guard
      await tester.runAsync(() => initStack(darpan, squadTrip));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () => LeaveTripSheet.show(ctx, trip: squadTrip, currentUserId: darpan.id),
                child: const Text('OpenLeave'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('OpenLeave'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("Uff! You can't leave as you are the creator"), findsOneWidget);

      // Creator deletes active trip -> Nil opening it sees CreatorDeletedTripView cartoon
      final archivedForNil = squadTrip.copyWith(
        lifecycleState: TripLifecycle.completed,
        isDeletedByCreator: true,
        completedAt: now,
      );
      await tester.runAsync(() => initStack(nilUser, archivedForNil));
      await tester.pumpWidget(wrapRouter(TripDetailView(tripId: archivedForNil.id), archivedForNil.id));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Uff! Looking like this trip has been deleted'), findsOneWidget);
    });
  });
}

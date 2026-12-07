import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/payment/payment_models.dart';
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
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_history_tab.dart';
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
    id: 'usr_darpan_stack',
    displayName: 'Darpan Parmar',
    recoveryKey: 'ST11-2222-3333-4444',
    anonymousToken: 'anon_stack_token',
    createdAt: now,
  );

  final sampleTrip = Trip(
    id: 'trip_stack_order',
    name: 'Lonavala Weekend',
    emoji: '⛰️',
    creatorId: 'usr_darpan_stack',
    coverGradientIndex: 0,
    currencyCode: 'INR',
    inviteCode: 'LON123',
    lifecycleState: TripLifecycle.active,
    startedAt: now,
    members: [
      TripMember(
        id: 'mbr_darpan',
        userId: 'usr_darpan_stack',
        displayName: 'Darpan Parmar',
        role: 'creator',
        joinedAt: now,
      ),
      TripMember(
        id: 'mbr_rushi',
        userId: 'usr_rushi_stack',
        displayName: 'Rushi',
        role: 'member',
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

  group('Recent Spending & History Stack Ordering (Newest First)', () {
    test('ExpenseRepository.getCachedExpenses returns expenses in strict reverse-chronological order', () async {
      final tOld = now.subtract(const Duration(minutes: 5));
      final tNew = now;

      await storage.saveExpenses(sampleTrip.id, [
        Expense(
          id: 'exp_old',
          tripId: sampleTrip.id,
          title: 'Old Coffee',
          amountInPaise: 20000,
          category: ExpenseCategory.food,
          paidById: 'mbr_darpan',
          splits: const [
            ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 10000),
            ExpenseSplit(memberId: 'mbr_rushi', amountInPaise: 10000),
          ],
          createdAt: tOld,
          updatedAt: tOld,
        ).toJson(),
        Expense(
          id: 'exp_new',
          tripId: sampleTrip.id,
          title: 'Just Now Dinner',
          amountInPaise: 80000,
          category: ExpenseCategory.food,
          paidById: 'mbr_darpan',
          splits: const [
            ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 40000),
            ExpenseSplit(memberId: 'mbr_rushi', amountInPaise: 40000),
          ],
          createdAt: tNew,
          updatedAt: tNew,
        ).toJson(),
      ]);

      final cached = expenseRepo.getCachedExpenses(sampleTrip.id);
      expect(cached.map((e) => e.title).toList(), ['Just Now Dinner', 'Old Coffee']);
    });

    testWidgets(
      'TripDetailView renders newly added Just Now expense at the top of Recent Spending above older expenses',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tOld = DateTime.now().subtract(const Duration(minutes: 5));
        final tNew = DateTime.now();

        await storage.saveExpenses(sampleTrip.id, [
          Expense(
            id: 'exp_old_1',
            tripId: sampleTrip.id,
            title: 'Old Coffee',
            amountInPaise: 20000,
            category: ExpenseCategory.food,
            paidById: 'mbr_darpan',
            splits: const [
              ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 10000),
              ExpenseSplit(memberId: 'mbr_rushi', amountInPaise: 10000),
            ],
            createdAt: tOld,
            updatedAt: tOld,
          ).toJson(),
          Expense(
            id: 'exp_new_2',
            tripId: sampleTrip.id,
            title: 'Just Now Dinner',
            amountInPaise: 80000,
            category: ExpenseCategory.food,
            paidById: 'mbr_darpan',
            splits: const [
              ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 40000),
              ExpenseSplit(memberId: 'mbr_rushi', amountInPaise: 40000),
            ],
            createdAt: tNew,
            updatedAt: tNew,
          ).toJson(),
        ]);

        await tripDetailVm.loadTrip(sampleTrip.id, darpanUser.id);
        await tester.pumpWidget(wrapApp(TripDetailView(tripId: sampleTrip.id)));
        await tester.pumpAndSettle();

        final newFinder = find.text('Just Now Dinner');
        final oldFinder = find.text('Old Coffee');
        expect(newFinder, findsOneWidget);
        expect(oldFinder, findsOneWidget);

        // Newest expense ("Just Now Dinner") must render ABOVE ("top of Recent Spending") older expense ("Old Coffee")
        final newY = tester.getTopLeft(newFinder).dy;
        final oldY = tester.getTopLeft(oldFinder).dy;
        expect(newY, lessThan(oldY));
      },
    );

    testWidgets(
      'TripHistoryTab renders newest confirmed settlement at the top above older settlements',
      (tester) async {
        final tOld = DateTime(2026, 12, 4, 10, 0);
        final tNew = DateTime(2026, 12, 4, 15, 0);

        final settlements = [
          SettlementTransaction(
            id: 'stl_old',
            fromMemberId: 'mbr_rushi',
            toMemberId: 'mbr_darpan',
            payerName: 'Rushi',
            recipientName: 'Darpan',
            amountInPaise: 10000,
            status: PaymentStatus.confirmed,
            isSettled: true,
            confirmedAt: tOld,
          ),
          SettlementTransaction(
            id: 'stl_new',
            fromMemberId: 'mbr_rushi',
            toMemberId: 'mbr_darpan',
            payerName: 'Rushi',
            recipientName: 'Darpan',
            amountInPaise: 50000,
            status: PaymentStatus.confirmed,
            isSettled: true,
            confirmedAt: tNew,
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: TripHistoryTab(
                  trip: sampleTrip,
                  settlements: settlements,
                  expenses: const [],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final newAmt = find.textContaining('500');
        final oldAmt = find.textContaining('100');
        expect(newAmt, findsOneWidget);
        expect(oldAmt, findsOneWidget);
        expect(tester.getTopLeft(newAmt).dy, lessThan(tester.getTopLeft(oldAmt).dy));
      },
    );
  });
}

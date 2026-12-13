import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/config/app_config.dart';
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
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_partial_payment.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/router/app_router.dart';
import 'package:kith_app/presentation/viewmodels/add_expense_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/add_expense/add_expense_view.dart';
import 'package:kith_app/presentation/views/home/home_view.dart';
import 'package:kith_app/presentation/views/notifications/notifications_view.dart';
import 'package:kith_app/presentation/views/payment/upi_payment_dialog.dart';
import 'package:kith_app/presentation/views/profile/profile_home_tab.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/trip_members_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/expense_detail_sheet.dart';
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
  late AddExpenseViewModel addExpenseVm;
  late NotificationService notificationService;
  late SecurityLockService securityService;
  late ThemeViewModel themeVm;
  late KithWidgetService widgetService;
  late P2PSyncService p2pSyncService;

  final now = DateTime.now();
  final darpanUser = GuestUser(
    id: 'usr_darpan_ux',
    displayName: 'Darpan Parmar',
    recoveryKey: 'UX11-2222-3333-4444',
    anonymousToken: 'anon_ux_token',
    createdAt: now,
  );

  final goaTrip = Trip(
    id: 'trip_goa_ux',
    name: 'Goa Beach Weekend',
    emoji: '🌴',
    creatorId: 'usr_darpan_ux',
    coverGradientIndex: 1,
    currencyCode: 'INR',
    inviteCode: 'GOA777',
    lifecycleState: TripLifecycle.active,
    startedAt: now,
    members: [
      TripMember(
        id: 'mbr_darpan',
        userId: 'usr_darpan_ux',
        displayName: 'Darpan Parmar',
        role: 'creator',
        joinedAt: now,
      ),
      TripMember(
        id: 'mbr_rahul',
        userId: 'usr_rahul_ux',
        displayName: 'Rahul Sharma',
        upiId: 'rahul@okaxis',
        joinedAt: now,
      ),
      TripMember(
        id: 'mbr_amit',
        userId: '',
        displayName: 'Amit Offline',
        isClaimed: false,
        isVirtualMember: true,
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
    addExpenseVm = AddExpenseViewModel(expenseRepo: expenseRepo);
    notificationService = NotificationService(storage);
    securityService = SecurityLockService(storage);
    themeVm = ThemeViewModel(storage: storage);
    widgetService = KithWidgetService(storage: storage);
    p2pSyncService = P2PSyncService(storage, syncService);
  });

  tearDown(() async {
    tripDetailVm.stopHeartbeat();
    AppConfig.resetFlavorForTesting();
  });

  Widget wrapInCompactApp(Widget child) {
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
        home: child,
      ),
    );
  }

  Future<void> runExpectingNoFlutterErrors(
    Future<void> Function() body,
  ) async {
    final errors = <FlutterErrorDetails>[];
    final prevHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };
    try {
      await body();
    } finally {
      FlutterError.onError = prevHandler;
    }
    expect(
      errors,
      isEmpty,
      reason: errors.map((e) => e.toString()).join('\n---\n'),
    );
  }

  void expectNoFlutterException(WidgetTester tester) {
    final err = tester.takeException();
    expect(
      err,
      isNull,
      reason: err is FlutterError ? err.toStringDeep() : err?.toString(),
    );
  }

  group('Airbnb / Apple HIG UX Redesign & 360dp Compact Overflow Verification', () {
    testWidgets('1. HomeView 3-tab shell & Balances tab render cleanly at 360dp width without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final dinner = Expense(
        id: 'exp_dinner_ux',
        tripId: goaTrip.id,
        title: 'Dinner at Britto Shack',
        amountInPaise: 300000,
        category: ExpenseCategory.food,
        paidById: 'mbr_rahul',
        splits: const [
          ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 150000),
          ExpenseSplit(memberId: 'mbr_rahul', amountInPaise: 150000),
        ],
        createdAt: now,
        updatedAt: now,
      );
      await storage.saveTrips([goaTrip.toJson()]);
      await storage.saveExpenses(goaTrip.id, [dinner.toJson()]);
      await homeVm.loadTrips(darpanUser.id);

      await tester.pumpWidget(wrapInCompactApp(const HomeView()));
      await tester.pumpAndSettle();

      expectNoFlutterException(tester);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Trips'), findsWidgets);
      expect(find.text('Profile'), findsOneWidget);
      expect(find.text('My Balances'), findsOneWidget);
      expect(find.text('YOU OWE'), findsWidgets);
      expect(find.text('Settle Up'), findsOneWidget);

      // Switch to Trips tab -> verify active trip card renders cleanly at 360dp
      await tester.tap(find.text('Trips').last);
      await tester.pumpAndSettle();

      expectNoFlutterException(tester);
      expect(find.text('Goa Beach Weekend'), findsOneWidget);
      expect(find.text('CURRENT TRIP'), findsOneWidget);
    });

    testWidgets('2. TripDetailView renders segmented pills, date-grouped expenses, and CTA without overflow at 360dp',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final taxi = Expense(
        id: 'exp_taxi_ux',
        tripId: goaTrip.id,
        title: 'Airport Taxi',
        amountInPaise: 120000,
        category: ExpenseCategory.transport,
        paidById: 'mbr_darpan',
        splits: const [
          ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 60000),
          ExpenseSplit(memberId: 'mbr_rahul', amountInPaise: 60000),
        ],
        createdAt: now,
        updatedAt: now,
      );
      await storage.saveTrips([goaTrip.toJson()]);
      await storage.saveExpenses(goaTrip.id, [taxi.toJson()]);
      await tripDetailVm.loadTrip(goaTrip.id, darpanUser.id);

      await tester.pumpWidget(wrapInCompactApp(TripDetailView(tripId: goaTrip.id)));
      await tester.pumpAndSettle();

      expectNoFlutterException(tester);
      expect(find.text('TOTAL SPENT'), findsOneWidget);
      expect(find.text('Overview'), findsOneWidget);
      expect(find.text('Spending'), findsOneWidget);
      expect(find.textContaining('Just now'), findsOneWidget);
      expect(find.text('Airport Taxi'), findsOneWidget);
      expect(find.text('Add Expense'), findsOneWidget);

      // Switch to Spending -> People sub-tab -> All Member Net Balances renders cleanly
      await runExpectingNoFlutterErrors(() async {
        await tester.tap(find.text('Spending'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('People'));
        await tester.pumpAndSettle();
      });
      expect(find.text('All Member Net Balances'), findsOneWidget);

      // Tap Add Virtual Member via overflow menu -> bottom sheet opens without overflow
      await runExpectingNoFlutterErrors(() async {
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add Virtual Member'));
        await tester.pumpAndSettle();
      });
      expect(find.text('Add Friend to Trip'), findsOneWidget);
    });

    testWidgets('3. AddExpenseView renders focused layout with Payer/Split sections and progressive Partial disclosure at 360dp',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await storage.saveTrips([goaTrip.toJson()]);
      await tripDetailVm.loadTrip(goaTrip.id, darpanUser.id);

      await tester.pumpWidget(wrapInCompactApp(AddExpenseView(tripId: goaTrip.id)));
      await tester.pumpAndSettle();

      expectNoFlutterException(tester);
      expect(find.text('Manual'), findsOneWidget);
      expect(find.text('Voice AI'), findsOneWidget);
      expect(find.text('Receipt Scan'), findsOneWidget);
      expect(find.text('PAID BY'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('SPLIT OPTION'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('SPLIT OPTION'), findsOneWidget);
      expect(find.byKey(const Key('partial_payment_amount_field')), findsNothing);

      // Progressive disclosure: toggle Advance / Partial Payment ON
      await runExpectingNoFlutterErrors(() async {
        await tester.ensureVisible(find.byKey(const Key('partial_payment_toggle')));
        await tester.tap(find.byKey(const Key('partial_payment_toggle')));
        await tester.pumpAndSettle();
      });
      expect(find.byKey(const Key('partial_payment_amount_field')), findsOneWidget);

      // Multi-payer toggle renders cleanly without overflow
      await runExpectingNoFlutterErrors(() async {
        await tester.ensureVisible(find.text('Multiple Payers').evaluate().isNotEmpty
            ? find.text('Multiple Payers')
            : find.text('Single Payer'));
        await tester.tap(find.text('Single Payer'));
        await tester.pumpAndSettle();
      });
      expect(find.text('Multiple Payers'), findsOneWidget);
    });

    testWidgets('4. UpiPaymentSheet supports tap-to-edit hero amount and TripMembersView fits 360dp cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await storage.saveTrips([goaTrip.toJson()]);
      await tripRepo.getTrips();

      await runExpectingNoFlutterErrors(() async {
        await tester.pumpWidget(
          wrapInCompactApp(
            Scaffold(
              body: UpiPaymentSheet(
                payerName: 'You',
                recipientName: 'Rahul Sharma',
                initialRecipientUpiId: 'rahul@okaxis',
                amountInPaise: 150000,
                tripName: goaTrip.name,
                tripId: goaTrip.id,
                fromMemberId: 'mbr_darpan',
                toMemberId: 'mbr_rahul',
                paymentService: PaymentService(),
                onConfirmSettlement: ({
                  required paymentReference,
                  required recipientUpiId,
                  required paymentStatus,
                }) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      });
      expect(find.text('You pay Rahul Sharma'), findsOneWidget);
      expect(find.text('₹1,500'), findsOneWidget);
      expect(find.text('Pay with UPI'), findsOneWidget);
      expect(find.text('Record Cash / Paid'), findsOneWidget);

      // Tap ₹1,500 to edit amount inline
      await tester.tap(find.text('₹1,500'));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsWidgets);

      // Verify TripMembersView renders cleanly at 360dp
      await runExpectingNoFlutterErrors(() async {
        await tester.pumpWidget(wrapInCompactApp(TripMembersView(tripId: goaTrip.id)));
        await tester.pumpAndSettle();
      });
      expect(find.byTooltip('Add friend'), findsOneWidget);
    });

    testWidgets('5. ExpenseDetailSheet and RecordPartialPaymentDialog sheet render cleanly at 360dp width',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final villaBooking = Expense(
        id: 'exp_villa_ux',
        tripId: goaTrip.id,
        title: 'North Goa Villa Deposit',
        amountInPaise: 1000000,
        category: ExpenseCategory.stay,
        paidById: 'mbr_darpan',
        splits: const [
          ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 500000),
          ExpenseSplit(memberId: 'mbr_rahul', amountInPaise: 500000),
        ],
        createdAt: now,
        updatedAt: now,
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 350000,
        remainingAmountInPaise: 650000,
        paymentStatus: ExpensePaymentStatus.partiallyPaid,
        partialPayments: [
          ExpensePartialPayment(
            id: 'pp_1_ux',
            expenseId: 'exp_villa_ux',
            tripId: goaTrip.id,
            paidByMemberId: 'mbr_darpan',
            amountInPaise: 350000,
            paymentMethod: 'upi',
            note: 'Advance booking',
            paidAt: now,
            createdAt: now,
          ),
        ],
      );

      await runExpectingNoFlutterErrors(() async {
        await tester.pumpWidget(
          wrapInCompactApp(
            Scaffold(
              body: ExpenseDetailSheet(
                expense: villaBooking,
                trip: goaTrip,
                currentUserId: darpanUser.id,
                onRecordPartialPayment: ({
                  required paidByMemberId,
                  required amountInPaise,
                  note,
                  paymentMethod = 'direct',
                }) async =>
                    villaBooking,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      });

      expect(find.text('North Goa Villa Deposit'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('expense_partial_progress_card')),
        findsOneWidget,
      );
      expect(
        find.text('Synchronized with Kith Cloud ✓'),
        findsNothing,
      );

      // Tap '+ Record Partial Payment' -> modal bottom sheet opens cleanly at 360dp
      await runExpectingNoFlutterErrors(() async {
        await tester.ensureVisible(
          find.byKey(const ValueKey('record_partial_payment_btn')),
        );
        await tester.tap(find.byKey(const ValueKey('record_partial_payment_btn')));
        await tester.pumpAndSettle();
      });

      expect(find.text('Record Partial Payment'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('confirm_partial_payment_btn')),
        findsOneWidget,
      );
    });

    testWidgets(
        '6. ProfileHomeTab, NotificationsView, and predictive slide navigation render cleanly at 360dp width',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await storage.saveTrips([goaTrip.toJson()]);
      await tripRepo.getTrips();

      // 1. ProfileHomeTab: hero avatar, copyable Kith ID, Past trips + Trip Mates bento grid
      await runExpectingNoFlutterErrors(() async {
        await tester.pumpWidget(
          wrapInCompactApp(const Scaffold(body: ProfileHomeTab())),
        );
        await tester.pumpAndSettle();
      });

      expect(find.text('Active Trips'), findsOneWidget);
      expect(find.text('Total Spent'), findsOneWidget);
      expect(find.textContaining('Kith ID:'), findsOneWidget);

      // 2. NotificationsView renders cleanly at 360dp
      await runExpectingNoFlutterErrors(() async {
        await tester.pumpWidget(wrapInCompactApp(const NotificationsView()));
        await tester.pumpAndSettle();
      });
      expect(find.text('Notifications'), findsOneWidget);

      // 3. KithPredictiveSlidePage.route pushes & pops smoothly across screens
      await runExpectingNoFlutterErrors(() async {
        await tester.pumpWidget(
          wrapInCompactApp(
            Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(ctx).push(
                        KithPredictiveSlidePage.route(
                          builder: (_) => TripMembersView(tripId: goaTrip.id),
                        ),
                      );
                    },
                    child: const Text('Open Members'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Members'));
        await tester.pumpAndSettle();
        expect(find.text('Trip Participants'), findsOneWidget);
        await tester.drag(find.byType(ListView), const Offset(0, -450));
        await tester.pumpAndSettle();
        expect(find.text('Add Virtual Member'), findsOneWidget);
        Navigator.of(tester.element(find.text('Trip Participants'))).pop();
        await tester.pumpAndSettle();
        expect(find.text('Open Members'), findsOneWidget);
      });
    });
  });
}

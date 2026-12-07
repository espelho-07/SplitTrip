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
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/payment_verification_request.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/payment/payment_verification_view.dart';
import 'package:kith_app/presentation/views/payment/widgets/verification_locked_cartoon.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/settlement_sheet.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_history_tab.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_payments_tab.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sampleProofDataUri =
      'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

  late LocalStorageService storage;
  late SyncService syncService;
  late ApiClient apiClient;
  late UserRepository userRepo;
  late AuthService authService;
  late AuthViewModel authVm;
  late TripRepository tripRepo;
  late ExpenseRepository expenseRepo;
  late HomeViewModel homeVm;
  TripDetailViewModel? tripDetailVm;
  late NotificationService notificationService;
  late SecurityLockService securityService;
  late ThemeViewModel themeVm;
  late KithWidgetService widgetService;
  late P2PSyncService p2pSyncService;

  final baseTime = DateTime(2026, 12, 4, 10, 0);

  final darpanUser = GuestUser(
    id: 'usr_darpan',
    displayName: 'Darpan',
    recoveryKey: 'DK11-2222-3333-4444',
    anonymousToken: 'tok_darpan',
    createdAt: baseTime,
  );

  final neelUser = GuestUser(
    id: 'usr_neel',
    displayName: 'Neel',
    recoveryKey: 'NK11-2222-3333-4444',
    anonymousToken: 'tok_neel',
    createdAt: baseTime,
  );

  Trip buildGoaTrip() {
    return Trip(
      id: 'trip_goa_5',
      name: 'Goa Beach Trip',
      emoji: '🏖️',
      creatorId: darpanUser.id,
      coverGradientIndex: 0,
      currencyCode: 'INR',
      inviteCode: 'GOA555',
      lifecycleState: TripLifecycle.active,
      startedAt: baseTime,
      createdAt: baseTime,
      updatedAt: baseTime,
      members: [
        TripMember(
          id: 'm_darpan',
          userId: darpanUser.id,
          displayName: 'Darpan',
          role: 'creator',
          joinedAt: baseTime,
        ),
        TripMember(
          id: 'm_neel',
          userId: neelUser.id,
          displayName: 'Neel',
          role: 'member',
          joinedAt: baseTime,
        ),
        TripMember(
          id: 'm_rushi',
          userId: '',
          displayName: 'Rushi',
          role: 'virtual',
          isClaimed: false,
          status: 'unclaimed',
          isVirtualMember: true,
          joinedAt: baseTime,
        ),
        TripMember(
          id: 'm_yash',
          userId: '',
          displayName: 'Yash',
          role: 'virtual',
          isClaimed: false,
          status: 'unclaimed',
          isVirtualMember: true,
          joinedAt: baseTime,
        ),
        TripMember(
          id: 'm_karan',
          userId: '',
          displayName: 'Karan',
          role: 'virtual',
          isClaimed: false,
          status: 'unclaimed',
          isVirtualMember: true,
          joinedAt: baseTime,
        ),
      ],
    );
  }

  List<Expense> buildFourGoaExpenses(String tripId) {
    final t1 = baseTime.add(const Duration(minutes: 1));
    final t2 = baseTime.add(const Duration(minutes: 2));
    final t3 = baseTime.add(const Duration(minutes: 3));
    final t4 = baseTime.add(const Duration(minutes: 4));

    return [
      // Expense 1 (oldest): AirBnB ₹9,000 paid by Darpan, split across all 5 (₹1,800 each)
      Expense(
        id: 'exp_1_airbnb',
        tripId: tripId,
        title: 'AirBnB',
        amountInPaise: 900000,
        category: ExpenseCategory.stay,
        paidById: 'm_darpan',
        splits: const [
          ExpenseSplit(memberId: 'm_darpan', amountInPaise: 180000),
          ExpenseSplit(memberId: 'm_neel', amountInPaise: 180000),
          ExpenseSplit(memberId: 'm_rushi', amountInPaise: 180000),
          ExpenseSplit(memberId: 'm_yash', amountInPaise: 180000),
          ExpenseSplit(memberId: 'm_karan', amountInPaise: 180000),
        ],
        createdAt: t1,
        updatedAt: t1,
      ),
      // Expense 2: Cab ₹250 paid by Neel, split Neel & Darpan (₹125 each)
      Expense(
        id: 'exp_2_cab',
        tripId: tripId,
        title: 'Cab',
        amountInPaise: 25000,
        category: ExpenseCategory.transport,
        paidById: 'm_neel',
        splits: const [
          ExpenseSplit(memberId: 'm_neel', amountInPaise: 12500),
          ExpenseSplit(memberId: 'm_darpan', amountInPaise: 12500),
        ],
        createdAt: t2,
        updatedAt: t2,
      ),
      // Expense 3: Dinner ₹580 paid by Neel, split across all 5 (₹116 each)
      Expense(
        id: 'exp_3_dinner',
        tripId: tripId,
        title: 'Dinner',
        amountInPaise: 58000,
        category: ExpenseCategory.food,
        paidById: 'm_neel',
        splits: const [
          ExpenseSplit(memberId: 'm_darpan', amountInPaise: 11600),
          ExpenseSplit(memberId: 'm_neel', amountInPaise: 11600),
          ExpenseSplit(memberId: 'm_rushi', amountInPaise: 11600),
          ExpenseSplit(memberId: 'm_yash', amountInPaise: 11600),
          ExpenseSplit(memberId: 'm_karan', amountInPaise: 11600),
        ],
        createdAt: t3,
        updatedAt: t3,
      ),
      // Expense 4 (latest): Scooty Fuel ₹250 paid by Neel, split Neel & Rushi (₹125 each)
      Expense(
        id: 'exp_4_scooty',
        tripId: tripId,
        title: 'Scooty Fuel',
        amountInPaise: 25000,
        category: ExpenseCategory.transport,
        paidById: 'm_neel',
        splits: const [
          ExpenseSplit(memberId: 'm_neel', amountInPaise: 12500),
          ExpenseSplit(memberId: 'm_rushi', amountInPaise: 12500),
        ],
        createdAt: t4,
        updatedAt: t4,
      ),
    ];
  }

  Future<void> pumpFrames(WidgetTester tester, [int ms = 350]) async {
    await tester.pump();
    await tester.pump(Duration(milliseconds: ms));
  }

  Future<void> initForUser(GuestUser user, Trip trip, List<Expense> expenses) async {
    tripDetailVm?.stopHeartbeat();
    AppConfig.setFlavor(AppFlavor.main);
    SharedPreferences.setMockInitialValues({});
    storage = await LocalStorageService.init();
    syncService = SyncService(storage);
    apiClient = ApiClient();
    authService = AuthService(apiClient: apiClient, storage: storage);
    userRepo = UserRepository(authService: authService);
    authVm = AuthViewModel(userRepo: userRepo);

    await storage.saveUser(user.toJson());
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
    await storage.saveTrips([trip.toJson()]);
    await storage.saveExpenses(trip.id, expenses.map((e) => e.toJson()).toList());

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
    await tripDetailVm!.loadTrip(trip.id, user.id);

    notificationService = NotificationService(storage);
    securityService = SecurityLockService(storage);
    themeVm = ThemeViewModel(storage: storage);
    widgetService = KithWidgetService(storage: storage);
    p2pSyncService = P2PSyncService(storage, syncService);
  }

  tearDown(() {
    tripDetailVm?.stopHeartbeat();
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
        Provider<UserRepository>.value(value: userRepo),
        Provider<NotificationService>.value(value: notificationService),
        ChangeNotifierProvider<SecurityLockService>.value(value: securityService),
        ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
        ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
        ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm!),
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

  group('5-Member Goa Beach Trip End-to-End Scenarios', () {
    testWidgets(
      'Setup & Scenario 1: Creator-only virtual member governance, LIFO stack ordering (Scooty Fuel top, AirBnB bottom)',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final trip = buildGoaTrip();
        final expenses = buildFourGoaExpenses(trip.id);

        // 1A. As non-creator Neel: "+ Add" virtual member button is hidden
        await tester.runAsync(() => initForUser(neelUser, trip, expenses));
        await tester.pumpWidget(wrapApp(TripDetailView(tripId: trip.id)));
        await pumpFrames(tester);
        expect(find.text('+ Add'), findsNothing);

        // 1B. As Creator Darpan: "+ Add" is visible and works without _dependents.isEmpty crash
        await tester.runAsync(() => initForUser(darpanUser, trip, expenses));
        await tester.pumpWidget(wrapApp(TripDetailView(tripId: trip.id)));
        await pumpFrames(tester);
        expect(find.text('+ Add'), findsOneWidget);

        // Assert LIFO Stack Ordering in Recent Spending: Scooty Fuel (index 0) above AirBnB (bottom)
        final scootyY = tester.getTopLeft(find.text('Scooty Fuel')).dy;
        final dinnerY = tester.getTopLeft(find.text('Dinner')).dy;
        final cabY = tester.getTopLeft(find.text('Cab')).dy;
        final airbnbY = tester.getTopLeft(find.text('AirBnB')).dy;
        expect(scootyY, lessThan(dinnerY));
        expect(dinnerY, lessThan(cabY));
        expect(cabY, lessThan(airbnbY));

        // Add a new Virtual Member as Darpan -> zero crash
        await tester.tap(find.text('+ Add'));
        await pumpFrames(tester);
        await tester.enterText(find.byType(TextField), 'Vikram');
        await tester.tap(find.text('Add Member'));
        await pumpFrames(tester, 400);
        expect(tripDetailVm!.trip!.members.any((m) => m.displayName == 'Vikram' && m.isVirtual), isTrue);
      },
    );

    testWidgets(
      'Scenario 2: Neel Settle Up (N) matches My Dues (N), including 3-creditor virtual member case & immediate virtual cash settle',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final trip = buildGoaTrip();
        final expenses = buildFourGoaExpenses(trip.id);

        // Neel's perspective on Goa trip
        await tester.runAsync(() => initForUser(neelUser, trip, expenses));
        final summaryNeel = tripDetailVm!.balanceSummary;
        final neelMyDues = SettlementSheet.filterMySettlements(
          trip: trip,
          currentUserId: neelUser.id,
          settlements: summaryNeel.defaultSettlements,
        );
        expect(summaryNeel.defaultSettlements.length, greaterThan(neelMyDues.length));
        expect(neelMyDues.length, greaterThanOrEqualTo(1));

        await tester.pumpWidget(wrapApp(TripDetailView(tripId: trip.id)));
        await pumpFrames(tester);
        expect(
          find.text('Settle Up (${neelMyDues.length})'),
          findsOneWidget,
        );

        // Also verify 3-creditor case where Neel owes Rushi, Yash, Karan (all VIRTUAL)
        final tNow = DateTime.now();
        final threeCreditorExpenses = [
          Expense(
            id: 'e_r',
            tripId: trip.id,
            title: 'Scooter',
            amountInPaise: 30000,
            category: ExpenseCategory.transport,
            paidById: 'm_rushi',
            splits: const [ExpenseSplit(memberId: 'm_neel', amountInPaise: 30000)],
            createdAt: tNow,
            updatedAt: tNow,
          ),
          Expense(
            id: 'e_y',
            tripId: trip.id,
            title: 'Water',
            amountInPaise: 20000,
            category: ExpenseCategory.food,
            paidById: 'm_yash',
            splits: const [ExpenseSplit(memberId: 'm_neel', amountInPaise: 20000)],
            createdAt: tNow,
            updatedAt: tNow,
          ),
          Expense(
            id: 'e_k',
            tripId: trip.id,
            title: 'Snacks',
            amountInPaise: 10000,
            category: ExpenseCategory.food,
            paidById: 'm_karan',
            splits: const [ExpenseSplit(memberId: 'm_neel', amountInPaise: 10000)],
            createdAt: tNow,
            updatedAt: tNow,
          ),
        ];

        await tester.runAsync(() => initForUser(neelUser, trip, threeCreditorExpenses));
        await tester.pumpWidget(wrapApp(TripDetailView(tripId: trip.id)));
        await pumpFrames(tester);
        expect(find.text('Settle Up (3)'), findsOneWidget);

        await tester.tap(find.text('Settle Up (3)'));
        await pumpFrames(tester);
        expect(find.text('My Dues (3)'), findsOneWidget);

        // Tap Record Cash / Mark Settled on Rushi [VIRTUAL] -> settles immediately to History
        final rushiBtn = find.byKey(const ValueKey('record_cash_virtual_btn_m_neel_m_rushi'));
        expect(rushiBtn, findsOneWidget);
        await tester.tap(rushiBtn);
        await pumpFrames(tester, 400);
        expect(find.textContaining('Waiting for'), findsNothing);
      },
    );

    testWidgets(
      'Scenario 3: Neel pays Darpan ₹500 partial with proof -> Payment Sent! modal, outgoing pending card, Darpan Received ✓ moves to History with 0-paisa drift',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final trip = buildGoaTrip();
        final expenses = buildFourGoaExpenses(trip.id);

        // Compute Neel's exact net debt before partial payment
        final beforeSummary = BalanceEngine.calculateBalances(
          members: trip.members,
          expenses: expenses,
          currentUserId: neelUser.id,
        );
        final initialNeelOwed = beforeSummary.currentUserNetBalanceInPaise.abs();
        expect(initialNeelOwed, greaterThan(50000));

        final simplified = [
          SettlementTransaction(
            fromMemberId: 'm_neel',
            toMemberId: 'm_darpan',
            payerName: 'Neel',
            recipientName: 'Darpan',
            amountInPaise: initialNeelOwed,
          ),
        ];
        final inFlight = <SettlementTransaction>[];

        // 3A. Neel's Payments tab: Mark ₹500 Paid with Proof
        late StateSetter outerSetState;
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return Scaffold(
                body: SingleChildScrollView(
                  child: TripPaymentsTab(
                    trip: trip,
                    currentUserId: neelUser.id,
                    simplifiedSettlements: simplified,
                    inFlightSettlements: inFlight,
                    onPayViaUpi: (_) async {},
                    onMarkPaid: (payable, submission) async {
                      setState(() {
                        inFlight.add(
                          SettlementTransaction(
                            id: 'stl_neel_500',
                            fromMemberId: payable.fromMemberId,
                            toMemberId: payable.toMemberId,
                            payerName: 'Neel',
                            recipientName: 'Darpan',
                            amountInPaise: submission.amountInPaise,
                            status: PaymentStatus.awaitingConfirmation,
                            proofImageUrl: submission.proofImagePath,
                            markedPaidAt: baseTime,
                          ),
                        );
                      });
                    },
                    onConfirmReceived: (_) async {},
                    onMarkNotReceived: (_) async {},
                    onSubmitProof: (_, _) async {},
                    onPickProofImage: () async => sampleProofDataUri,
                  ),
                ),
              );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final sheetFuture = MarkPaidProofSheet.show(
          tester.element(find.byType(TripPaymentsTab)),
          receiverName: 'Darpan',
          defaultAmountInPaise: initialNeelOwed,
          currencyCode: trip.currencyCode,
          onPickProofImage: () async => sampleProofDataUri,
        );
        await tester.pumpAndSettle();

        // Enter 500.00 partial amount and attach proof
        await tester.enterText(find.byType(TextField).first, '500.00');
        await tester.tap(find.byKey(const ValueKey('mark_paid_attach_proof_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('mark_paid_confirm_btn')));
        await tester.pumpAndSettle();

        final submission = await sheetFuture;
        expect(submission, isNotNull);
        outerSetState(() {
          inFlight.add(
            SettlementTransaction(
              id: 'stl_neel_500',
              fromMemberId: 'm_neel',
              toMemberId: 'm_darpan',
              payerName: 'Neel',
              recipientName: 'Darpan',
              amountInPaise: submission!.amountInPaise,
              status: PaymentStatus.fromKey('PENDING_CONFIRMATION'),
              proofImageUrl: submission.proofImagePath,
              transactionRef: submission.transactionRef,
              markedPaidAt: DateTime.now(),
            ),
          );
        });
        await tester.pumpAndSettle();

        // Outgoing pending card + View Proof on Neel's Payments tab
        expect(find.text('Sent ₹500 to Darpan'), findsOneWidget);
        expect(
          find.text('Sent ₹500 to Darpan • Waiting for confirmation'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('outgoing_view_proof_stl_neel_500')), findsOneWidget);

        // 3B. Darpan's Payments & History tabs: sees "Neel paid you" ₹500 + View Proof, taps Received ✓
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      TripPaymentsTab(
                        trip: trip,
                        currentUserId: darpanUser.id,
                        simplifiedSettlements: simplified,
                        inFlightSettlements: inFlight,
                        onPayViaUpi: (_) async {},
                        onMarkPaid: (_, _) async {},
                        onConfirmReceived: (s) async {
                          setState(() {
                            final idx = inFlight.indexWhere((x) => x.id == s.id);
                            inFlight[idx] = s.copyWith(
                              status: PaymentStatus.confirmed,
                              isSettled: true,
                              confirmedAt: baseTime.add(const Duration(minutes: 10)),
                            );
                          });
                        },
                        onMarkNotReceived: (_) async {},
                        onSubmitProof: (_, _) async {},
                      ),
                      TripHistoryTab(
                        trip: trip,
                        settlements: inFlight,
                        expenses: expenses,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Neel paid you'), findsOneWidget);
        expect(find.byKey(const ValueKey('view_proof_btn_stl_neel_500')), findsOneWidget);
        expect(find.byKey(const ValueKey('received_btn_stl_neel_500')), findsOneWidget);
        expect(find.byKey(const ValueKey('not_received_btn_stl_neel_500')), findsOneWidget);

        // Darpan taps Received ✓ -> moves to History with View Proof intact
        await tester.tap(find.byKey(const ValueKey('received_btn_stl_neel_500')));
        await tester.pumpAndSettle();

        expect(find.text('Neel paid you'), findsNothing);
        expect(find.textContaining('Neel paid Darpan'), findsOneWidget);

        // Verify 0-paisa drift in BalanceEngine after ₹500 confirmation
        final afterSummary = BalanceEngine.calculateBalances(
          members: trip.members,
          expenses: expenses,
          settlements: inFlight,
          currentUserId: neelUser.id,
        );
        expect(
          afterSummary.currentUserNetBalanceInPaise.abs(),
          initialNeelOwed - 50000,
        );
      },
    );

    testWidgets(
      'Scenario 4: Re-opening already-marked notification locks buttons & renders animated Kith Traveler Cartoon',
      (tester) async {
        final trip = buildGoaTrip();
        final expenses = buildFourGoaExpenses(trip.id);

        // 4A. Already Marked as Received
        await tester.runAsync(() => initForUser(darpanUser, trip, expenses));
        await tester.runAsync(() => storage.saveTripSettlements(trip.id, [
          {
            'id': 'stl_confirmed_500',
            'tripId': trip.id,
            'fromMemberId': 'm_neel',
            'toMemberId': 'm_darpan',
            'amountInPaise': 50000,
            'status': 'confirmed',
            'isSettled': true,
          },
        ]));

        await tester.pumpWidget(
          wrapApp(
            PaymentVerificationView(
              key: const ValueKey('pvr_4a'),
              request: PaymentVerificationRequest(
                id: 'pvr_stl_confirmed_500',
                settlementId: 'stl_confirmed_500',
                tripId: trip.id,
                tripName: trip.name,
                payerMemberId: 'm_neel',
                payerName: 'Neel',
                receiverMemberId: 'm_darpan',
                receiverName: 'Darpan',
                amountInPaise: 50000,
                markedAt: baseTime,
              ),
            ),
          ),
        );
        await pumpFrames(tester);

        expect(find.text('I RECEIVED IT'), findsNothing);
        expect(find.text("I DIDN'T RECEIVE IT"), findsNothing);
        expect(find.byType(VerificationLockedCartoon), findsOneWidget);
        expect(find.text('Already Marked as Received ✓'), findsOneWidget);
        expect(find.textContaining('This status is locked and cannot be changed.'), findsOneWidget);

        // 4B. Already Marked as Not Received
        await tester.runAsync(() => storage.saveTripSettlements(trip.id, [
          {
            'id': 'stl_disputed_500',
            'tripId': trip.id,
            'fromMemberId': 'm_neel',
            'toMemberId': 'm_darpan',
            'amountInPaise': 50000,
            'status': 'not_received',
            'isSettled': false,
          },
        ]));

        await tester.pumpWidget(
          wrapApp(
            PaymentVerificationView(
              key: const ValueKey('pvr_4b'),
              request: PaymentVerificationRequest(
                id: 'pvr_stl_disputed_500',
                settlementId: 'stl_disputed_500',
                tripId: trip.id,
                tripName: trip.name,
                payerMemberId: 'm_neel',
                payerName: 'Neel',
                receiverMemberId: 'm_darpan',
                receiverName: 'Darpan',
                amountInPaise: 50000,
                markedAt: baseTime,
              ),
            ),
          ),
        );
        await pumpFrames(tester);

        expect(find.text('I RECEIVED IT'), findsNothing);
        expect(find.text("I DIDN'T RECEIVE IT"), findsNothing);
        expect(find.byType(VerificationLockedCartoon), findsOneWidget);
        expect(find.text('Already Marked as Not Received'), findsOneWidget);
        expect(find.textContaining('This status is locked and cannot be changed.'), findsOneWidget);
      },
    );

    test('Scenario 5: Neel Leave Trip converts Neel to VIRTUAL in-place with 0-paisa drift', () async {
      final trip = buildGoaTrip();
      final expenses = buildFourGoaExpenses(trip.id);

      await initForUser(neelUser, trip, expenses);

      final beforeBalances = BalanceEngine.calculateBalances(
        members: trip.members,
        expenses: expenses,
        currentUserId: darpanUser.id,
      );

      final updatedTrip = await tripRepo.leaveTrip(
        tripId: trip.id,
        currentUserId: neelUser.id,
      );

      final neelAfter = updatedTrip.members.firstWhere((m) => m.id == 'm_neel');
      expect(neelAfter.isVirtual, isTrue);
      expect(neelAfter.displayName, 'Neel');

      // Verify all expenses and member balances are preserved with 0-paisa drift
      final afterBalances = BalanceEngine.calculateBalances(
        members: updatedTrip.members,
        expenses: expenses,
        currentUserId: darpanUser.id,
      );
      expect(afterBalances.totalTripSpentInPaise, beforeBalances.totalTripSpentInPaise);
      expect(afterBalances.memberNetBalances, beforeBalances.memberNetBalances);
    });
  });
}

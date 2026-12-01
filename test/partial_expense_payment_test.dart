import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/config/feature_flags.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/core/widgets/offline_mode_notice_dialog.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/money_engine.dart';
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_partial_payment.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/add_expense_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/add_expense/add_expense_view.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/expense_detail_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  tearDown(() {
    AppConfig.resetFlavorForTesting();
    FeatureFlags.setInstance(null);
    ConnectivityService.setInstance(null);
    OfflineModeNoticeDialog.resetSessionForTesting();
  });

  group('Partial & Advance Expense Payment Domain, SQLite & SettlementEngine Tests', () {
    late SharedPreferences prefs;
    late LocalStorageService storage;
    late LocalDatabaseService dbService;
    late SyncService syncService;
    late ApiClient apiClient;
    late Trip goaTrip;

    final memberJoinedAt = DateTime(2026, 11, 20);
    final memberAlice = TripMember(
      id: 'mbr_alice',
      userId: 'usr_alice',
      displayName: 'Alice',
      role: 'creator',
      joinedAt: memberJoinedAt,
    );
    final memberBob = TripMember(
      id: 'mbr_bob',
      userId: 'usr_bob',
      displayName: 'Bob',
      role: 'member',
      joinedAt: memberJoinedAt,
    );
    final memberCharlie = TripMember(
      id: 'mbr_charlie',
      userId: 'usr_charlie',
      displayName: 'Charlie',
      role: 'member',
      joinedAt: memberJoinedAt,
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      LocalDatabaseService.resetStaticInstance();
      prefs = await SharedPreferences.getInstance();
      dbService = LocalDatabaseService.inMemory();
      storage = LocalStorageService(prefs, databaseService: dbService);
      syncService = SyncService(storage);
      apiClient = ApiClient(
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            final path = request.url.path;
            if (path.endsWith('/trips/trip_goa_partial')) {
              final trips = storage.getSavedTrips();
              final match = trips.where((t) => t['id'] == 'trip_goa_partial').firstOrNull;
              if (match != null) {
                return http.Response(jsonEncode({'data': match}), 200);
              }
            } else if (path.endsWith('/trips/trip_goa_partial/expenses')) {
              return http.Response(
                jsonEncode({'data': storage.getSavedExpenses('trip_goa_partial')}),
                200,
              );
            } else if (path.endsWith('/trips/trip_goa_partial/settlements')) {
              return http.Response(
                jsonEncode({'data': storage.getSavedTripSettlements('trip_goa_partial')}),
                200,
              );
            }
            return http.Response(jsonEncode({'error': 'Not stubbed'}), 404);
          }
          return http.Response(jsonEncode({'data': {}}), 200);
        }),
      );

      goaTrip = Trip(
        id: 'trip_goa_partial',
        name: 'Goa Beach Trip',
        emoji: '🏖️',
        currencyCode: 'INR',
        creatorId: 'usr_alice',
        lifecycleState: TripLifecycle.active,
        members: [memberAlice, memberBob, memberCharlie],
        inviteCode: 'GOA999',
        createdAt: DateTime(2026, 11, 20),
        updatedAt: DateTime(2026, 11, 20),
      );
      await storage.saveTrips([goaTrip.toJson()]);
      await storage.saveUser(
        GuestUser(
          id: 'usr_alice',
          kithId: 'KITH-ALIC-1111',
          displayName: 'Alice',
          recoveryKey: 'KITH-REC1-ALIC',
          anonymousToken: 'tok_alice',
          createdAt: DateTime(2026, 11, 20),
        ).toJson(),
      );
    });

    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      dbService.dispose();
      LocalDatabaseService.resetStaticInstance();
    });

    test('1. Goa hotel ₹10,000 advance creation (₹3,500 paid, ₹6,500 remaining) preserves pure int paise & SQLite ledger', () async {
      final flags = FeatureFlags(flavor: AppFlavor.beta, storage: storage);
      final expenseRepo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
      );
      final addVm = AddExpenseViewModel(expenseRepo: expenseRepo, featureFlags: flags);
      addVm.init(trip: goaTrip, currentUserId: 'usr_alice');

      addVm.setTitle('Goa Beach Resort Hotel');
      addVm.setCategory(ExpenseCategory.stay);
      addVm.setAmountInPaise(1000000); // ₹10,000
      addVm.setPayer('mbr_alice');
      addVm.togglePartialPayment(true);
      addVm.setAdvancePaidInPaise(350000); // ₹3,500 advance

      expect(addVm.isPartialPaymentEnabled, isTrue);
      expect(addVm.advancePaidInPaise, equals(350000));
      expect(addVm.remainingBalanceInPaise, equals(650000));
      expect(addVm.projectedPaymentStatus, equals(ExpensePaymentStatus.partiallyPaid));

      final created = await addVm.saveExpense(goaTrip.id);
      expect(created, isNotNull);
      expect(created!.amountInPaise, equals(1000000));
      expect(created.paidAmountInPaise, equals(350000));
      expect(created.remainingAmountInPaise, equals(650000));
      expect(created.paymentStatus, equals(ExpensePaymentStatus.partiallyPaid));
      expect(created.partialPayments.length, equals(1));
      expect(created.partialPayments.first.paidByMemberId, equals('mbr_alice'));
      expect(created.partialPayments.first.amountInPaise, equals(350000));

      // Verify SQLite persistence and expense_partial_payments table population
      await dbService.migrateFromSharedPreferences(prefs);
      final sqliteExpenses = dbService.getSavedExpenses(goaTrip.id);
      expect(sqliteExpenses.length, equals(1));
      final hydrated = Expense.fromJson(sqliteExpenses.first);
      expect(hydrated.isPartialPaymentEnabled, isTrue);
      expect(hydrated.paidAmountInPaise, equals(350000));
      expect(hydrated.remainingAmountInPaise, equals(650000));
      expect(hydrated.paymentStatus, equals(ExpensePaymentStatus.partiallyPaid));

      final ledgerRows = dbService.getPartialPaymentsForExpense(created.id);
      expect(ledgerRows.length, equals(1));
      expect(ledgerRows.first['amountInPaise'], equals(350000));
    });

    test('2. SettlementEngine credits ONLY actually paid portions during multi-installment lifecycle until ₹0 left', () async {
      final flags = FeatureFlags(flavor: AppFlavor.beta, storage: storage);
      final expenseRepo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
      );

      // 2-member Goa hotel ₹10,000 (1,000,000p) split equally (500,000p each),
      // Alice pays ₹3,500 (350,000p) advance, leaving ₹6,500 (650,000p) remaining.
      final twoMemberTrip = goaTrip.copyWith(members: [memberAlice, memberBob]);
      await storage.saveTrips([twoMemberTrip.toJson()]);

      final hotelExpense = Expense(
        id: 'exp_hotel_1',
        tripId: twoMemberTrip.id,
        title: 'Goa Resort Booking',
        amountInPaise: 1000000,
        category: ExpenseCategory.stay,
        paidById: 'mbr_alice',
        paidByMap: {'mbr_alice': 350000},
        splits: [
          const ExpenseSplit(memberId: 'mbr_alice', amountInPaise: 500000),
          const ExpenseSplit(memberId: 'mbr_bob', amountInPaise: 500000),
        ],
        createdAt: DateTime(2026, 11, 21),
        updatedAt: DateTime(2026, 11, 21),
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 350000,
        remainingAmountInPaise: 650000,
        paymentStatus: ExpensePaymentStatus.partiallyPaid,
        partialPayments: [
          ExpensePartialPayment(
            id: 'epp_1',
            expenseId: 'exp_hotel_1',
            tripId: twoMemberTrip.id,
            paidByMemberId: 'mbr_alice',
            amountInPaise: 350000,
            note: 'Booking advance',
            paidAt: DateTime(2026, 11, 21),
            createdAt: DateTime(2026, 11, 21),
          ),
        ],
      );
      await expenseRepo.addExpense(hotelExpense);

      // Step A: After ₹3,500 advance by Alice (NOT ₹10,000):
      // Alice paid 350,000p; paid share 50/50 = 175,000p each -> Alice +175,000p, Bob -175,000p.
      var netResult = SettlementEngine.computeTripNetBalances(
        members: twoMemberTrip.members,
        expenses: [hotelExpense],
      );
      expect(netResult.totalTripSpentInPaise, equals(1000000));
      expect(netResult.totalPaidInPaise, equals(350000));
      expect(netResult.totalRemainingLiabilityInPaise, equals(650000));
      expect(netResult.paidMap['mbr_alice'], equals(350000));
      expect(netResult.paidMap['mbr_bob'], equals(0));
      expect(netResult.netBalances['mbr_alice'], equals(175000));
      expect(netResult.netBalances['mbr_bob'], equals(-175000));

      var summary = await expenseRepo.getBalanceSummary(
        trip: twoMemberTrip,
        currentUserId: 'usr_alice',
      );
      expect(summary.totalPaidInPaise, equals(350000));
      expect(summary.totalRemainingLiabilityInPaise, equals(650000));
      expect(summary.simplifiedSettlements.length, equals(1));
      expect(summary.simplifiedSettlements.first.fromMemberId, equals('mbr_bob'));
      expect(summary.simplifiedSettlements.first.toMemberId, equals('mbr_alice'));
      expect(summary.simplifiedSettlements.first.amountInPaise, equals(175000));

      // Step B: Bob pays 2nd installment of ₹4,000 (400,000p) -> total paid = 750,000p, 250,000p left
      final afterInstallment2 = await expenseRepo.recordPartialPayment(
        tripId: twoMemberTrip.id,
        expenseId: 'exp_hotel_1',
        paidByMemberId: 'mbr_bob',
        amountInPaise: 400000,
        note: 'Partial check-in deposit',
        paymentMethod: 'upi',
      );
      expect(afterInstallment2.paidAmountInPaise, equals(750000));
      expect(afterInstallment2.remainingAmountInPaise, equals(250000));
      expect(afterInstallment2.paymentStatus, equals(ExpensePaymentStatus.partiallyPaid));
      expect(afterInstallment2.partialPayments.length, equals(2));

      summary = await expenseRepo.getBalanceSummary(
        trip: twoMemberTrip,
        currentUserId: 'usr_alice',
      );
      // Paid so far = 750,000 -> share 375,000 each -> Alice (350k - 375k = -25k), Bob (400k - 375k = +25k)
      expect(summary.memberNetBalances['mbr_alice'], equals(-25000));
      expect(summary.memberNetBalances['mbr_bob'], equals(25000));
      expect(summary.simplifiedSettlements.single.amountInPaise, equals(25000));

      // Step C: Alice pays final installment ₹2,500 (250,000p) -> 1,000,000p paid, 0 left, paid_full!
      final settledExpense = await expenseRepo.recordPartialPayment(
        tripId: twoMemberTrip.id,
        expenseId: 'exp_hotel_1',
        paidByMemberId: 'mbr_alice',
        amountInPaise: 250000,
        note: 'Checkout balance',
        paymentMethod: 'card',
      );
      expect(settledExpense.paidAmountInPaise, equals(1000000));
      expect(settledExpense.remainingAmountInPaise, equals(0));
      expect(settledExpense.paymentStatus, equals(ExpensePaymentStatus.paidFull));
      expect(settledExpense.isPaidFull, isTrue);
      expect(settledExpense.partialPayments.length, equals(3));

      summary = await expenseRepo.getBalanceSummary(
        trip: twoMemberTrip,
        currentUserId: 'usr_alice',
      );
      // Total paid: Alice 600,000 (share 500,000) -> +100,000; Bob 400,000 (share 500,000) -> -100,000
      expect(summary.totalPaidInPaise, equals(1000000));
      expect(summary.totalRemainingLiabilityInPaise, equals(0));
      expect(summary.memberNetBalances['mbr_alice'], equals(100000));
      expect(summary.memberNetBalances['mbr_bob'], equals(-100000));
      expect(summary.simplifiedSettlements.single.fromMemberId, equals('mbr_bob'));
      expect(summary.simplifiedSettlements.single.toMemberId, equals('mbr_alice'));
      expect(summary.simplifiedSettlements.single.amountInPaise, equals(100000));

      // Also verify 3-way Hamilton integer proration guarantees exact sum on indivisible paise
      final prorated = MoneyEngine.prorateSplitsForPaidAmount(
        totalAmountInPaise: 1000000,
        paidAmountInPaise: 350001,
        splits: [
          const ExpenseSplit(memberId: 'mbr_alice', amountInPaise: 333334),
          const ExpenseSplit(memberId: 'mbr_bob', amountInPaise: 333333),
          const ExpenseSplit(memberId: 'mbr_charlie', amountInPaise: 333333),
        ],
        priorityMemberId: 'mbr_alice',
      );
      final proratedSum = prorated.fold<int>(0, (s, e) => s + e.amountInPaise);
      expect(proratedSum, equals(350001));
    });

    test('3. Rejects overpayment, zero/negative payments, and post-settlement payments cleanly', () async {
      final flags = FeatureFlags(flavor: AppFlavor.beta, storage: storage);
      final expenseRepo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
      );

      final hotelExpense = Expense(
        id: 'exp_overpay_1',
        tripId: goaTrip.id,
        title: 'Hotel Advance',
        amountInPaise: 1000000,
        category: ExpenseCategory.stay,
        paidById: 'mbr_alice',
        splits: MoneyEngine.calculateEqualSplits(
          totalPaise: 1000000,
          participantMemberIds: ['mbr_alice', 'mbr_bob', 'mbr_charlie'],
        ),
        createdAt: DateTime(2026, 11, 22),
        updatedAt: DateTime(2026, 11, 22),
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 350000,
        remainingAmountInPaise: 650000,
        paymentStatus: ExpensePaymentStatus.partiallyPaid,
      );
      await expenseRepo.addExpense(hotelExpense);
      final initialOutboxLen = syncService.getPendingMutations().length;

      // Overpayment (> 650000) strictly throws ArgumentError & writes nothing
      await expectLater(
        () => expenseRepo.recordPartialPayment(
          tripId: goaTrip.id,
          expenseId: hotelExpense.id,
          paidByMemberId: 'mbr_bob',
          amountInPaise: 650001,
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => expenseRepo.recordPartialPayment(
          tripId: goaTrip.id,
          expenseId: hotelExpense.id,
          paidByMemberId: 'mbr_bob',
          amountInPaise: 0,
        ),
        throwsArgumentError,
      );
      expect(syncService.getPendingMutations().length, equals(initialOutboxLen));
      expect(expenseRepo.getCachedExpenses(goaTrip.id).single.remainingAmountInPaise, equals(650000));

      // Pay exact remaining amount (650000) -> succeeds
      final completed = await expenseRepo.recordPartialPayment(
        tripId: goaTrip.id,
        expenseId: hotelExpense.id,
        paidByMemberId: 'mbr_bob',
        amountInPaise: 650000,
      );
      expect(completed.remainingAmountInPaise, equals(0));

      // Paying after already paid_full rejects cleanly
      await expectLater(
        () => expenseRepo.recordPartialPayment(
          tripId: goaTrip.id,
          expenseId: hotelExpense.id,
          paidByMemberId: 'mbr_charlie',
          amountInPaise: 100,
        ),
        throwsArgumentError,
      );

      // AddExpenseViewModel blocks advance > total bill
      final addVm = AddExpenseViewModel(expenseRepo: expenseRepo, featureFlags: flags);
      addVm.init(trip: goaTrip, currentUserId: 'usr_alice');
      addVm.setAmountInPaise(500000);
      addVm.togglePartialPayment(true);
      addVm.setAdvancePaidInPaise(600000);
      expect(addVm.hasOverpaidAdvance, isTrue);
      final rejected = await addVm.saveExpense(goaTrip.id);
      expect(rejected, isNull);
      expect(addVm.errorMessage, contains('cannot exceed total bill'));
    });

    testWidgets('4. Main flavor enables partial payment UI by default and hides cleanly when remotely disabled', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      AppConfig.setFlavor(AppFlavor.main);
      final mainFlags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      expect(mainFlags.enablePartialPayments, isTrue);
      expect(mainFlags.enableOfflineMutations, isTrue);
      expect(mainFlags.enableBleMeshSync, isTrue);

      final connectivity = ConnectivityService(
        apiClient: apiClient,
        syncService: syncService,
        overrideOnlineForTesting: true,
      );
      FeatureFlags.setInstance(mainFlags);
      ConnectivityService.setInstance(connectivity);

      final userRepo = UserRepository(
        authService: AuthService(storage: storage, apiClient: apiClient),
      );
      final authVm = AuthViewModel(userRepo: userRepo);
      await authVm.initSession();

      final tripRepo = TripRepository(storage: storage, syncService: syncService, apiClient: apiClient, featureFlags: mainFlags, connectivityService: connectivity);
      final expenseRepo = ExpenseRepository(storage: storage, syncService: syncService, apiClient: apiClient, featureFlags: mainFlags, connectivityService: connectivity);
      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        featureFlags: mainFlags,
        connectivityService: connectivity,
        enablePeriodicHeartbeat: false,
      );
      await tripDetailVm.loadTrip(goaTrip.id, 'usr_alice');
      final addVm = AddExpenseViewModel(expenseRepo: expenseRepo, featureFlags: mainFlags, connectivityService: connectivity);

      Widget wrap(Widget child) {
        final p2pService = P2PSyncService(storage, syncService);
        return MultiProvider(
          providers: [
            ChangeNotifierProvider<FeatureFlags>.value(value: mainFlags),
            ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
            Provider<LocalStorageService>.value(value: storage),
            Provider<SyncService>.value(value: syncService),
            Provider<ApiClient>.value(value: apiClient),
            Provider<P2PSyncService>.value(value: p2pService),
            Provider<UserRepository>.value(value: userRepo),
            Provider<TripRepository>.value(value: tripRepo),
            Provider<ExpenseRepository>.value(value: expenseRepo),
            Provider<NotificationService>.value(value: NotificationService(storage)),
            ChangeNotifierProvider<SecurityLockService>.value(value: SecurityLockService(storage)),
            ChangeNotifierProvider<KithWidgetService>.value(value: KithWidgetService(storage: storage)),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo)),
            ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
            ChangeNotifierProvider<AddExpenseViewModel>.value(value: addVm),
            ChangeNotifierProvider<ThemeViewModel>.value(value: ThemeViewModel(storage: storage)),
            ChangeNotifierProvider<CurrencyViewModel>.value(value: CurrencyViewModel(storage: storage)),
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

      // Main AddExpenseView renders Advance / Partial Payment toggle by default
      await tester.pumpWidget(wrap(AddExpenseView(tripId: goaTrip.id)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('partial_payment_toggle')), findsOneWidget);
      expect(find.text('Advance / Partial Payment'), findsOneWidget);
      final toggleCard = tester.widget<Container>(find.byKey(const ValueKey('partial_payment_card')));
      final toggleDeco = toggleCard.decoration as BoxDecoration;
      expect(toggleDeco.color, equals(Colors.white));

      // Main ExpenseDetailSheet renders tactile #FFFFFF progress card & + Record Partial Payment button
      final partialSample = Expense(
        id: 'exp_main_promoted',
        tripId: goaTrip.id,
        title: 'Resort Hold',
        amountInPaise: 1000000,
        category: ExpenseCategory.stay,
        paidById: 'mbr_alice',
        splits: [
          const ExpenseSplit(memberId: 'mbr_alice', amountInPaise: 500000),
          const ExpenseSplit(memberId: 'mbr_bob', amountInPaise: 500000),
        ],
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 350000,
        remainingAmountInPaise: 650000,
        paymentStatus: ExpensePaymentStatus.partiallyPaid,
      );
      await tester.pumpWidget(wrap(
        Scaffold(
          body: ExpenseDetailSheet(
            expense: partialSample,
            trip: goaTrip,
            currentUserId: 'usr_alice',
            onRecordPartialPayment: ({required paidByMemberId, required amountInPaise, note, paymentMethod = 'direct'}) async => partialSample,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('expense_partial_progress_card')), findsOneWidget);
      expect(find.byKey(const ValueKey('record_partial_payment_btn')), findsOneWidget);
      expect(find.text('+ Record Partial Payment'), findsOneWidget);
      final progressCard = tester.widget<Container>(find.byKey(const ValueKey('expense_partial_progress_card')));
      final progressDeco = progressCard.decoration as BoxDecoration;
      expect(progressDeco.color, equals(Colors.white));

      // Remote flag override disabling enablePartialPayments hides UI cleanly in Main
      await mainFlags.applyRemoteOverrides({'enablePartialPayments': false});
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('expense_partial_progress_card')), findsNothing);
      expect(find.byKey(const ValueKey('record_partial_payment_btn')), findsNothing);

      await tester.pumpWidget(wrap(AddExpenseView(tripId: goaTrip.id)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('partial_payment_toggle')), findsNothing);
      expect(find.text('Advance / Partial Payment'), findsNothing);
    });

    testWidgets('6. Main flavor supports offline advance/partial payments seamlessly with SQLite outbox & OfflineModeNoticeDialog', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      AppConfig.setFlavor(AppFlavor.main);
      final mainFlags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      expect(mainFlags.enableOfflineMutations, isTrue);
      expect(mainFlags.enablePartialPayments, isTrue);
      bool simulatedOnline = false;
      final offlineAwareApi = ApiClient(
        httpClient: MockClient((request) async {
          if (!simulatedOnline) throw const SocketException('Offline');
          return http.Response(jsonEncode({'data': {}}), 200);
        }),
      );
      final connectivity = ConnectivityService(
        apiClient: offlineAwareApi,
        syncService: syncService,
        overrideOnlineForTesting: false,
      );
      syncService.handleConnectivityChange(false);
      FeatureFlags.setInstance(mainFlags);
      ConnectivityService.setInstance(connectivity);

      final userRepo = UserRepository(
        authService: AuthService(storage: storage, apiClient: offlineAwareApi),
      );
      final authVm = AuthViewModel(userRepo: userRepo);
      await authVm.initSession();

      final tripRepo = TripRepository(storage: storage, syncService: syncService, apiClient: offlineAwareApi, featureFlags: mainFlags, connectivityService: connectivity);
      final expenseRepo = ExpenseRepository(storage: storage, syncService: syncService, apiClient: offlineAwareApi, featureFlags: mainFlags, connectivityService: connectivity);
      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        featureFlags: mainFlags,
        connectivityService: connectivity,
        enablePeriodicHeartbeat: false,
      );
      await tripDetailVm.loadTrip(goaTrip.id, 'usr_alice');
      final addVm = AddExpenseViewModel(expenseRepo: expenseRepo, featureFlags: mainFlags, connectivityService: connectivity);

      Widget wrap(Widget child) {
        final p2pService = P2PSyncService(storage, syncService);
        return MultiProvider(
          providers: [
            ChangeNotifierProvider<FeatureFlags>.value(value: mainFlags),
            ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
            Provider<LocalStorageService>.value(value: storage),
            Provider<SyncService>.value(value: syncService),
            Provider<ApiClient>.value(value: offlineAwareApi),
            Provider<P2PSyncService>.value(value: p2pService),
            Provider<UserRepository>.value(value: userRepo),
            Provider<TripRepository>.value(value: tripRepo),
            Provider<ExpenseRepository>.value(value: expenseRepo),
            Provider<NotificationService>.value(value: NotificationService(storage)),
            ChangeNotifierProvider<SecurityLockService>.value(value: SecurityLockService(storage)),
            ChangeNotifierProvider<KithWidgetService>.value(value: KithWidgetService(storage: storage)),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo)),
            ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
            ChangeNotifierProvider<AddExpenseViewModel>.value(value: addVm),
            ChangeNotifierProvider<ThemeViewModel>.value(value: ThemeViewModel(storage: storage)),
            ChangeNotifierProvider<CurrencyViewModel>.value(value: CurrencyViewModel(storage: storage)),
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

      // A. Offline in Main: creating advance expense commits immediately to SQLite & outbox + shows OfflineModeNoticeDialog ONCE
      await tester.pumpWidget(wrap(AddExpenseView(tripId: goaTrip.id, initialTitle: 'Main Offline Hotel')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '10000');
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('partial_payment_toggle')));
      await tester.tap(find.byKey(const ValueKey('partial_payment_toggle')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('advance_paid_input')));
      await tester.enterText(find.byKey(const ValueKey('advance_paid_input')), '3500');
      await tester.pumpAndSettle();

      final saveBtn = find.textContaining('Save Expense');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      final createdList = expenseRepo.getCachedExpenses(goaTrip.id);
      expect(createdList.length, equals(1));
      final createdExp = createdList.first;
      expect(createdExp.paidAmountInPaise, equals(350000));
      expect(createdExp.remainingAmountInPaise, equals(650000));
      expect(dbService.getOutboxMutations().length, equals(1));

      // B. Open ExpenseDetailSheet while STILL offline & record subsequent partial payment (dialog does not repeat)
      await tripDetailVm.loadTrip(goaTrip.id, 'usr_alice');
      await tester.pumpWidget(wrap(
        Scaffold(
          body: ExpenseDetailSheet(
            expense: createdExp,
            trip: goaTrip,
            currentUserId: 'usr_alice',
            onRecordPartialPayment: ({
              required paidByMemberId,
              required amountInPaise,
              note,
              paymentMethod = 'direct',
            }) {
              return tripDetailVm.recordPartialPayment(
                expenseId: createdExp.id,
                paidByMemberId: paidByMemberId,
                amountInPaise: amountInPaise,
                note: note,
                paymentMethod: paymentMethod,
                currentUserId: 'usr_alice',
              );
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('record_partial_payment_btn')));
      await tester.tap(find.byKey(const ValueKey('record_partial_payment_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('confirm_partial_payment_btn')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('confirm_partial_payment_btn')));
      await tester.pumpAndSettle();

      expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsNothing);
      final settled = expenseRepo.getCachedExpenses(goaTrip.id).single;
      expect(settled.paidAmountInPaise, equals(1000000));
      expect(settled.remainingAmountInPaise, equals(0));
      expect(settled.paymentStatus, equals(ExpensePaymentStatus.paidFull));
      expect(dbService.getOutboxMutations().length, equals(2));

      tripDetailVm.stopHeartbeat();
      simulatedOnline = true;
      await tester.runAsync(() => syncService.flushQueue(offlineAwareApi, force: true));
    });

    testWidgets('5. Beta flavor enables Advance / Partial Payment creation & ExpenseDetailSheet installment flow', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      AppConfig.setFlavor(AppFlavor.beta);
      final betaFlags = FeatureFlags(flavor: AppFlavor.beta, storage: storage);
      final connectivity = ConnectivityService(
        apiClient: apiClient,
        syncService: syncService,
        overrideOnlineForTesting: true,
      );
      FeatureFlags.setInstance(betaFlags);
      ConnectivityService.setInstance(connectivity);

      final userRepo = UserRepository(
        authService: AuthService(storage: storage, apiClient: apiClient),
      );
      final authVm = AuthViewModel(userRepo: userRepo);
      await authVm.initSession();

      final tripRepo = TripRepository(storage: storage, syncService: syncService, apiClient: apiClient, featureFlags: betaFlags, connectivityService: connectivity);
      final expenseRepo = ExpenseRepository(storage: storage, syncService: syncService, apiClient: apiClient, featureFlags: betaFlags, connectivityService: connectivity);
      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        featureFlags: betaFlags,
        connectivityService: connectivity,
        enablePeriodicHeartbeat: false,
      );
      await tripDetailVm.loadTrip(goaTrip.id, 'usr_alice');
      final addVm = AddExpenseViewModel(expenseRepo: expenseRepo, featureFlags: betaFlags, connectivityService: connectivity);

      Widget wrap(Widget child) {
        final p2pService = P2PSyncService(storage, syncService);
        return MultiProvider(
          providers: [
            ChangeNotifierProvider<FeatureFlags>.value(value: betaFlags),
            ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
            Provider<LocalStorageService>.value(value: storage),
            Provider<SyncService>.value(value: syncService),
            Provider<ApiClient>.value(value: apiClient),
            Provider<P2PSyncService>.value(value: p2pService),
            Provider<UserRepository>.value(value: userRepo),
            Provider<TripRepository>.value(value: tripRepo),
            Provider<ExpenseRepository>.value(value: expenseRepo),
            Provider<NotificationService>.value(value: NotificationService(storage)),
            ChangeNotifierProvider<SecurityLockService>.value(value: SecurityLockService(storage)),
            ChangeNotifierProvider<KithWidgetService>.value(value: KithWidgetService(storage: storage)),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo)),
            ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
            ChangeNotifierProvider<AddExpenseViewModel>.value(value: addVm),
            ChangeNotifierProvider<ThemeViewModel>.value(value: ThemeViewModel(storage: storage)),
            ChangeNotifierProvider<CurrencyViewModel>.value(value: CurrencyViewModel(storage: storage)),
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

      expect(authVm.currentUser, isNotNull, reason: 'authVm.currentUser must be loaded before AddExpenseView');
      expect(tripDetailVm.trip?.members.length, equals(3));

      // 1. AddExpenseView in Beta shows toggle, calculates remaining balance live, and saves advance expense
      await tester.pumpWidget(wrap(AddExpenseView(tripId: goaTrip.id, initialTitle: 'Goa Hotel')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('partial_payment_toggle')), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '10000');
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('partial_payment_toggle')));
      await tester.tap(find.byKey(const ValueKey('partial_payment_toggle')));
      await tester.pumpAndSettle();

      expect(find.text('Total Bill Amount'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('advance_paid_input')));
      await tester.enterText(find.byKey(const ValueKey('advance_paid_input')), '3500');
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('partial_remaining_balance_text')), findsOneWidget);
      expect(find.text('Remaining balance: ₹6,500'), findsOneWidget);

      final saveBtn = find.textContaining('Save Expense');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle(const Duration(seconds: 2));

      final savedExpenses = expenseRepo.getCachedExpenses(goaTrip.id);
      expect(
        savedExpenses.length,
        equals(1),
        reason:
            'err=${addVm.errorMessage}, amount=${addVm.amountInPaise}, '
            'advance=${addVm.advancePaidInPaise}, partial=${addVm.isPartialPaymentEnabled}, '
            'splits=${addVm.selectedParticipantMemberIds}, paidBy=${addVm.paidById}, '
            'user=${authVm.currentUser?.id}, tripMem=${tripDetailVm.trip?.members.length}',
      );
      final hotelExp = savedExpenses.first;
      expect(hotelExp.amountInPaise, equals(1000000));
      expect(hotelExp.paidAmountInPaise, equals(350000));
      expect(hotelExp.remainingAmountInPaise, equals(650000));

      // 2. TripDetailView displays remaining liability clearly on the expense card in Beta
      await tripDetailVm.loadTrip(goaTrip.id, 'usr_alice');
      await tester.pumpWidget(wrap(TripDetailView(tripId: goaTrip.id)));
      await tester.pumpAndSettle();
      expect(find.text('₹3,500 paid of ₹10,000 • ₹6,500 left'), findsOneWidget);

      // 3. ExpenseDetailSheet renders progress card & + Record Partial Payment -> settles remaining ₹6,500
      await tester.pumpWidget(wrap(
        Scaffold(
          body: ExpenseDetailSheet(
            expense: hotelExp,
            trip: goaTrip,
            currentUserId: 'usr_alice',
            onRecordPartialPayment: ({
              required paidByMemberId,
              required amountInPaise,
              note,
              paymentMethod = 'direct',
            }) {
              return tripDetailVm.recordPartialPayment(
                expenseId: hotelExp.id,
                paidByMemberId: paidByMemberId,
                amountInPaise: amountInPaise,
                note: note,
                paymentMethod: paymentMethod,
                currentUserId: 'usr_alice',
              );
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('expense_partial_progress_card')), findsOneWidget);
      expect(find.text('₹3,500 paid of ₹10,000 • ₹6,500 left'), findsOneWidget);
      expect(find.byKey(const ValueKey('record_partial_payment_btn')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('record_partial_payment_btn')));
      await tester.tap(find.byKey(const ValueKey('record_partial_payment_btn')));
      await tester.pumpAndSettle();

      // Dialog pre-fills exact remaining ₹6,500; test submitting final installment
      expect(find.byKey(const ValueKey('confirm_partial_payment_btn')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm_partial_payment_btn')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Settled'), findsWidgets);
      expect(find.byKey(const ValueKey('record_partial_payment_btn')), findsNothing);
      final finalExp = expenseRepo.getCachedExpenses(goaTrip.id).first;
      expect(finalExp.paidAmountInPaise, equals(1000000));
      expect(finalExp.remainingAmountInPaise, equals(0));
      expect(finalExp.paymentStatus, equals(ExpensePaymentStatus.paidFull));

      tripDetailVm.stopHeartbeat();
      await tester.runAsync(() => syncService.flushQueue(apiClient));
    });
  });
}

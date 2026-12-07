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
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/payments_remaining_section.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 5, 15, 30);

  final trip = Trip(
    id: 'trip_custody_1',
    name: 'Manali Cabin',
    emoji: '🏔️',
    creatorId: 'u_x',
    currencyCode: 'INR',
    inviteCode: 'MNL999',
    lifecycleState: TripLifecycle.active,
    startedAt: now,
    createdAt: now,
    updatedAt: now,
    members: [
      TripMember(
        id: 'm_x',
        userId: 'u_x',
        displayName: 'Alex',
        role: 'creator',
        joinedAt: now,
      ),
      TripMember(
        id: 'm_y',
        userId: 'u_y',
        displayName: 'Yash',
        role: 'member',
        joinedAt: now,
      ),
    ],
  );

  group('Advance Payment Custody Control & Transfer', () {
    test(
      'Only remainingCustodianMemberId (X) can record remaining ₹500; Y is blocked until X transfers custody to Y',
      () async {
        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        final storage = await LocalStorageService.init();
        final syncService = SyncService(storage);
        final apiClient = ApiClient();
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );

        final exp = Expense(
          id: 'exp_custody_1',
          tripId: trip.id,
          title: 'Cabin Advance',
          amountInPaise: 100000, // ₹1,000
          category: ExpenseCategory.stay,
          paidById: 'm_x',
          isPartialPaymentEnabled: true,
          paidAmountInPaise: 50000, // ₹500
          remainingAmountInPaise: 50000,
          paymentStatus: ExpensePaymentStatus.partiallyPaid,
          remainingCustodianMemberId: 'm_x',
          splits: const [
            ExpenseSplit(memberId: 'm_x', amountInPaise: 50000),
            ExpenseSplit(memberId: 'm_y', amountInPaise: 50000),
          ],
          createdAt: now,
          updatedAt: now,
        );

        await storage.saveTrips([trip.toJson()]);
        await storage.saveExpenses(trip.id, [exp.toJson()]);

        // Y cannot record while X is custodian
        await expectLater(
          () => expenseRepo.recordPartialPayment(
            tripId: trip.id,
            expenseId: exp.id,
            paidByMemberId: 'm_y',
            amountInPaise: 50000,
            currentUserId: 'u_y',
          ),
          throwsStateError,
        );

        // X transfers custody to Y
        final transferred = await expenseRepo.transferRemainingCustody(
          tripId: trip.id,
          expenseId: exp.id,
          newCustodianMemberId: 'm_y',
          currentUserId: 'u_x',
        );
        expect(transferred.remainingCustodianMemberId, 'm_y');

        // X is now blocked; Y can record the remaining ₹500
        await expectLater(
          () => expenseRepo.recordPartialPayment(
            tripId: trip.id,
            expenseId: exp.id,
            paidByMemberId: 'm_x',
            amountInPaise: 50000,
            currentUserId: 'u_x',
          ),
          throwsStateError,
        );

        final paid = await expenseRepo.recordPartialPayment(
          tripId: trip.id,
          expenseId: exp.id,
          paidByMemberId: 'm_y',
          amountInPaise: 50000,
          currentUserId: 'u_y',
        );
        expect(paid.remainingAmountInPaise, 0);
        expect(paid.paymentStatus, ExpensePaymentStatus.paidFull);
      },
    );

    testWidgets(
      'Y sees read-only "₹500 paid • ₹500 left • Managed by Alex"; X transferring to Y grants Y "+ Pay Remaining"',
      (tester) async {
        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        final initialExp = Expense(
          id: 'exp_custody_ui',
          tripId: trip.id,
          title: 'Trek Gear',
          amountInPaise: 100000,
          category: ExpenseCategory.stay,
          paidById: 'm_x',
          isPartialPaymentEnabled: true,
          paidAmountInPaise: 50000,
          remainingAmountInPaise: 50000,
          paymentStatus: ExpensePaymentStatus.partiallyPaid,
          remainingCustodianMemberId: 'm_x',
          splits: const [
            ExpenseSplit(memberId: 'm_x', amountInPaise: 50000),
            ExpenseSplit(memberId: 'm_y', amountInPaise: 50000),
          ],
          createdAt: now,
          updatedAt: now,
        );

        // 1. Render as Y while X is custodian -> read-only pill, no action buttons
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: PaymentsRemainingSection(
                trip: trip,
                expenses: [initialExp],
                currentUserId: 'u_y',
                onRecordInstallment: (_, __) async {},
                onTransferCustody: (_, __) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('custody_readonly_pill_exp_custody_ui')),
          findsOneWidget,
        );
        expect(
          find.text('₹500 paid • ₹500 left • Managed by Alex'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('pay_remaining_btn_exp_custody_ui')),
          findsNothing,
        );

        // 2. Render as X and tap "Transfer Remaining" -> pick Yash (m_y)
        String? transferredTo;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: PaymentsRemainingSection(
                trip: trip,
                expenses: [initialExp],
                currentUserId: 'u_x',
                onRecordInstallment: (_, __) async {},
                onTransferCustody: (_, targetId) async {
                  transferredTo = targetId;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('pay_remaining_btn_exp_custody_ui')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('transfer_remaining_btn_exp_custody_ui')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('transfer_custody_member_m_y')),
        );
        await tester.pumpAndSettle();
        expect(transferredTo, 'm_y');

        // 3. Re-render as Y with updated custodian m_y -> Y now sees "+ Pay Remaining"
        final transferredExp =
            initialExp.copyWith(remainingCustodianMemberId: 'm_y');
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: PaymentsRemainingSection(
                trip: trip,
                expenses: [transferredExp],
                currentUserId: 'u_y',
                onRecordInstallment: (_, __) async {},
                onTransferCustody: (_, __) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('pay_remaining_btn_exp_custody_ui')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('custody_readonly_pill_exp_custody_ui')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '₹8,000 bill with ₹7,500 advance shows ₹8,000 total + "₹7,500 paid • ₹500 still left" in Recent Spending, updating to "Paid in full ✓"',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        late LocalStorageService storage;
        late SyncService syncService;
        late ApiClient apiClient;
        late AuthService authService;
        late UserRepository userRepo;
        late AuthViewModel authVm;
        late TripRepository tripRepo;
        late ExpenseRepository expenseRepo;
        late HomeViewModel homeVm;
        late TripDetailViewModel tripDetailVm;

        final alex = GuestUser(
          id: 'u_x',
          displayName: 'Alex',
          recoveryKey: 'AX11-2222-3333-4444',
          anonymousToken: 'tok_x',
          createdAt: now,
        );

        final hotelBill = Expense(
          id: 'exp_hotel_8k',
          tripId: trip.id,
          title: 'Hotel Stay',
          amountInPaise: 800000, // ₹8,000
          category: ExpenseCategory.stay,
          paidById: 'm_x',
          isPartialPaymentEnabled: true,
          paidAmountInPaise: 750000, // ₹7,500
          remainingAmountInPaise: 50000, // ₹500 left
          paymentStatus: ExpensePaymentStatus.partiallyPaid,
          remainingCustodianMemberId: 'm_x',
          splits: const [
            ExpenseSplit(memberId: 'm_x', amountInPaise: 400000),
            ExpenseSplit(memberId: 'm_y', amountInPaise: 400000),
          ],
          createdAt: now,
          updatedAt: now,
        );

        await tester.runAsync(() async {
          storage = await LocalStorageService.init();
          syncService = SyncService(storage);
          apiClient = ApiClient();
          authService = AuthService(apiClient: apiClient, storage: storage);
          userRepo = UserRepository(authService: authService);
          authVm = AuthViewModel(userRepo: userRepo);

          await storage.saveUser(alex.toJson());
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
          await storage.saveExpenses(trip.id, [hotelBill.toJson()]);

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
          await tripDetailVm.loadTrip(trip.id, alex.id);
        });
        addTearDown(() {
          tripDetailVm.stopHeartbeat();
          AppConfig.resetFlavorForTesting();
        });

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ApiClient>.value(value: apiClient),
              Provider<SyncService>.value(value: syncService),
              Provider<P2PSyncService>.value(
                value: P2PSyncService(storage, syncService),
              ),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              Provider<UserRepository>.value(value: userRepo),
              Provider<NotificationService>.value(
                value: NotificationService(storage),
              ),
              ChangeNotifierProvider<SecurityLockService>.value(
                value: SecurityLockService(storage),
              ),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(
                value: tripDetailVm,
              ),
              ChangeNotifierProvider<ThemeViewModel>.value(
                value: ThemeViewModel(storage: storage),
              ),
              ChangeNotifierProvider(
                create: (_) => CurrencyViewModel(storage: storage),
              ),
              ChangeNotifierProvider<KithWidgetService>.value(
                value: KithWidgetService(storage: storage),
              ),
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
              home: TripDetailView(tripId: trip.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('₹8,000'), findsWidgets);
        expect(find.text('₹7,500 paid • ₹500 still left'), findsOneWidget);

        // Record final ₹500
        await tester.runAsync(() async {
          await tripDetailVm.recordPartialPayment(
            expenseId: hotelBill.id,
            paidByMemberId: 'm_x',
            amountInPaise: 50000,
            currentUserId: alex.id,
          );
        });
        await tester.pumpAndSettle();

        expect(find.text('Paid in full ✓'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('payments_remaining_section')),
          findsNothing,
        );
      },
    );
  });
}

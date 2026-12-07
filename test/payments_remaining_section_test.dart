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
import 'package:kith_app/presentation/views/trip/widgets/trip_history_tab.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 5, 15, 0);

  group('Payments Remaining (Advance / Partial Bills Tracker)', () {
    testWidgets(
      'Hidden when no partial bills remain; shows ₹3,500 paid of ₹10,000 • ₹6,500 left, records ₹6,500 via + Pay Remaining, updates balances & History, and auto-hides',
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

        final darpan = GuestUser(
          id: 'u_darpan',
          displayName: 'Darpan',
          recoveryKey: 'DK11-2222-3333-4444',
          anonymousToken: 'tok_darpan',
          createdAt: now,
        );
        final trip = Trip(
          id: 'trip_partial_tracker',
          name: 'Coorg Villa',
          emoji: '🏡',
          creatorId: 'u_darpan',
          currencyCode: 'INR',
          inviteCode: 'CRG111',
          lifecycleState: TripLifecycle.active,
          startedAt: now,
          createdAt: now,
          updatedAt: now,
          members: [
            TripMember(
              id: 'm_darpan',
              userId: 'u_darpan',
              displayName: 'Darpan',
              role: 'creator',
              joinedAt: now,
            ),
            TripMember(
              id: 'm_neel',
              userId: 'u_neel',
              displayName: 'Neel',
              role: 'member',
              joinedAt: now,
            ),
          ],
        );

        final villaExpense = Expense(
          id: 'exp_villa_1',
          tripId: trip.id,
          title: 'Villa Booking',
          amountInPaise: 1000000, // ₹10,000
          category: ExpenseCategory.stay,
          paidById: 'm_darpan',
          isPartialPaymentEnabled: true,
          paidAmountInPaise: 350000, // ₹3,500 advance
          remainingAmountInPaise: 650000, // ₹6,500 left
          paymentStatus: ExpensePaymentStatus.partiallyPaid,
          splits: const [
            ExpenseSplit(memberId: 'm_darpan', amountInPaise: 500000),
            ExpenseSplit(memberId: 'm_neel', amountInPaise: 500000),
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

          await storage.saveUser(darpan.toJson());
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
          await storage.saveExpenses(trip.id, [villaExpense.toJson()]);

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
          await tripDetailVm.loadTrip(trip.id, darpan.id);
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

        // 1. Payments Remaining section is visible with exact progress & left badge
        expect(
          find.byKey(const ValueKey('payments_remaining_section')),
          findsOneWidget,
        );
        expect(find.text('Payments Remaining'), findsOneWidget);
        expect(
          find.text('₹3,500 paid of ₹10,000 • ₹6,500 left'),
          findsOneWidget,
        );

        // 2. Tap "+ Pay Remaining" -> opens RecordPartialInstallmentSheet pre-filled with 6500
        await tester.tap(
          find.byKey(const ValueKey('pay_remaining_btn_exp_villa_1')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('record_partial_installment_sheet')),
          findsOneWidget,
        );
        final amountField = tester.widget<TextField>(
          find.byKey(const ValueKey('installment_amount_field')),
        );
        expect(amountField.controller?.text, '6500');

        // Reject invalid amount > remaining
        await tester.enterText(
          find.byKey(const ValueKey('installment_amount_field')),
          '7000',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('record_installment_submit_btn')),
        );
        await tester.pump();
        expect(find.textContaining('Cannot exceed remaining'), findsOneWidget);

        // Restore valid ₹6,500 and select Neel as payer
        await tester.enterText(
          find.byKey(const ValueKey('installment_amount_field')),
          '6500',
        );
        await tester.tap(find.byKey(const ValueKey('installment_payer_m_neel')));
        await tester.pump();

        await tester.runAsync(() async {
          await tester.tap(
            find.byKey(const ValueKey('record_installment_submit_btn')),
          );
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pumpAndSettle();

        // 3. Payments Remaining is automatically hidden once 0 remains
        expect(
          find.byKey(const ValueKey('payments_remaining_section')),
          findsNothing,
        );

        // 4. Expense & balances updated: Darpan (paid ₹3,500) owes Neel (paid ₹6,500) ₹1,500
        final updatedExp = tripDetailVm.expenses.first;
        expect(updatedExp.paidAmountInPaise, 1000000);
        expect(updatedExp.remainingAmountInPaise, 0);
        expect(updatedExp.paymentStatus, ExpensePaymentStatus.paidFull);

        final darpanToNeel = tripDetailVm.balanceSummary.defaultSettlements
            .firstWhere(
          (s) => s.fromMemberId == 'm_darpan' && s.toMemberId == 'm_neel',
        );
        expect(darpanToNeel.amountInPaise, 150000);

        // 5. Verify TripHistoryTab displays the installment
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: TripHistoryTab(
                trip: trip,
                settlements: const [],
                expenses: tripDetailVm.expenses,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('₹6,500'), findsOneWidget);
      },
    );

    test('filterRemainingPartialExpenses excludes deleted and paid-full bills', () {
      final paidFull = Expense(
        id: 'e1',
        tripId: 't1',
        title: 'Paid Full',
        amountInPaise: 50000,
        category: ExpenseCategory.food,
        paidById: 'm1',
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 50000,
        remainingAmountInPaise: 0,
        paymentStatus: ExpensePaymentStatus.paidFull,
        splits: const [],
        createdAt: now,
        updatedAt: now,
      );
      final deletedPartial = Expense(
        id: 'e2',
        tripId: 't1',
        title: 'Deleted',
        amountInPaise: 50000,
        category: ExpenseCategory.food,
        paidById: 'm1',
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 10000,
        remainingAmountInPaise: 40000,
        paymentStatus: ExpensePaymentStatus.partiallyPaid,
        isDeleted: true,
        splits: const [],
        createdAt: now,
        updatedAt: now,
      );
      expect(
        PaymentsRemainingSection.filterRemainingPartialExpenses([
          paidFull,
          deletedPartial,
        ]),
        isEmpty,
      );
    });
  });
}

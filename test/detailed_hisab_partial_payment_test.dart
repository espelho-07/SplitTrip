import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/payment/payment_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/engine/hisab_reconciliation.dart';
import 'package:kith_app/domain/engine/money_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_partial_payment.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/widgets/settlement_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Detailed Hisab & Partial Payment Reconciliation', () {
    test(
      '1. Reconciles full, partial advance (-₹3,500 / ₹4,200 remaining of ₹7,700), and multi-installment payments to the exact paisa',
      () {
        final now = DateTime.utc(2026, 12, 1, 10, 0);
        final hotelPartial = Expense(
          id: 'exp_hotel',
          tripId: 'trip_hisab_1',
          title: 'Hotel Stay',
          amountInPaise: 770000, // ₹7,700
          paidById: 'mbr_b',
          splitType: SplitType.equal,
          category: ExpenseCategory.stay,
          splits: MoneyEngine.calculateEqualSplits(
            totalPaise: 770000,
            participantMemberIds: const ['mbr_a', 'mbr_b'],
            priorityMemberId: 'mbr_b',
          ),
          isPartialPaymentEnabled: true,
          paidAmountInPaise: 350000, // ₹3,500 advance
          remainingAmountInPaise: 420000, // ₹4,200 remaining
          paymentStatus: ExpensePaymentStatus.partiallyPaid,
          partialPayments: [
            ExpensePartialPayment(
              id: 'epp_1',
              expenseId: 'exp_hotel',
              tripId: 'trip_hisab_1',
              paidByMemberId: 'mbr_b',
              amountInPaise: 350000,
              note: 'Booking Advance',
              paidAt: now,
              createdAt: now,
            ),
          ],
          createdAt: now,
          updatedAt: now,
        );

        final dinnerFull = Expense(
          id: 'exp_dinner',
          tripId: 'trip_hisab_1',
          title: 'Dinner',
          amountInPaise: 100000, // ₹1,000
          paidById: 'mbr_a',
          splitType: SplitType.equal,
          category: ExpenseCategory.food,
          splits: MoneyEngine.calculateEqualSplits(
            totalPaise: 100000,
            participantMemberIds: const ['mbr_a', 'mbr_b'],
            priorityMemberId: 'mbr_a',
          ),
          createdAt: now,
          updatedAt: now,
        );

        final res = computeHisabReconciliation(
          fromMemberId: 'mbr_a',
          toMemberId: 'mbr_b',
          expenses: [hotelPartial, dinnerFull],
        );

        expect(res.totalPartialExpenseBillInPaise, 770000);
        expect(res.totalPartialPaidInPaise, 350000);
        expect(res.totalPartialRemainingInPaise, 420000);
        expect(res.partialPaymentLines.length, 1);
        expect(res.partialPaymentLines.first.note, 'Booking Advance');
        expect(res.totalAPaidForBInPaise, 50000); // ₹500
        expect(res.totalBPaidForAInPaise, 175000); // Half of ₹3,500 paid = ₹1,750

        // Multi-installment: add ₹2,000 check-in installment (₹5,500 paid, ₹2,200 remaining)
        final hotelMulti = hotelPartial.copyWith(
          paidAmountInPaise: 550000,
          remainingAmountInPaise: 220000,
          partialPayments: [
            ...hotelPartial.partialPayments,
            ExpensePartialPayment(
              id: 'epp_2',
              expenseId: 'exp_hotel',
              tripId: 'trip_hisab_1',
              paidByMemberId: 'mbr_b',
              amountInPaise: 200000,
              note: 'Check-in Installment',
              paidAt: now.add(const Duration(hours: 2)),
              createdAt: now.add(const Duration(hours: 2)),
            ),
          ],
        );

        final multiRes = computeHisabReconciliation(
          fromMemberId: 'mbr_a',
          toMemberId: 'mbr_b',
          expenses: [hotelMulti, dinnerFull],
        );
        expect(multiRes.totalPartialPaidInPaise, 550000);
        expect(multiRes.totalPartialRemainingInPaise, 220000);
        expect(multiRes.partialPaymentLines.length, 2);
        expect(multiRes.totalBPaidForAInPaise, 275000); // Half of ₹5,500 paid = ₹2,750
      },
    );

    testWidgets(
      '2. Summary Reconciliation UI renders explicit Partial / Advance Paid and Remaining Balance lines',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final db = LocalDatabaseService.inMemory();
        final storage = LocalStorageService(prefs, databaseService: db);
        await storage.saveDeviceId('dev_hisab');
        await storage.saveUser({'id': 'u_a', 'displayName': 'Aarav'});

        final now = DateTime.utc(2026, 12, 1, 10, 0);
        final tripMap = {
          'id': 'trip_hisab_ui',
          'name': 'Goa Villa',
          'emoji': '🏖️',
          'creatorId': 'u_a',
          'inviteCode': 'GOA777',
          'currencyCode': 'INR',
          'lifecycleState': 'active',
          'startedAt': now.toIso8601String(),
          'updatedAt': now.toIso8601String(),
          'members': [
            {
              'id': 'mbr_a',
              'tripId': 'trip_hisab_ui',
              'userId': 'u_a',
              'displayName': 'Aarav',
              'role': 'creator',
              'status': 'active',
              'isVirtual': false,
            },
            {
              'id': 'mbr_b',
              'tripId': 'trip_hisab_ui',
              'userId': 'u_b',
              'displayName': 'Neel',
              'role': 'member',
              'status': 'active',
              'isVirtual': false,
            },
          ],
        };
        await storage.saveTrips([tripMap]);
        final trip = Trip.fromJson(tripMap);

        final api = ApiClient(
          httpClient: MockClient((_) async => http.Response('offline', 503)),
        );
        final sync = SyncService(storage);
        final eventBus = AppEventBus();
        final tripRepo = TripRepository(
          apiClient: api,
          storage: storage,
          syncService: sync,
          eventBus: eventBus,
        );
        final expRepo = ExpenseRepository(
          apiClient: api,
          storage: storage,
          syncService: sync,
          eventBus: eventBus,
        );

        final hotelPartial = Expense(
          id: 'exp_villa_1',
          tripId: 'trip_hisab_ui',
          title: 'Villa Booking',
          amountInPaise: 770000,
          paidById: 'mbr_b',
          splitType: SplitType.equal,
          category: ExpenseCategory.stay,
          splits: MoneyEngine.calculateEqualSplits(
            totalPaise: 770000,
            participantMemberIds: const ['mbr_a', 'mbr_b'],
            priorityMemberId: 'mbr_b',
          ),
          isPartialPaymentEnabled: true,
          paidAmountInPaise: 350000,
          remainingAmountInPaise: 420000,
          paymentStatus: ExpensePaymentStatus.partiallyPaid,
          partialPayments: [
            ExpensePartialPayment(
              id: 'epp_ui_1',
              expenseId: 'exp_villa_1',
              tripId: 'trip_hisab_ui',
              paidByMemberId: 'mbr_b',
              amountInPaise: 350000,
              note: 'Advance',
              paidAt: now,
              createdAt: now,
            ),
          ],
          createdAt: now,
          updatedAt: now,
        );
        await storage.saveExpenses('trip_hisab_ui', [hotelPartial.toJson()]);

        final summary = BalanceEngine.calculateBalances(
          members: trip.members,
          expenses: [hotelPartial],
          currentUserId: 'u_a',
        );

        final authVm = AuthViewModel(
          userRepo: UserRepository(
            authService: AuthService(apiClient: api, storage: storage),
          ),
        );
        final detailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expRepo,
          eventBus: eventBus,
        )..hydrateLocally('trip_hisab_ui', 'u_a');

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ExpenseRepository>.value(value: expRepo),
              Provider<TripRepository>.value(value: tripRepo),
              ChangeNotifierProvider<PaymentService>.value(value: PaymentService()),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: detailVm),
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
              home: Scaffold(
                body: SettlementSheet(
                  trip: trip,
                  balanceSummary: summary,
                  currentUserId: 'u_a',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap "View in detail" button on the settlement card
        final hisabBtn = find.text('View in detail');
        expect(hisabBtn, findsWidgets);
        await tester.ensureVisible(hisabBtn.first);
        await tester.pumpAndSettle();
        await tester.tap(hisabBtn.first);
        await tester.pumpAndSettle();

        expect(find.text('Detailed Hisab'), findsOneWidget);
        expect(find.text('Summary Reconciliation'), findsOneWidget);
        expect(find.text('Partial / Advance Payments'), findsOneWidget);
        expect(find.text('Advance / Partial Paid:'), findsOneWidget);
        expect(find.text('-₹3,500'), findsWidgets);
        expect(find.text('Remaining Balance:'), findsOneWidget);
        expect(find.textContaining('₹4,200 out of ₹7,700'), findsOneWidget);
        expect(tester.takeException(), isNull);

        detailVm.dispose();
        sync.dispose();
        db.dispose();
      },
    );
  });
}

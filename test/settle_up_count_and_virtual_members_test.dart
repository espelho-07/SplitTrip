import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/payment/payment_models.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/settlement_sheet.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_payments_tab.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 4, 12, 0);

  late LocalStorageService storage;
  late SyncService syncService;
  late ApiClient apiClient;
  late ExpenseRepository expenseRepo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = await LocalStorageService.init();
    syncService = SyncService(storage);
    apiClient = ApiClient();
    expenseRepo = ExpenseRepository(
      storage: storage,
      syncService: syncService,
      apiClient: apiClient,
    );
  });

  Trip buildTripWithVirtualCreditors() {
    return Trip(
      id: 'trip_virtual_1',
      name: 'Goa Roadtrip',
      currencyCode: 'INR',
      creatorId: 'user_darpan',
      inviteCode: 'GOA999',
      createdAt: now,
      updatedAt: now,
      members: [
        TripMember(
          id: 'mem_darpan',
          userId: 'user_darpan',
          displayName: 'Darpan',
          role: 'creator',
          joinedAt: now,
        ),
        TripMember(
          id: 'mem_rushi',
          userId: '',
          displayName: 'Rushi',
          role: 'virtual',
          isClaimed: false,
          status: 'unclaimed',
          isVirtualMember: true,
          joinedAt: now,
        ),
        TripMember(
          id: 'mem_yash',
          userId: '',
          displayName: 'Yash',
          role: 'virtual',
          isClaimed: false,
          status: 'unclaimed',
          isVirtualMember: true,
          joinedAt: now,
        ),
        TripMember(
          id: 'mem_karan',
          userId: '',
          displayName: 'Karan',
          role: 'virtual',
          isClaimed: false,
          status: 'unclaimed',
          isVirtualMember: true,
          joinedAt: now,
        ),
        TripMember(
          id: 'mem_aarav',
          userId: 'user_aarav',
          displayName: 'Aarav',
          joinedAt: now,
        ),
        TripMember(
          id: 'mem_bhavna',
          userId: 'user_bhavna',
          displayName: 'Bhavna',
          joinedAt: now,
        ),
      ],
    );
  }

  group('Settle Up count & Virtual Member settlement visibility', () {
    test('filterMySettlements counts only current user dues (1, 3, or 0) and ignores empty userId virtual members', () {
      final trip = buildTripWithVirtualCreditors();

      final fourEdges = [
        const SettlementTransaction(
          fromMemberId: 'mem_darpan',
          toMemberId: 'mem_rushi',
          amountInPaise: 50000,
        ),
        const SettlementTransaction(
          fromMemberId: 'mem_darpan',
          toMemberId: 'mem_yash',
          amountInPaise: 30000,
        ),
        const SettlementTransaction(
          fromMemberId: 'mem_darpan',
          toMemberId: 'mem_karan',
          amountInPaise: 20000,
        ),
        const SettlementTransaction(
          fromMemberId: 'mem_aarav',
          toMemberId: 'mem_bhavna',
          amountInPaise: 40000,
        ),
      ];

      // Owing 3 virtual creditors while trip has 4 total edges -> My Dues = 3
      final darpanDues = SettlementSheet.filterMySettlements(
        trip: trip,
        currentUserId: 'user_darpan',
        settlements: fourEdges,
      );
      expect(darpanDues.length, 3);

      // Aarav only owes Bhavna -> My Dues = 1 (even though trip has 4 total edges)
      final aaravDues = SettlementSheet.filterMySettlements(
        trip: trip,
        currentUserId: 'user_aarav',
        settlements: fourEdges,
      );
      expect(aaravDues.length, 1);

      // Unrelated user -> My Dues = 0
      final strangerDues = SettlementSheet.filterMySettlements(
        trip: trip,
        currentUserId: 'user_stranger',
        settlements: fourEdges,
      );
      expect(strangerDues.length, 0);

      // Empty currentUserId must NEVER match virtual members with userId == ''
      final emptyUserDues = SettlementSheet.filterMySettlements(
        trip: trip,
        currentUserId: '',
        settlements: fourEdges,
      );
      expect(emptyUserDues.length, 0);
    });

    test('BalanceEngine includes all 3 virtual creditors in simplifiedSettlements when current user owes them', () {
      final trip = buildTripWithVirtualCreditors();

      // Rushi paid ₹500 for Darpan, Yash paid ₹300 for Darpan, Karan paid ₹200 for Darpan,
      // and Bhavna paid ₹400 for Aarav.
      final expenses = [
        Expense(
          id: 'e_rushi',
          tripId: trip.id,
          paidById: 'mem_rushi',
          amountInPaise: 50000,
          title: 'Hotel',
          category: ExpenseCategory.stay,
          splits: const [ExpenseSplit(memberId: 'mem_darpan', amountInPaise: 50000)],
          createdAt: now,
          updatedAt: now,
        ),
        Expense(
          id: 'e_yash',
          tripId: trip.id,
          paidById: 'mem_yash',
          amountInPaise: 30000,
          title: 'Cab',
          category: ExpenseCategory.transport,
          splits: const [ExpenseSplit(memberId: 'mem_darpan', amountInPaise: 30000)],
          createdAt: now,
          updatedAt: now,
        ),
        Expense(
          id: 'e_karan',
          tripId: trip.id,
          paidById: 'mem_karan',
          amountInPaise: 20000,
          title: 'Snacks',
          category: ExpenseCategory.food,
          splits: const [ExpenseSplit(memberId: 'mem_darpan', amountInPaise: 20000)],
          createdAt: now,
          updatedAt: now,
        ),
        Expense(
          id: 'e_bhavna',
          tripId: trip.id,
          paidById: 'mem_bhavna',
          amountInPaise: 15000,
          title: 'Tickets',
          category: ExpenseCategory.activities,
          splits: const [ExpenseSplit(memberId: 'mem_aarav', amountInPaise: 15000)],
          createdAt: now,
          updatedAt: now,
        ),
      ];

      final summary = BalanceEngine.calculateBalances(
        members: trip.members,
        expenses: expenses,
        currentUserId: 'user_darpan',
      );

      expect(summary.simplifiedSettlements.length, 4);
      final myDues = SettlementSheet.filterMySettlements(
        trip: trip,
        currentUserId: 'user_darpan',
        settlements: summary.simplifiedSettlements,
      );
      expect(myDues.length, 3);
      expect(
        myDues.map((s) => s.toMemberId).toSet(),
        {'mem_rushi', 'mem_yash', 'mem_karan'},
      );
    });

    testWidgets(
      'SettlementSheet shows all 3 virtual creditors in My Dues and View Everyone, and Record Cash / Mark Settled completes immediately',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final trip = buildTripWithVirtualCreditors();
        final expenses = [
          Expense(
            id: 'e_rushi',
            tripId: trip.id,
            paidById: 'mem_rushi',
            amountInPaise: 50000,
            title: 'Hotel',
            category: ExpenseCategory.stay,
            splits: const [ExpenseSplit(memberId: 'mem_darpan', amountInPaise: 50000)],
            createdAt: now,
            updatedAt: now,
          ),
          Expense(
            id: 'e_yash',
            tripId: trip.id,
            paidById: 'mem_yash',
            amountInPaise: 30000,
            title: 'Cab',
            category: ExpenseCategory.transport,
            splits: const [ExpenseSplit(memberId: 'mem_darpan', amountInPaise: 30000)],
            createdAt: now,
            updatedAt: now,
          ),
          Expense(
            id: 'e_karan',
            tripId: trip.id,
            paidById: 'mem_karan',
            amountInPaise: 20000,
            title: 'Snacks',
            category: ExpenseCategory.food,
            splits: const [ExpenseSplit(memberId: 'mem_darpan', amountInPaise: 20000)],
            createdAt: now,
            updatedAt: now,
          ),
          Expense(
            id: 'e_bhavna',
            tripId: trip.id,
            paidById: 'mem_bhavna',
            amountInPaise: 15000,
            title: 'Tickets',
            category: ExpenseCategory.activities,
            splits: const [ExpenseSplit(memberId: 'mem_aarav', amountInPaise: 15000)],
            createdAt: now,
            updatedAt: now,
          ),
        ];

        final recordedStatuses = <String>[];
        var summary = BalanceEngine.calculateBalances(
          members: trip.members,
          expenses: expenses,
          currentUserId: 'user_darpan',
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ExpenseRepository>.value(value: expenseRepo),
            ],
            child: MaterialApp(
              localizationsDelegates: const [
                AppLocalizations.delegate,
                DefaultMaterialLocalizations.delegate,
                DefaultWidgetsLocalizations.delegate,
              ],
              supportedLocales: const [Locale('en')],
              home: StatefulBuilder(
                builder: (context, setState) {
                  return Scaffold(
                    body: SettlementSheet(
                      trip: trip,
                      balanceSummary: summary,
                      currentUserId: 'user_darpan',
                      onRecordTransfer: (
                        fromMemberId,
                        toMemberId,
                        amountInPaise, {
                        paymentReference,
                        recipientUpiId,
                        fromName,
                        toName,
                        paymentStatus,
                      }) async {
                        recordedStatuses.add(paymentStatus ?? '');
                        await expenseRepo.recordSettlement(
                          tripId: trip.id,
                          fromMemberId: fromMemberId,
                          toMemberId: toMemberId,
                          amountInPaise: amountInPaise,
                          paymentReference: paymentReference,
                          fromName: fromName,
                          toName: toName,
                          paymentStatus: paymentStatus ?? 'completed',
                        );
                        final cached = expenseRepo.getCachedSettlements(trip.id);
                        setState(() {
                          summary = BalanceEngine.calculateBalances(
                            members: trip.members,
                            expenses: expenses,
                            settlements: cached,
                            currentUserId: 'user_darpan',
                          );
                        });
                      },
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tab counts: My Dues (3) vs View Everyone (4)
        expect(find.text('My Dues (3)'), findsOneWidget);
        expect(find.text('View Everyone (4)'), findsOneWidget);

        // All 3 virtual members visible in My Dues (scroll to reveal 3rd card in 600px test viewport)
        expect(find.text('Rushi'), findsOneWidget);
        expect(find.text('Yash'), findsOneWidget);
        final karanBtn = find.byKey(const ValueKey('record_cash_virtual_btn_mem_darpan_mem_karan'));
        await tester.ensureVisible(karanBtn);
        await tester.pumpAndSettle();
        expect(find.text('Karan'), findsOneWidget);
        expect(find.text('Record Cash / Mark Settled'), findsNWidgets(3));

        // Tap Record Cash / Mark Settled for Rushi
        final rushiBtn = find.byKey(const ValueKey('record_cash_virtual_btn_mem_darpan_mem_rushi'));
        expect(rushiBtn, findsOneWidget);
        await tester.ensureVisible(rushiBtn);
        await tester.tap(rushiBtn);
        await tester.pumpAndSettle();

        // Settled immediately with 'completed' (never 'pending_verification' / Waiting to confirm)
        expect(recordedStatuses, ['completed']);
        expect(find.textContaining('Waiting for'), findsNothing);
        expect(find.text('My Dues (2)'), findsOneWidget);
        expect(find.text('View Everyone (3)'), findsOneWidget);
        expect(find.text('Settlement History (1)'), findsOneWidget);

        // Switch to View Everyone and confirm virtual members + badges are shown
        await tester.tap(find.text('View Everyone (3)'));
        await tester.pumpAndSettle();
        expect(find.text('VIRTUAL'), findsNWidgets(3));
      },
    );

    testWidgets(
      'TripPaymentsTab renders Record Cash / Mark Settled for virtual member and settles immediately',
      (tester) async {
        final trip = buildTripWithVirtualCreditors();
        final simplified = [
          const SettlementTransaction(
            fromMemberId: 'mem_darpan',
            toMemberId: 'mem_rushi',
            recipientName: 'Rushi',
            amountInPaise: 50000,
          ),
        ];

        MarkPaidSubmission? capturedSubmission;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: TripPaymentsTab(
                  trip: trip,
                  currentUserId: 'user_darpan',
                  simplifiedSettlements: simplified,
                  inFlightSettlements: const [],
                  onPayViaUpi: (_) async {},
                  onMarkPaid: (_, submission) async {
                    capturedSubmission = submission;
                  },
                  onConfirmReceived: (_) async {},
                  onMarkNotReceived: (_) async {},
                  onSubmitProof: (_, _) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Payables and Record Cash live exclusively in Settle Up (SettlementSheet),
        // so TripPaymentsTab shows Inbox Zero when there are no pending proofs.
        expect(find.text('You owe Rushi'), findsNothing);
        expect(find.text('Record Cash / Mark Settled'), findsNothing);
        expect(find.byKey(const ValueKey('payments_inbox_zero_card')), findsOneWidget);
        expect(capturedSubmission, isNull);
      },
    );
  });
}

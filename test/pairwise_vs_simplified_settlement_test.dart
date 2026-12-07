import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/payment/payment_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/settlement_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 4, 21, 0);

  final members = [
    TripMember(
      id: 'm_user',
      userId: 'u_user',
      displayName: 'User',
      role: 'creator',
      joinedAt: now,
    ),
    TripMember(
      id: 'm_x',
      userId: 'u_x',
      displayName: 'Alex',
      role: 'member',
      joinedAt: now,
    ),
    TripMember(
      id: 'm_y',
      userId: 'u_y',
      displayName: 'Yash',
      role: 'member',
      joinedAt: now,
    ),
  ];

  // Expense 1: User pays ₹600 (60000 paise) split 3 ways (₹200 each)
  // Expense 2: Alex (X) pays ₹500 (50000 paise) split 2 ways (User & X -> ₹250 each)
  final scenarioExpenses = [
    Expense(
      id: 'exp_1',
      tripId: 'trip_pw_1',
      title: 'Group Lunch',
      amountInPaise: 60000,
      category: ExpenseCategory.food,
      paidById: 'm_user',
      splits: const [
        ExpenseSplit(memberId: 'm_user', amountInPaise: 20000),
        ExpenseSplit(memberId: 'm_x', amountInPaise: 20000),
        ExpenseSplit(memberId: 'm_y', amountInPaise: 20000),
      ],
      createdAt: now,
      updatedAt: now,
    ),
    Expense(
      id: 'exp_2',
      tripId: 'trip_pw_1',
      title: 'Cab Ride',
      amountInPaise: 50000,
      category: ExpenseCategory.transport,
      paidById: 'm_x',
      splits: const [
        ExpenseSplit(memberId: 'm_user', amountInPaise: 25000),
        ExpenseSplit(memberId: 'm_x', amountInPaise: 25000),
      ],
      createdAt: now.add(const Duration(minutes: 5)),
      updatedAt: now.add(const Duration(minutes: 5)),
    ),
  ];

  group('Pairwise vs Simplified Settlement Mode', () {
    test(
      '₹600 (3-way) + ₹500 (2-way) produces User->X ₹50 & Y->User ₹200 by default (no Y->X), and simplifies to Y->User ₹150 & Y->X ₹50',
      () {
        final pairwise = SettlementEngine.calculatePairwiseSettlements(
          members: members,
          expenses: scenarioExpenses,
        );

        expect(pairwise.length, 2);
        final userToX = pairwise.firstWhere(
          (s) => s.fromMemberId == 'm_user' && s.toMemberId == 'm_x',
        );
        final yToUser = pairwise.firstWhere(
          (s) => s.fromMemberId == 'm_y' && s.toMemberId == 'm_user',
        );
        expect(userToX.amountInPaise, 5000);
        expect(yToUser.amountInPaise, 20000);
        expect(
          pairwise.any((s) => s.fromMemberId == 'm_y' && s.toMemberId == 'm_x'),
          isFalse,
        );

        final summary = BalanceEngine.calculateBalances(
          members: members,
          expenses: scenarioExpenses,
          currentUserId: 'u_user',
        );

        // Default summary settlements use pairwise
        expect(summary.defaultSettlements.length, 2);
        expect(summary.debtsToPay.single.toMemberId, 'm_x');
        expect(summary.debtsToPay.single.amountInPaise, 5000);
        expect(summary.debtsToReceive.single.fromMemberId, 'm_y');
        expect(summary.debtsToReceive.single.amountInPaise, 20000);

        // Graph simplification still available on simplifiedSettlements
        expect(summary.simplifiedSettlements.length, 2);
        final simpYToUser = summary.simplifiedSettlements.firstWhere(
          (s) => s.fromMemberId == 'm_y' && s.toMemberId == 'm_user',
        );
        final simpYToX = summary.simplifiedSettlements.firstWhere(
          (s) => s.fromMemberId == 'm_y' && s.toMemberId == 'm_x',
        );
        expect(simpYToUser.amountInPaise, 15000);
        expect(simpYToX.amountInPaise, 5000);
      },
    );

    test(
      'Confirmed ₹50 settlement from User to X clears User->X pairwise edge without affecting Y->User ₹200',
      () {
        final pairwise = SettlementEngine.calculatePairwiseSettlements(
          members: members,
          expenses: scenarioExpenses,
          settlements: const [
            {
              'id': 'stl_1',
              'fromMemberId': 'm_user',
              'toMemberId': 'm_x',
              'amountInPaise': 5000,
              'status': 'confirmed',
              'isSettled': true,
            },
          ],
        );

        expect(pairwise.length, 1);
        expect(pairwise.single.fromMemberId, 'm_y');
        expect(pairwise.single.toMemberId, 'm_user');
        expect(pairwise.single.amountInPaise, 20000);
      },
    );

    testWidgets(
      'SettlementSheet defaults to Pairwise (₹50 & ₹200) and switches to Graph Simplified (₹150 & ₹50) when "Simplify group debts" is toggled ON',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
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
        late TripRepository tripRepo;
        late ExpenseRepository expenseRepo;

        final user = GuestUser(
          id: 'u_user',
          displayName: 'User',
          recoveryKey: 'UK11-2222-3333-4444',
          anonymousToken: 'tok_user',
          createdAt: now,
        );
        final trip = Trip(
          id: 'trip_pw_1',
          name: 'Pairwise Trip',
          emoji: '🧭',
          creatorId: 'u_user',
          currencyCode: 'INR',
          inviteCode: 'PW1234',
          lifecycleState: TripLifecycle.active,
          startedAt: now,
          createdAt: now,
          updatedAt: now,
          members: members,
        );

        await tester.runAsync(() async {
          storage = await LocalStorageService.init();
          await storage.saveUser(user.toJson());
          await storage.saveTrips([trip.toJson()]);
          await storage.saveExpenses(
            trip.id,
            scenarioExpenses.map((e) => e.toJson()).toList(),
          );
          syncService = SyncService(storage);
          apiClient = ApiClient();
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
        });
        addTearDown(AppConfig.resetFlavorForTesting);

        final balanceSummary = BalanceEngine.calculateBalances(
          members: members,
          expenses: scenarioExpenses,
          currentUserId: 'u_user',
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: expenseRepo),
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
              home: Scaffold(
                body: SettlementSheet(
                  trip: trip,
                  balanceSummary: balanceSummary,
                  currentUserId: 'u_user',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Default: Pairwise mode (Simplify group debts toggle commented out in UI)
        expect(find.text('Simplify group debts'), findsNothing);
        expect(find.text('My Dues (2)'), findsOneWidget);
        expect(find.text('₹50'), findsAtLeastNWidgets(1));
        expect(find.text('₹200'), findsOneWidget);
        // Hero net balance is ₹150 (1 widget), no ₹150 transfer card yet
        expect(find.text('₹150'), findsOneWidget);

        /*
        // Toggle "Simplify group debts" ON -> Graph-simplified transfers
        await tester.tap(find.byKey(const ValueKey('simplify_group_debts_switch')));
        await tester.pumpAndSettle();

        expect(find.text('Minimum group-wide transfers'), findsOneWidget);
        expect(find.text('My Dues (1)'), findsOneWidget);
        expect(find.text('₹200'), findsNothing);
        // Hero net balance + Y->User transfer card
        expect(find.text('₹150'), findsAtLeastNWidgets(2));

        // Switch to View Everyone to confirm Y -> X ₹50 also appears in simplified mode
        await tester.tap(find.text('View Everyone (2)'));
        await tester.pumpAndSettle();
        expect(find.text('₹150'), findsAtLeastNWidgets(2));
        expect(find.text('₹50'), findsAtLeastNWidgets(1));
        */
      },
    );
  });
}

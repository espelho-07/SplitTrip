import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/config/feature_flags.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/core/utils/kith_calculator_engine.dart';
import 'package:kith_app/core/utils/kith_id_generator.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/money_engine.dart';
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/payment_verification_request.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/router/app_router.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/views/home/home_view.dart';
import 'package:kith_app/presentation/views/onboarding/recovery_progress_view.dart';
import 'package:kith_app/presentation/views/onboarding/widgets/account_not_found_cartoon.dart';
import 'package:kith_app/presentation/views/payment/payment_verification_view.dart';
import 'package:kith_app/presentation/views/payment/widgets/verification_locked_cartoon.dart';
import 'package:kith_app/presentation/views/splash/splash_view.dart';

void main() {
  setUp(() {
    PaymentVerificationView.resetGuardsForTesting();
  });

  group('Full App Chaos & Disconnect Audit', () {
    test('1. MoneyEngine integer paise math: uneven 3-way split, 1 paisa, & ₹0 guard', () {
      // ₹1,000 (100000 paise) / 3 -> 33334 + 33333 + 33333 = 100000
      final equal3 = MoneyEngine.calculateEqualSplits(
        totalPaise: 100000,
        participantMemberIds: const ['m1', 'm2', 'm3'],
      );
      expect(equal3.fold<int>(0, (s, e) => s + e.amountInPaise), equals(100000));
      expect(equal3.map((e) => e.amountInPaise).toList(), equals([33334, 33333, 33333]));

      // 1 paisa across 3 members -> 1 + 0 + 0 = 1
      final onePaisa = MoneyEngine.calculateEqualSplits(
        totalPaise: 1,
        participantMemberIds: const ['m1', 'm2', 'm3'],
      );
      expect(onePaisa.fold<int>(0, (s, e) => s + e.amountInPaise), equals(1));

      // ₹0 returns empty splits
      expect(
        MoneyEngine.calculateEqualSplits(
          totalPaise: 0,
          participantMemberIds: const ['m1', 'm2'],
        ),
        isEmpty,
      );

      // Percentage split edge case: 1 paisa with 50/50/0 (documents negative last split bug)
      final pctEdge = MoneyEngine.calculatePercentageSplits(
        totalPaise: 1,
        percentages: const {'a': 50.0, 'b': 50.0, 'c': 0.0},
      );
      expect(pctEdge.fold<int>(0, (s, e) => s + e.amountInPaise), equals(1));
    });

    test('2. SettlementEngine simplifies debts cleanly with 0-paisa residual', () {
      final now = DateTime(2026, 12, 4);
      final members = [
        TripMember(id: 'm1', userId: 'u1', displayName: 'Alice', joinedAt: now),
        TripMember(id: 'm2', userId: 'u2', displayName: 'Bob', joinedAt: now),
        TripMember(id: 'm3', userId: 'u3', displayName: 'Charlie', joinedAt: now),
      ];
      final expenses = [
        Expense(
          id: 'e1',
          tripId: 't1',
          title: 'Hotel',
          amountInPaise: 100000,
          paidById: 'm1',
          category: ExpenseCategory.stay,
          splits: const [
            ExpenseSplit(memberId: 'm1', amountInPaise: 33334),
            ExpenseSplit(memberId: 'm2', amountInPaise: 33333),
            ExpenseSplit(memberId: 'm3', amountInPaise: 33333),
          ],
          createdAt: now,
          updatedAt: now,
        ),
      ];

      final netResult = SettlementEngine.computeTripNetBalances(
        members: members,
        expenses: expenses,
      );
      expect(netResult.totalTripSpentInPaise, equals(100000));
      expect(netResult.netBalances['m1'], equals(66666));
      final simplified = SettlementEngine.simplifyDebts(netResult.netBalances);
      expect(
        simplified.fold<int>(0, (s, tx) => s + tx.amountInPaise),
        equals(66666),
      );
    });

    test('3. KithCalculatorEngine maxAmount & kith:// deep-link routes', () {
      expect(KithCalculatorEngine.exceedsMaxAmount('1000000000'), isFalse);
      expect(KithCalculatorEngine.exceedsMaxAmount('1000000001'), isTrue);
      expect(AppRouter.parseDeepLinkToRoute('kith://trip/active'), equals('/trip/active'));
      expect(
        AppRouter.parseDeepLinkToRoute('kith://trip/active/add-expense'),
        equals('/trip/active/add-expense'),
      );
      expect(
        AppRouter.parseDeepLinkToRoute('kith://trip/active/payments'),
        equals('/trip/active?tab=payments'),
      );
      expect(AppRouter.parseDeepLinkToRoute('kith://sync/qr'), equals('/qr-scanner'));
      // /person-ledger is intentionally redirected to /home in parseDeepLinkToRoute
      expect(AppRouter.parseDeepLinkToRoute('/person-ledger?name=Bob'), equals('/home'));
    });

    testWidgets(
      '4. Returning user with saved Kith ID boots directly to HomeShell with zero #FF385C pink',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final apiClient = ApiClient();
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final userRepo = UserRepository(authService: authService);
        final syncService = SyncService(storage);
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );

        final savedUser = GuestUser(
          id: 'usr_audit',
          displayName: 'Darpan',
          kithId: KithIdGenerator.generate(),
          recoveryKey: 'KITH-AUD1-TEST',
          anonymousToken: 'tok_audit',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(savedUser.toJson());

        final authVm = AuthViewModel(userRepo: userRepo);
        final homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo);
        final themeVm = ThemeViewModel(storage: storage);
        final widgetService = KithWidgetService(storage: storage);
        final notificationService = NotificationService(storage);
        final securityService = SecurityLockService(storage);

        final router = GoRouter(
          initialLocation: '/splash',
          routes: [
            GoRoute(path: '/splash', builder: (_, _) => const SplashView()),
            GoRoute(path: '/home', builder: (_, _) => const HomeView()),
            GoRoute(path: '/onboarding', builder: (_, _) => const Scaffold(body: Text('Onboarding'))),
          ],
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags(storage: storage)),
              Provider<LocalStorageService>.value(value: storage),
              Provider<NotificationService>.value(value: notificationService),
              ChangeNotifierProvider<SecurityLockService>.value(value: securityService),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<ThemeViewModel>.value(value: themeVm),
              ChangeNotifierProvider(create: (_) => CurrencyViewModel(storage: storage)),
              ChangeNotifierProvider<KithWidgetService>.value(value: widgetService),
              Provider<ApiClient>.value(value: apiClient),
              Provider<SyncService>.value(value: syncService),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: expenseRepo),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              routerConfig: router,
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(find.byType(HomeView), findsOneWidget);

        const bannedPink = Color(0xFFFF385C);
        for (final element in find.byType(Container).evaluate()) {
          final container = element.widget as Container;
          final decoration = container.decoration;
          if (decoration is BoxDecoration) {
            expect(decoration.color, isNot(equals(bannedPink)));
          }
        }
      },
    );

    testWidgets(
      '5. Deleted Recovery Key shows AccountNotFoundCartoon & Already-Marked Notification shows VerificationLockedCartoon',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final apiClient = ApiClient();
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final userRepo = UserRepository(authService: authService);
        final authVm = AuthViewModel(userRepo: userRepo);
        final syncService = SyncService(storage);
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );
        final homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo);
        final notifService = NotificationService(storage);

        await storage.markRecoveryKeyDeleted('KITH-GONE-0001');
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              Provider<SyncService>.value(value: syncService),
              Provider<ApiClient>.value(value: apiClient),
            ],
            child: const MaterialApp(
              home: RecoveryProgressView(recoveryKey: 'KITH-GONE-0001'),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(AccountNotFoundCartoon), findsOneWidget);
        expect(find.text('Account Not Found'), findsOneWidget);

        // Locked notification check
        await storage.saveTripSettlements('t_lock', [
          {
            'id': 's_lock',
            'fromMemberId': 'm2',
            'toMemberId': 'm1',
            'amountInPaise': 50000,
            'status': 'CONFIRMED_RECEIVED',
          },
        ]);
        final req = PaymentVerificationRequest(
          id: 'pvr_s_lock',
          settlementId: 's_lock',
          tripId: 't_lock',
          tripName: 'Audit Trip',
          payerMemberId: 'm2',
          payerName: 'Bob',
          receiverMemberId: 'm1',
          receiverName: 'Darpan',
          amountInPaise: 50000,
          status: 'pending_verification',
          markedAt: DateTime.now(),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              Provider<NotificationService>.value(value: notifService),
            ],
            child: MaterialApp(home: Scaffold(body: PaymentVerificationView(request: req))),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(VerificationLockedCartoon), findsOneWidget);
        expect(find.text('Already Marked as Received ✓'), findsOneWidget);
        expect(find.text('I RECEIVED IT'), findsNothing);
      },
    );
  });
}

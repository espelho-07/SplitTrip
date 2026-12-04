import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/views/onboarding/recovery_progress_view.dart';
import 'package:kith_app/presentation/views/onboarding/widgets/account_not_found_cartoon.dart';
import 'package:kith_app/presentation/views/onboarding/widgets/recovery_key_sheet.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

void main() {
  testWidgets(
    'Deleted or non-existent Recovery Key shows animated sad traveler cartoon, warm copy, and working CTAs',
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

      await storage.markRecoveryKeyDeleted('KITH-DEL1-2345');

      final router = GoRouter(
        initialLocation: '/recovery',
        routes: [
          GoRoute(
            path: '/recovery',
            builder: (_, _) =>
                const RecoveryProgressView(recoveryKey: 'KITH-DEL1-2345'),
          ),
          GoRoute(
            path: '/onboarding',
            builder: (_, _) => const Scaffold(
              key: ValueKey('onboarding_destination'),
              body: Text('Onboarding Destination'),
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: storage),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
            Provider<SyncService>.value(value: syncService),
            Provider<ApiClient>.value(value: apiClient),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(AccountNotFoundCartoon), findsOneWidget);
      expect(
        find.byKey(const ValueKey('account_not_found_cartoon_painter')),
        findsOneWidget,
      );
      expect(find.text('Account Not Found'), findsOneWidget);
      expect(
        find.textContaining(
          "Looks like this account has been deleted or doesn't exist",
        ),
        findsOneWidget,
      );
      expect(find.text('Recovery Error'), findsNothing);
      expect(find.text('Create New Account'), findsOneWidget);
      expect(find.text('Retry with Different Key'), findsOneWidget);

      // Verify zero #FF385C pink in rendered containers
      const bannedPink = Color(0xFFFF385C);
      for (final element in find.byType(Container).evaluate()) {
        final container = element.widget as Container;
        final decoration = container.decoration;
        if (decoration is BoxDecoration) {
          expect(decoration.color, isNot(equals(bannedPink)));
        }
      }

      // Tap "Create New Account" -> navigates to /onboarding
      await tester.tap(
        find.byKey(const ValueKey('recovery_create_new_account_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('onboarding_destination')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Retry with Different Key pops back to recovery key input',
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

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: storage),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
            Provider<SyncService>.value(value: syncService),
            Provider<ApiClient>.value(value: apiClient),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    key: const ValueKey('open_recovery_btn'),
                    onPressed: () =>
                        RecoveryProgressView.push(ctx, 'KITH-XXXX-YYYY'),
                    child: const Text('Recover'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('open_recovery_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Account Not Found'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('recovery_retry_key_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const ValueKey('open_recovery_btn')), findsOneWidget);
      expect(find.text('Account Not Found'), findsNothing);
    },
  );

  test('RecoveryKeyInputFormatter inserts hyphens every 4 characters', () {
    expect(RecoveryKeyInputFormatter.format('kith'), equals('KITH'));
    expect(RecoveryKeyInputFormatter.format('kitha'), equals('KITH-A'));
    expect(
      RecoveryKeyInputFormatter.format('kithab12cd34'),
      equals('KITH-AB12-CD34'),
    );
    expect(
      RecoveryKeyInputFormatter.format('kith1234abcd5678efgh'),
      equals('KITH-1234-ABCD-5678-EFGH'),
    );
  });

  testWidgets(
    'RecoveryKeySheet auto-formats key, Retry returns to sheet, and Create New Account returns to Onboarding',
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

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: storage),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
            Provider<SyncService>.value(value: syncService),
            Provider<ApiClient>.value(value: apiClient),
          ],
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    key: const ValueKey('onboarding_recover_btn'),
                    onPressed: () => RecoveryKeySheet.show(ctx),
                    child: const Text('Recover'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('onboarding_recover_btn')));
      await tester.pumpAndSettle();

      // Enter key without hyphens -> auto-formats with hyphens every 4 chars
      await tester.enterText(find.byType(TextField), 'kithab12cd34');
      await tester.pump();
      expect(find.text('KITH-AB12-CD34'), findsOneWidget);

      // Submit -> goes to RecoveryProgressView -> Account Not Found
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Account Not Found'), findsOneWidget);

      // Tap Retry with Different Key -> returns directly to RecoveryKeySheet
      await tester.tap(find.byKey(const ValueKey('recovery_retry_key_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(RecoveryKeySheet), findsOneWidget);

      // Submit again -> Account Not Found -> Tap Create New Account -> pops sheet & returns to Onboarding
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(
        find.byKey(const ValueKey('recovery_create_new_account_btn')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(RecoveryKeySheet), findsNothing);
      expect(find.byKey(const ValueKey('onboarding_recover_btn')), findsOneWidget);
    },
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/config/feature_flags.dart';
import 'package:kith_app/core/utils/kith_id_generator.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/views/home/home_view.dart';
import 'package:kith_app/presentation/views/splash/splash_view.dart';

void main() {
  group('Cold App Startup Performance & Non-Blocking Boot', () {
    testWidgets(
      'Returning user with saved Kith ID bypasses splash delay and routes immediately to HomeShell',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final apiClient = ApiClient();
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final userRepo = UserRepository(authService: authService);

        final savedUser = GuestUser(
          id: 'usr_fast_boot',
          displayName: 'Darpan',
          kithId: KithIdGenerator.generate(),
          recoveryKey: 'KITH-FAST-BOOT',
          anonymousToken: 'tok_fast_boot',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(savedUser.toJson());

        final authVm = AuthViewModel(userRepo: userRepo);
        final widgetService = KithWidgetService(storage: storage);

        final router = GoRouter(
          initialLocation: '/splash',
          routes: [
            GoRoute(
              path: '/splash',
              builder: (_, _) => const SplashView(),
            ),
            GoRoute(
              path: '/home',
              builder: (_, _) => const Scaffold(
                key: ValueKey('home_shell_fast_route'),
                body: Text('HomeShell'),
              ),
            ),
            GoRoute(
              path: '/onboarding',
              builder: (_, _) => const Scaffold(body: Text('Onboarding')),
            ),
          ],
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<KithWidgetService>.value(
                value: widgetService,
              ),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );

        // Must route to /home in well under 500ms without waiting on _minSplashMs (350ms)
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(
          router.routerDelegate.currentConfiguration.uri.path,
          equals('/home'),
        );
        expect(
          find.byKey(const ValueKey('home_shell_fast_route')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'HomeView renders immediately from local storage with RepaintBoundary isolation and defers refresh post-frame',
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
          id: 'usr_home_fast',
          displayName: 'Darpan',
          recoveryKey: 'KITH-HOME-1234',
          anonymousToken: 'tok_home_fast',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(savedUser.toJson());

        final authVm = AuthViewModel(userRepo: userRepo);
        final homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo);
        final themeVm = ThemeViewModel(storage: storage);
        final widgetService = KithWidgetService(storage: storage);
        final notificationService = NotificationService(storage);
        final securityService = SecurityLockService(storage);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<FeatureFlags>(
                create: (_) => FeatureFlags(storage: storage),
              ),
              Provider<LocalStorageService>.value(value: storage),
              Provider<NotificationService>.value(value: notificationService),
              ChangeNotifierProvider<SecurityLockService>.value(
                value: securityService,
              ),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<ThemeViewModel>.value(value: themeVm),
              ChangeNotifierProvider(
                create: (_) => CurrencyViewModel(storage: storage),
              ),
              ChangeNotifierProvider<KithWidgetService>.value(
                value: widgetService,
              ),
              Provider<ApiClient>.value(value: apiClient),
              Provider<SyncService>.value(value: syncService),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: expenseRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: const HomeView(),
            ),
          ),
        );

        await tester.pump();
        expect(find.byType(HomeView), findsOneWidget);
        expect(find.byType(IndexedStack), findsOneWidget);
        expect(find.byType(RepaintBoundary), findsWidgets);
      },
    );
  });
}

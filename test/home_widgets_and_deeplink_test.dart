import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/presentation/router/app_router.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/views/widgets/widget_gallery_view.dart';

void main() {
  group('Home Screen Widgets & Deep-Link Routing', () {
    test('AppRouter.parseDeepLinkToRoute maps all kith:// widget URIs', () {
      expect(
        AppRouter.parseDeepLinkToRoute('kith://trip/active'),
        equals('/trip/active'),
      );
      expect(
        AppRouter.parseDeepLinkToRoute('kith://trip/active/add-expense'),
        equals('/trip/active/add-expense'),
      );
      expect(
        AppRouter.parseDeepLinkToRoute('kith://trip/active/payments'),
        equals('/trip/active?tab=payments'),
      );
      expect(
        AppRouter.parseDeepLinkToRoute('kith://sync/qr'),
        equals('/qr-scanner'),
      );
    });

    testWidgets(
      'WidgetGalleryView displays only the 3 travel-only widgets with Kith palette and zero pink',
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
        final widgetService = KithWidgetService(storage: storage);

        final user = GuestUser(
          id: 'usr_widget_test',
          displayName: 'Darpan',
          recoveryKey: 'KITH-TEST-1234',
          anonymousToken: 'tok_widget_test',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(user.toJson());
        await authVm.initSession();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<KithWidgetService>.value(
                value: widgetService,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: const WidgetGalleryView(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Only the 3 travel-only widgets are displayed (scroll through ListView)
        expect(find.text('Active Trip & Balance Card'), findsOneWidget);
        expect(find.text('4 × 2'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Quick Add Expense Tile'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Quick Add Expense Tile'), findsOneWidget);
        expect(find.text('2 × 2'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Trip Quick Bar'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Trip Quick Bar'), findsOneWidget);
        expect(find.text('4 × 1'), findsOneWidget);

        // Removed non-travel clutter must not be present
        expect(find.textContaining('BUDGET HEALTH'), findsNothing);
        expect(find.textContaining('INTELLIGENCE ENGINE'), findsNothing);
        expect(find.textContaining('Debts & Lending'), findsNothing);

        // Zero #FF385C pink anywhere in rendered widget tree
        const bannedPink = Color(0xFFFF385C);
        for (final element in find.byType(Container).evaluate()) {
          final widget = element.widget as Container;
          final decoration = widget.decoration;
          if (decoration is BoxDecoration) {
            expect(decoration.color, isNot(equals(bannedPink)));
          }
        }
      },
    );
  });
}

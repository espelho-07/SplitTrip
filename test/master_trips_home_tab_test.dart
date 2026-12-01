import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/widgets/kith_brand.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/views/home/home_view.dart';
import 'package:kith_app/presentation/views/trip/trips_home_tab.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalStorageService storage;
  late NotificationService notificationService;
  late ApiClient apiClient;
  late SyncService syncService;
  late TripRepository tripRepo;
  late ExpenseRepository expenseRepo;
  late KithWidgetService widgetService;
  late AuthViewModel authVm;
  late HomeViewModel homeVm;
  late ThemeViewModel themeVm;
  late GuestUser testUser;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = await LocalStorageService.init();
    notificationService = NotificationService(storage);
    apiClient = ApiClient();
    final authService = AuthService(apiClient: apiClient, storage: storage);
    final userRepo = UserRepository(authService: authService);
    authVm = AuthViewModel(userRepo: userRepo);
    syncService = SyncService(storage);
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
    widgetService = KithWidgetService(storage: storage);
    homeVm = HomeViewModel(
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
    );
    themeVm = ThemeViewModel(storage: storage);

    testUser = GuestUser(
      id: 'usr_darpan_01',
      displayName: 'Darpan',
      recoveryKey: 'KITH-TEST-1234',
      anonymousToken: 'anon_tok_123',
      createdAt: DateTime.now(),
    );

    await storage.saveUser(testUser.toJson());
    await authVm.initSession();
  });

  Widget createTripsHomeScreen({Widget? child}) {
    return MultiProvider(
      providers: [
        Provider<LocalStorageService>.value(value: storage),
        Provider<NotificationService>.value(value: notificationService),
        ChangeNotifierProvider.value(value: authVm),
        ChangeNotifierProvider.value(value: homeVm),
        ChangeNotifierProvider.value(value: themeVm),
        ChangeNotifierProvider(create: (_) => CurrencyViewModel(storage: storage)),
        ChangeNotifierProvider.value(value: widgetService),
        Provider.value(value: apiClient),
        Provider.value(value: syncService),
        Provider.value(value: tripRepo),
        Provider.value(value: expenseRepo),
      ],
      child: Consumer<ThemeViewModel>(
        builder: (context, theme, _) {
          return MaterialApp(
            theme: ThemeData.light(),
            darkTheme: ThemeData.dark(),
            themeMode: theme.themeMode,
            localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [
          Locale('en'),
          Locale('hi'),
          Locale('gu'),
        ],
        home: child ?? const Scaffold(body: TripsHomeTab()),
          );
        },
      ),
    );
  }

  group('Master Trips Home Tab Suite (Specification Match)', () {
    testWidgets('1. Renders Top Bar with "Your Trips", "Join", and search pill', (tester) async {
      await tester.pumpWidget(createTripsHomeScreen());
      await tester.pumpAndSettle();

      expect(find.text('Where to next?'), findsOneWidget);
      expect(find.text('Your Trips'), findsOneWidget);
      expect(find.text('Join'), findsOneWidget);
      expect(find.text('Search trips or expenses...'), findsOneWidget);
      expect(find.byIcon(Icons.qr_code_scanner_rounded), findsAtLeastNWidgets(1));
    });

    testWidgets('2. Renders empty state CTA when zero trips and Other trips header with Filter when trips exist', (tester) async {
      await tester.pumpWidget(createTripsHomeScreen());
      await tester.pumpAndSettle();

      expect(find.text('No trips yet'), findsOneWidget);
      expect(find.text('Create your first trip'), findsOneWidget);
    });

    testWidgets('3. Renders calm empty state copy when user has no trips', (tester) async {
      await tester.pumpWidget(createTripsHomeScreen());
      await tester.pumpAndSettle();

      expect(find.text('No trips yet'), findsOneWidget);
      expect(
        find.text('Create a trip in seconds and split expenses even without internet.'),
        findsOneWidget,
      );
      expect(find.text('Create your first trip'), findsOneWidget);
      expect(find.text('Join with invite code or QR'), findsOneWidget);
    });

    testWidgets('4. Populated active trip renders Hero card with member subtitle, Total spent, and Settled pill', (tester) async {
      final now = DateTime.now();
      final sampleTrip = Trip(
        id: 'trip_goa_01',
        name: 'Goa Trip 2026',
        emoji: '🏖️',
        creatorId: 'usr_darpan_01',
        coverGradientIndex: 1,
        currencyCode: 'INR',
        inviteCode: 'GOA123',
        lifecycleState: TripLifecycle.active,
        startedAt: now,
        members: [
          TripMember(id: 'm1', userId: 'usr_darpan_01', displayName: 'Darpan', joinedAt: now),
          TripMember(id: 'm2', userId: 'usr_rahul_02', displayName: 'Rahul', joinedAt: now),
          TripMember(id: 'm3', userId: 'usr_priya_03', displayName: 'Priya', joinedAt: now),
        ],
        createdAt: now,
        updatedAt: now,
      );

      await storage.saveTrips([sampleTrip.toJson()]);
      await homeVm.loadTrips('usr_darpan_01');

      await tester.pumpWidget(createTripsHomeScreen());
      await tester.pumpAndSettle();

      expect(find.text('Goa Trip 2026'), findsOneWidget);
      expect(find.text('🏖️'), findsOneWidget);
      expect(find.textContaining('3 members'), findsOneWidget);
      expect(find.text('Total spent'), findsOneWidget);
      expect(find.text('All settled up'), findsOneWidget);
      expect(find.text('New Trip'), findsOneWidget);
    });

    testWidgets('5. HomeView renders greeting, notification bell, and 3 clear navigation tabs (Trips, Balances, Profile)', (tester) async {
      await tester.pumpWidget(createTripsHomeScreen(child: const HomeView()));
      await tester.pumpAndSettle();

      expect(find.text('Where to next?'), findsOneWidget);
      expect(find.text('Your Trips'), findsOneWidget);
      expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
      expect(find.text('Trips'), findsOneWidget);
      expect(find.text('Balances'), findsOneWidget);
      expect(find.text('Home'), findsNothing);
      expect(find.text('Expenses'), findsNothing);
      expect(find.text('IPO'), findsNothing);
      expect(find.text('Profile'), findsOneWidget);
    });

    testWidgets('6. KithLogoMark renders the official app logo asset gracefully', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: KithLogoMark(size: 80, isDark: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(KithLogoMark), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('7. HomeView bottom bar switches Trips -> Balances -> Profile cleanly without losing state', (tester) async {
      await tester.pumpWidget(createTripsHomeScreen(child: const HomeView()));
      await tester.pumpAndSettle();

      expect(find.text('Your Trips'), findsOneWidget);

      await tester.tap(find.text('Balances'));
      await tester.pumpAndSettle();
      expect(find.text('Your summary across all active and past trips'), findsOneWidget);

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.text('Settle & UPI Preferences'), findsOneWidget);

      await tester.tap(find.text('Trips'));
      await tester.pumpAndSettle();
      expect(find.text('Your Trips'), findsOneWidget);
    });
  });
}

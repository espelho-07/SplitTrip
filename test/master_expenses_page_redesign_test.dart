import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/widgets/morphing_accordion_sheet.dart';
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
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trips_home_tab.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalStorageService storage;
  late SyncService syncService;
  late ApiClient apiClient;
  late UserRepository userRepo;
  late AuthService authService;
  late AuthViewModel authVm;
  late TripRepository tripRepo;
  late ExpenseRepository expenseRepo;
  late HomeViewModel homeVm;

  final testUser = GuestUser(
    id: 'user_main',
    displayName: 'Darpan Parmar',
    avatarUrl: 'https://example.com/avatar.png',
    recoveryKey: 'ABC1-DEF2-GHI3-JKL4',
    anonymousToken: 'anon_test_token_123',
    createdAt: DateTime.now(),
  );

  final activeTrip1 = Trip(
    id: 'trip_goa',
    name: 'Goa Trip',
    emoji: '🌴',
    creatorId: 'user_main',
    inviteCode: 'GOA111',
    lifecycleState: TripLifecycle.active,
    members: [TripMember(id: 'mem_1', userId: 'user_main', displayName: 'Darpan', joinedAt: DateTime.now())],
    createdAt: DateTime.now(),
    updatedAt: DateTime.now(),
  );

  final activeTrip2 = Trip(
    id: 'trip_manali',
    name: 'Manali Trip',
    emoji: '🏔️',
    creatorId: 'user_main',
    inviteCode: 'MAN222',
    lifecycleState: TripLifecycle.active,
    members: [TripMember(id: 'mem_1', userId: 'user_main', displayName: 'Darpan', joinedAt: DateTime.now())],
    createdAt: DateTime.now(),
    updatedAt: DateTime.now(),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = await LocalStorageService.init();
    syncService = SyncService(storage);
    apiClient = ApiClient();
    authService = AuthService(apiClient: apiClient, storage: storage);
    userRepo = UserRepository(authService: authService);
    authVm = AuthViewModel(userRepo: userRepo);

    await storage.saveUser(testUser.toJson());
    await authVm.initSession();

    tripRepo = TripRepository(storage: storage, syncService: syncService, apiClient: apiClient);
    expenseRepo = ExpenseRepository(storage: storage, syncService: syncService, apiClient: apiClient);
    homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo);
  });

  Widget wrapWithProviders(Widget child) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
        ChangeNotifierProvider(create: (_) => CurrencyViewModel(storage: storage)),
        ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
        Provider<LocalStorageService>.value(value: storage),
        Provider<SyncService>.value(value: syncService),
        Provider<TripRepository>.value(value: tripRepo),
        Provider<ExpenseRepository>.value(value: expenseRepo),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('en'), Locale('gu'), Locale('hi')],
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: child,
      ),
    );
  }

  group('Trips Dashboard Entry & Quick Action Redesign Suite', () {
    testWidgets('1. TripsHomeTab exposes 1-tap Join scanner & Create triggers without legacy DashboardTab clutter', (tester) async {
      await tester.pumpWidget(wrapWithProviders(const Scaffold(body: TripsHomeTab())));
      await tester.pumpAndSettle();

      expect(find.text('Trips'), findsOneWidget);
      expect(find.text('Join'), findsOneWidget);
      expect(find.text('New Trip'), findsOneWidget);
      expect(find.text('CURRENT TRIP'), findsOneWidget);
      expect(find.text('No active trip'), findsOneWidget);
      expect(find.text('ALL TRIPS'), findsOneWidget);
      expect(find.text('No completed trips yet'), findsOneWidget);
      expect(find.text('Voice AI'), findsNothing);
      expect(find.text('Quick Actions'), findsNothing);
    });

    testWidgets('2. MorphingAccordionSheet expenses mode lets user pick across multiple active trips cleanly', (tester) async {
      await storage.saveTrips([activeTrip1.toJson(), activeTrip2.toJson()]);
      await homeVm.loadTrips(testUser.id);

      await tester.pumpWidget(
        wrapWithProviders(
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    MorphingAccordionSheet.show(
                      context,
                      heroTag: 'test_search_pill',
                      initialMode: MorphingFlowMode.expenses,
                      trips: [activeTrip1, activeTrip2],
                      tripBalances: homeVm.tripBalances,
                    );
                  },
                  child: const Text('Open Search'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Search'));
      await tester.pumpAndSettle();

      expect(find.text('Goa Trip'), findsAtLeastNWidgets(1));
      expect(find.text('Manali Trip'), findsOneWidget);
    });
  });
}

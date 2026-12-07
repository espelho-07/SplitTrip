import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/viewmodels/add_expense_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/add_expense/add_expense_view.dart';
import 'package:kith_app/presentation/views/add_expense/voice_review_view.dart';

void main() {
  late LocalStorageService storage;
  late SyncService syncService;
  late ApiClient apiClient;
  late TripRepository tripRepo;
  late ExpenseRepository expenseRepo;
  late AuthViewModel authVm;
  late TripDetailViewModel tripDetailVm;
  late AddExpenseViewModel addVm;
  late HomeViewModel homeVm;
  late KithWidgetService widgetService;
  late CurrencyViewModel currencyVm;

  final testTrip = Trip(
    id: 'trip_voice_test',
    name: 'Goa Trip',
    emoji: '🏖️',
    creatorId: 'user_darpan',
    inviteCode: 'GOA123',
    members: [
      TripMember(id: 'mem_1', userId: 'user_darpan', displayName: 'Darpan Parmar', joinedAt: DateTime.now()),
      TripMember(id: 'mem_2', userId: 'user_rahul', displayName: 'Rahul Verma', joinedAt: DateTime.now()),
    ],
    createdAt: DateTime.now().subtract(const Duration(days: 1)),
    updatedAt: DateTime.now(),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = await LocalStorageService.init();
    syncService = SyncService(storage);
    apiClient = ApiClient();
    final authService = AuthService(apiClient: apiClient, storage: storage);
    final userRepo = UserRepository(authService: authService);
    authVm = AuthViewModel(userRepo: userRepo);
    tripRepo = TripRepository(storage: storage, syncService: syncService, apiClient: apiClient);
    expenseRepo = ExpenseRepository(storage: storage, syncService: syncService, apiClient: apiClient);
    homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo);
    tripDetailVm = TripDetailViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo);
    addVm = AddExpenseViewModel(expenseRepo: expenseRepo);
    widgetService = KithWidgetService(storage: storage);
    currencyVm = CurrencyViewModel(storage: storage);

    await authVm.createGuestSession('Darpan Parmar');
    await storage.saveTrips([testTrip.toJson()]);
  });

  tearDown(() {
    tripDetailVm.stopHeartbeat();
  });

  Widget createAddExpenseScreen({int initialTab = 0}) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: authVm),
        ChangeNotifierProvider.value(value: homeVm),
        ChangeNotifierProvider.value(value: tripDetailVm),
        ChangeNotifierProvider.value(value: addVm),
        ChangeNotifierProvider.value(value: currencyVm),
        Provider.value(value: tripRepo),
        Provider.value(value: expenseRepo),
        ChangeNotifierProvider.value(value: widgetService),
      ],
      child: MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: AddExpenseView(
          tripId: 'trip_voice_test',
          initialTab: initialTab,
        ),
      ),
    );
  }

  group('AddExpenseView Voice Tab Tests', () {
    testWidgets('Renders Voice Multi-Expense tab with mic and examples', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tripDetailVm.loadTrip('trip_voice_test', 'user_darpan');
      await tester.pumpWidget(createAddExpenseScreen(initialTab: 0));
      await tester.pumpAndSettle();

      expect(find.textContaining('upgrading Voice AI'), findsOneWidget);
      expect(find.text('Switch to Manual Entry'), findsOneWidget);

      tripDetailVm.stopHeartbeat();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('Tapping Switch to Manual Entry switches from Voice AI to Manual form', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tripDetailVm.loadTrip('trip_voice_test', 'user_darpan');
      await tester.pumpWidget(createAddExpenseScreen(initialTab: 0));
      await tester.pumpAndSettle();

      expect(find.textContaining('upgrading Voice AI'), findsOneWidget);
      await tester.tap(find.text('Switch to Manual Entry'));
      await tester.pumpAndSettle();

      expect(find.textContaining('upgrading Voice AI'), findsNothing);
      expect(find.textContaining('Save Expense'), findsOneWidget);

      tripDetailVm.stopHeartbeat();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('Mode tabs switch cleanly between Manual, Voice AI, and Receipt Scan', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tripDetailVm.loadTrip('trip_voice_test', 'user_darpan');
      await tester.pumpWidget(createAddExpenseScreen(initialTab: 2));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Voice AI'));
      await tester.pumpAndSettle();
      expect(find.textContaining('upgrading Voice AI'), findsOneWidget);

      await tester.tap(find.text('Receipt Scan'));
      await tester.pumpAndSettle();
      expect(find.textContaining('upgrading Receipt Scan'), findsOneWidget);

      tripDetailVm.stopHeartbeat();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  });
}

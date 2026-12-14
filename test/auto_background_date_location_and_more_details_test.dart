import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/background_expense_context_service.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/viewmodels/add_expense_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/add_expense/add_expense_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/expense_detail_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixedTime = DateTime(2026, 12, 14, 16, 48);
  final user = GuestUser(
    id: 'u_darpan',
    kithId: 'KITH-DARP-0001',
    displayName: 'Darpan',
    recoveryKey: 'KITH-DARP-1111',
    anonymousToken: 'tok_darpan',
    createdAt: fixedTime,
  );
  final trip = Trip(
    id: 'trip_goa',
    name: 'Goa Squad',
    creatorId: user.id,
    inviteCode: 'GOA123',
    currencyCode: 'INR',
    members: [
      TripMember(
        id: 'm_darpan',
        userId: user.id,
        displayName: 'Darpan',
        role: 'creator',
        joinedAt: fixedTime,
      ),
      TripMember(
        id: 'm_meet',
        userId: 'u_meet',
        displayName: 'Meet',
        role: 'member',
        joinedAt: fixedTime,
      ),
    ],
    createdAt: fixedTime,
    updatedAt: fixedTime,
  );

  tearDown(() {
    BackgroundExpenseContextService.setInstanceForTesting(null);
  });

  group('Decluttered AddExpenseView + Auto Background Context + More Details', () {
    testWidgets(
      '1. AddExpenseView hides Date & Location inputs and silently captures Date, Time & Starbucks Cafe in background on save',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'kith_user': jsonEncode(user.toJson()),
          'kith_trips': jsonEncode([trip.toJson()]),
        });
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        await storage.saveUser(user.toJson());
        await storage.saveTrips([trip.toJson()]);

        final apiClient = ApiClient();
        final syncService = SyncService(storage);
        final eventBus = AppEventBus();
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
          eventBus: eventBus,
        );
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
          eventBus: eventBus,
        );
        final authVm =
            AuthViewModel(userRepo: UserRepository(authService: authService));
        await authVm.initSession();
        final addVm = AddExpenseViewModel(
          expenseRepo: expenseRepo,
        );
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
          eventBus: eventBus,
          enablePeriodicHeartbeat: false,
        );
        final homeVm = HomeViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
          eventBus: eventBus,
        );
        await tripDetailVm.loadTrip(trip.id, user.id);

        BackgroundExpenseContextService.setInstanceForTesting(
          BackgroundExpenseContextService(
            captureOverride: (_) async => BackgroundExpenseContext(
              timestamp: fixedTime,
              locationName: 'Starbucks Cafe',
              latitude: 18.5362,
              longitude: 73.8939,
            ),
          ),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<SyncService>.value(value: syncService),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<AddExpenseViewModel>.value(value: addVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(
                value: tripDetailVm,
              ),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
            ],
            child: MaterialApp(
              home: AddExpenseView(tripId: trip.id),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Manual Date & Location inputs are completely removed from UI
        expect(find.text('Location (e.g. Cafe, Airport)'), findsNothing);
        expect(find.text('GPS'), findsNothing);
        expect(find.byIcon(Icons.calendar_today_rounded), findsNothing);

        // Background context service captured Starbucks Cafe + exact timestamp
        expect(addVm.location, 'Starbucks Cafe');
        expect(addVm.createdAt, isNotNull);
        expect(addVm.createdAt!.year, fixedTime.year);
        expect(addVm.createdAt!.month, fixedTime.month);
        expect(addVm.createdAt!.day, fixedTime.day);

        authVm.dispose();
        addVm.dispose();
        tripDetailVm.dispose();
        homeVm.dispose();
        syncService.dispose();
      },
    );

    testWidgets(
      '2. ExpenseDetailSheet renders More Details section with Date, Time & 📍 Starbucks Cafe',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final syncService = SyncService(storage);

        final expense = Expense(
          id: 'exp_coffee',
          tripId: trip.id,
          title: 'Cold Brew',
          category: ExpenseCategory.food,
          amountInPaise: 45000,
          paidById: 'm_darpan',
          paidByMap: const {'m_darpan': 45000},
          splitType: SplitType.equal,
          splits: const [
            ExpenseSplit(memberId: 'm_darpan', amountInPaise: 22500),
            ExpenseSplit(memberId: 'm_meet', amountInPaise: 22500),
          ],
          location: 'Starbucks Cafe',
          createdAt: fixedTime,
          updatedAt: fixedTime,
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<SyncService>.value(value: syncService),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: ExpenseDetailSheet(
                  expense: expense,
                  trip: trip,
                  currentUserId: user.id,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('expense_detail_more_details_card')),
          findsOneWidget,
        );
        expect(find.text('More Details'), findsOneWidget);
        expect(
          find.text(DateFormat('EEE, dd MMM yyyy').format(fixedTime.toLocal())),
          findsOneWidget,
        );
        expect(
          find.text(DateFormat('h:mm a').format(fixedTime.toLocal())),
          findsOneWidget,
        );
        expect(find.text('📍 Starbucks Cafe'), findsOneWidget);

        syncService.dispose();
      },
    );
  });
}

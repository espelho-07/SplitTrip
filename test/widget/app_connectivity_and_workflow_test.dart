import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/events/app_events.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_draft.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/receipt_data.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/router/app_router.dart';
import 'package:kith_app/presentation/viewmodels/add_expense_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/widgets/member_spend_breakdown_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('Journey 1: Cross-ViewModel Event-Driven Reactive State Sync', () {
    late SharedPreferences prefs;
    late LocalStorageService storage;
    late ApiClient apiClient;
    late SyncService syncService;
    late TripRepository tripRepo;
    late ExpenseRepository expenseRepo;
    late AppEventBus eventBus;

    final now = DateTime(2026, 11, 22);
    final userA = {'id': 'user_a', 'displayName': 'Alice', 'email': 'alice@test.com'};
    final memberA = TripMember(
      id: 'mbr_a',
      userId: 'user_a',
      displayName: 'Alice',
      role: 'creator',
      joinedAt: now,
    );
    final memberB = TripMember(
      id: 'mbr_b',
      userId: 'user_b',
      displayName: 'Bob',
      role: 'member',
      joinedAt: now,
    );

    final initialTrip = Trip(
      id: 'trip_100',
      name: 'Goa Holiday',
      emoji: '🏖️',
      creatorId: 'user_a',
      inviteCode: 'GOA123',
      members: [memberA, memberB],
      lifecycleState: TripLifecycle.active,
      createdAt: now,
      updatedAt: now,
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      storage = LocalStorageService(prefs);
      await storage.saveUser(userA);

      final mockClient = MockClient((request) async {
        return http.Response(jsonEncode({'data': []}), 200, headers: {'content-type': 'application/json'});
      });
      apiClient = ApiClient(httpClient: mockClient);
      syncService = SyncService(storage);
      eventBus = AppEventBus();

      tripRepo = TripRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: eventBus,
      );
      expenseRepo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: eventBus,
      );

      // Seed initial trip in storage
      await storage.saveTrips([initialTrip.toJson()]);
    });

    test('TripUpdatedEvent updates HomeViewModel and TripDetailViewModel reactively', () async {
      final homeVm = HomeViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        eventBus: eventBus,
      );
      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        eventBus: eventBus,
      );

      // Hydrate initial state
      await homeVm.loadTrips('user_a');
      expect(homeVm.trips.length, 1);
      expect(homeVm.trips.first.name, 'Goa Holiday');

      tripDetailVm.hydrateLocally('trip_100', 'user_a');
      expect(tripDetailVm.trip?.name, 'Goa Holiday');

      // Update trip title and add a new member C
      final memberC = TripMember(
        id: 'mbr_c',
        userId: 'user_c',
        displayName: 'Charlie',
        role: 'member',
        joinedAt: now,
      );
      final updatedTrip = initialTrip.copyWith(
        name: 'Goa Beach Party 2026',
        members: [memberA, memberB, memberC],
      );

      // Fire TripUpdatedEvent via eventBus
      eventBus.emit(TripUpdatedEvent(trip: updatedTrip));
      await Future.delayed(const Duration(milliseconds: 20));

      // HomeViewModel should have the updated trip name and 3 members
      expect(homeVm.trips.first.name, 'Goa Beach Party 2026');
      expect(homeVm.trips.first.members.length, 3);

      // TripDetailViewModel should have updated trip name and members
      expect(tripDetailVm.trip?.name, 'Goa Beach Party 2026');
      expect(tripDetailVm.trip?.members.length, 3);

      homeVm.dispose();
      tripDetailVm.dispose();
    });

    test('ExpenseCreatedEvent updates HomeViewModel and TripDetailViewModel balances automatically', () async {
      final homeVm = HomeViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        eventBus: eventBus,
      );
      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        eventBus: eventBus,
      );

      await homeVm.loadTrips('user_a');
      tripDetailVm.hydrateLocally('trip_100', 'user_a');
      expect(homeVm.overallNetBalanceInPaise, 0);

      // Alice pays ₹2,000 (200,000 paise) split equally between Alice and Bob
      final newExpense = Expense(
        id: 'exp_1',
        tripId: 'trip_100',
        title: 'Seafood Feast',
        amountInPaise: 200000,
        paidById: 'mbr_a',
        category: ExpenseCategory.food,
        splitType: SplitType.equal,
        splits: [
          ExpenseSplit(memberId: 'mbr_a', amountInPaise: 100000),
          ExpenseSplit(memberId: 'mbr_b', amountInPaise: 100000),
        ],
        createdAt: now,
        updatedAt: now,
      );

      // Create via expenseRepo to update cache, storage and emit event
      await expenseRepo.addExpense(newExpense);
      await Future.delayed(const Duration(milliseconds: 20));

      // Alice lent Bob ₹1,000 (100,000 paise), so Alice's net balance should be +100,000 paise
      expect(homeVm.overallNetBalanceInPaise, 100000);
      expect(tripDetailVm.balanceSummary.currentUserNetBalanceInPaise, 100000);

      homeVm.dispose();
      tripDetailVm.dispose();
    });
  });

  group('Journey 2: OCR Receipt Confirmation to Form Flow', () {
    late SharedPreferences prefs;
    late LocalStorageService storage;
    late ApiClient apiClient;
    late SyncService syncService;
    late ExpenseRepository expenseRepo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      storage = LocalStorageService(prefs);
      final mockClient = MockClient((request) async => http.Response(jsonEncode({}), 200));
      apiClient = ApiClient(httpClient: mockClient);
      syncService = SyncService(storage);
      expenseRepo = ExpenseRepository(storage: storage, syncService: syncService, apiClient: apiClient);
    });

    test('AddExpenseViewModel switches tab and populates fields when receipt is confirmed', () {
      final addVm = AddExpenseViewModel(expenseRepo: expenseRepo);
      expect(addVm.currentTab, 2); // default tab is 2 (manual)

      // User navigates to Scan tab (tab 1)
      addVm.setTab(1);
      expect(addVm.currentTab, 1);

      // Receipt OCR confirms ₹3,450 at 'Fishermans Wharf'
      final confirmedReceipt = ReceiptData(
        id: 'rcp_1',
        merchant: const ReceiptMerchant(name: 'Fishermans Wharf', address: 'Panaji, Goa'),
        summary: const ReceiptSummary(totalInPaise: 345000),
        imagePath: '/data/user/0/receipt_sample.jpg',
        predictedCategory: ExpenseCategory.food,
        receipt: ReceiptMetadata(date: DateTime(2026, 11, 22), receiptNumber: 'INV-9821'),
      );

      addVm.applyReceiptData(confirmedReceipt);

      // Must switch to Manual Tab (tab 2)
      expect(addVm.currentTab, 2);
      expect(addVm.title, 'Fishermans Wharf');
      expect(addVm.amountInPaise, 345000);
      expect(addVm.receiptUrl, '/data/user/0/receipt_sample.jpg');
      expect(addVm.category, ExpenseCategory.food);
      expect(addVm.location, 'Panaji, Goa');
    });
  });

  group('Journey 3: Voice AI Multiple Drafts Batch Confirmation Flow', () {
    late SharedPreferences prefs;
    late LocalStorageService storage;
    late ApiClient apiClient;
    late SyncService syncService;
    late ExpenseRepository expenseRepo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      storage = LocalStorageService(prefs);
      await storage.saveUser({'id': 'user_1', 'displayName': 'Alice'});
      final mockClient = MockClient((request) async => http.Response(jsonEncode({}), 200));
      apiClient = ApiClient(httpClient: mockClient);
      syncService = SyncService(storage);
      expenseRepo = ExpenseRepository(storage: storage, syncService: syncService, apiClient: apiClient);
    });

    test('saveMultipleConfirmedDrafts persists drafts into local storage', () async {
      final addVm = AddExpenseViewModel(expenseRepo: expenseRepo);
      final now = DateTime(2026, 11, 22);
      final memberA = TripMember(id: 'mbr_1', userId: 'user_1', displayName: 'Alice', role: 'creator', joinedAt: now);
      final testTrip = Trip(id: 'trip_100', name: 'Trip 100', creatorId: 'user_1', inviteCode: 'T100', members: [memberA], createdAt: now, updatedAt: now);
      addVm.init(trip: testTrip, currentUserId: 'user_1');

      final drafts = [
        const ExpenseDraft(
          title: 'Uber to Airport',
          amountInPaise: 65000,
          category: ExpenseCategory.transport,
          splitType: SplitType.equal,
          confidence: 1.0,
          rawInput: 'Uber to Airport 650',
          source: ExpenseDraftSource.voice,
        ),
        const ExpenseDraft(
          title: 'Morning Coffee',
          amountInPaise: 32000,
          category: ExpenseCategory.food,
          splitType: SplitType.equal,
          confidence: 1.0,
          rawInput: 'Morning Coffee 320',
          source: ExpenseDraftSource.voice,
        ),
      ];

      final saved = await addVm.saveMultipleConfirmedDrafts('trip_100', drafts);
      expect(saved.length, 2);
      expect(saved[0].title, 'Uber to Airport');
      expect(saved[0].amountInPaise, 65000);
      expect(saved[1].title, 'Morning Coffee');
      expect(saved[1].amountInPaise, 32000);

      // Verify cached in storage
      final storedExpenses = storage.getSavedExpenses('trip_100');
      expect(storedExpenses.length, 2);
    });
  });

  group('Journey 4: Deep Link & Router Navigation Coverage', () {
    test('AppRouter.parseDeepLinkToRoute parses all canonical screens and formats', () {
      // 1. Direct relative routes
      expect(AppRouter.parseDeepLinkToRoute('/trip/t123'), '/trip/t123');
      expect(AppRouter.parseDeepLinkToRoute('/trip/t123/members'), '/trip/t123/members');
      expect(AppRouter.parseDeepLinkToRoute('/trip/t123/add-expense?tab=1'), '/trip/t123/add-expense?tab=1');

      // 2. Custom Scheme URLs (kith://...)
      expect(AppRouter.parseDeepLinkToRoute('kith://trip/trip_99?expenseId=exp_1'), '/trip/trip_99?expenseId=exp_1');
      expect(AppRouter.parseDeepLinkToRoute('kith://kith.app/trip/trip_99'), '/trip/trip_99');
      expect(AppRouter.parseDeepLinkToRoute('kith://join?code=GOA2026'), '/join-trip?code=GOA2026');

      // 3. Newly added screens in Phase 4
      expect(AppRouter.parseDeepLinkToRoute('kith://payment-methods'), '/payment-methods');
      expect(AppRouter.parseDeepLinkToRoute('kith://profile'), '/profile/edit');
      expect(AppRouter.parseDeepLinkToRoute('kith://privacy-policy'), '/privacy-policy');
      expect(AppRouter.parseDeepLinkToRoute('kith://language-select?isSettings=true'), '/language-select?isSettings=true');
      expect(AppRouter.parseDeepLinkToRoute('kith://qr-scanner'), '/qr-scanner');
      expect(AppRouter.parseDeepLinkToRoute('kith://trip-preview?code=ABC'), '/trip-preview?code=ABC');
      expect(AppRouter.parseDeepLinkToRoute('kith://widgets'), '/widgets');
      expect(AppRouter.parseDeepLinkToRoute('kith://guide'), '/guide');
      expect(AppRouter.parseDeepLinkToRoute('kith://help'), '/help');
      expect(AppRouter.parseDeepLinkToRoute('kith://cloud-settings'), '/cloud-settings');

      // 4. Legacy Safety Redirects: /person-ledger, /personal/debts -> /home
      expect(AppRouter.parseDeepLinkToRoute('/person-ledger?name=Aarav'), '/home');
      expect(AppRouter.parseDeepLinkToRoute('/personal/debts'), '/home');
      expect(AppRouter.parseDeepLinkToRoute('/balances'), '/home');

      // 5. Invalid / Unknown URLs
      expect(AppRouter.parseDeepLinkToRoute(''), isNull);
      expect(AppRouter.parseDeepLinkToRoute('ftp://invalid.com'), isNull);
    });
  });

  group('Journey 5: Member Spending Breakdown Sheet UI Integration', () {
    testWidgets('MemberSpendBreakdownSheet renders spending breakdown for selected member', (tester) async {
      final now = DateTime(2026, 11, 22);
      final memberA = TripMember(
        id: 'mbr_a',
        userId: 'user_a',
        displayName: 'Alice',
        role: 'creator',
        joinedAt: now,
      );
      final memberB = TripMember(
        id: 'mbr_b',
        userId: 'user_b',
        displayName: 'Bob',
        role: 'member',
        joinedAt: now,
      );

      final trip = Trip(
        id: 'trip_100',
        name: 'Goa Trip',
        creatorId: 'user_a',
        inviteCode: 'GOA123',
        members: [memberA, memberB],
        createdAt: now,
        updatedAt: now,
      );

      final expenses = [
        Expense(
          id: 'exp_1',
          tripId: 'trip_100',
          title: 'Dinner at Beach',
          amountInPaise: 400000,
          paidById: 'mbr_a',
          category: ExpenseCategory.food,
          splitType: SplitType.equal,
          splits: [
            ExpenseSplit(memberId: 'mbr_a', amountInPaise: 200000),
            ExpenseSplit(memberId: 'mbr_b', amountInPaise: 200000),
          ],
          createdAt: now,
          updatedAt: now,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  MemberSpendBreakdownSheet.show(
                    ctx,
                    trip: trip,
                    member: memberB,
                    expenses: expenses,
                    currentUserId: 'user_a',
                  );
                },
                child: const Text('Open Breakdown'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Breakdown'));
      await tester.pumpAndSettle();

      // Check member name and trip details in sheet
      expect(find.text('Bob'), findsWidgets);
      expect(find.text('Itemized Expense Breakdown'), findsOneWidget);
      expect(find.text('Dinner at Beach'), findsOneWidget);
    });
  });
}

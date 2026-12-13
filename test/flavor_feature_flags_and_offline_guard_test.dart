import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/config/feature_flags.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/payment/payment_service.dart';
import 'package:kith_app/core/services/app_version_service.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/core/widgets/beta_badge.dart';
import 'package:kith_app/core/widgets/offline_mode_notice_dialog.dart';
import 'package:kith_app/presentation/views/trip/widgets/cloud_backup_status_pill.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_partial_payment.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/add_expense_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/add_expense/add_expense_view.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/settlement_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  tearDown(() {
    FeatureFlags.setInstance(null);
    ConnectivityService.setInstance(null);
    AppConfig.resetFlavorForTesting(AppFlavor.main);
  });

  group('Tasks 1 & 2 — Flutter Flavors, FeatureFlags Engine & BETA Badge', () {
    late LocalStorageService storage;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      storage = LocalStorageService(prefs);
    });

    test('1. AppConfig & FeatureFlags resolve correct Main vs Beta flavor defaults', () {
      AppConfig.setFlavor(AppFlavor.main);
      expect(AppConfig.isMain, isTrue);
      expect(AppConfig.isBeta, isFalse);
      expect(AppConfig.applicationId, equals('com.nirniq.kith'));
      expect(AppConfig.displayAppName, equals('Kith'));

      final mainFlags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      expect(mainFlags.enableOfflineMutations, isTrue);
      expect(mainFlags.enableBleMeshSync, isTrue);
      expect(mainFlags.enablePartialPayments, isTrue);

      AppConfig.setFlavor(AppFlavor.beta);
      expect(AppConfig.isMain, isFalse);
      expect(AppConfig.isBeta, isTrue);
      expect(AppConfig.applicationId, equals('com.nirniq.kith.beta'));
      expect(AppConfig.displayAppName, equals('Kith Beta'));

      final betaFlags = FeatureFlags(flavor: AppFlavor.beta, storage: storage);
      expect(betaFlags.enableOfflineMutations, isTrue);
      expect(betaFlags.enableBleMeshSync, isTrue);
      expect(betaFlags.enablePartialPayments, isTrue);
    });

    test('2. Remote override from /api/version promotes or toggles Main feature flags and caches locally', () async {
      AppConfig.setFlavor(AppFlavor.main);
      final mainFlags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      expect(mainFlags.enableOfflineMutations, isTrue);
      expect(mainFlags.enableBleMeshSync, isTrue);
      expect(mainFlags.enablePartialPayments, isTrue);

      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'data': {
              'latestVersion': '2.0.25',
              'minimumSupportedVersion': '2.0.0',
              'releaseNotes': 'Remote feature switch',
              'storeUrl': 'https://play.google.com/store/apps/details?id=com.nirniq.kith',
              'updatePriority': 'flexible',
              'featureFlags': {
                'new_sync_engine': true,
              },
              'flavorFlags': {
                'main': {
                  'enableOfflineMutations': false,
                  'enableBleMeshSync': false,
                  'enablePartialPayments': false,
                },
              },
            },
          }),
          200,
        );
      });

      final apiClient = ApiClient(httpClient: mockClient);
      final syncService = SyncService(storage);
      final versionService = AppVersionService(
        apiClient: apiClient,
        storage: storage,
        syncService: syncService,
        featureFlags: mainFlags,
      );

      await versionService.checkVersion(overrideInstalledVersion: '2.0.25');

      expect(mainFlags.enableOfflineMutations, isFalse);
      expect(mainFlags.enableBleMeshSync, isFalse);
      expect(mainFlags.enablePartialPayments, isFalse);

      // Re-instantiate offline: cached remote overrides persist across app restart
      final restartedFlags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      expect(restartedFlags.enableOfflineMutations, isFalse);
      expect(restartedFlags.enableBleMeshSync, isFalse);
      expect(restartedFlags.enablePartialPayments, isFalse);
    });

    testWidgets('3. BetaBadge renders strictly when AppFlavor.beta is active', (tester) async {
      AppConfig.setFlavor(AppFlavor.main);
      final mainFlags = FeatureFlags(flavor: AppFlavor.main);

      await tester.pumpWidget(
        ChangeNotifierProvider<FeatureFlags>.value(
          value: mainFlags,
          child: const MaterialApp(home: Scaffold(body: BetaBadge())),
        ),
      );
      expect(find.text('BETA'), findsNothing);

      AppConfig.setFlavor(AppFlavor.beta);
      final betaFlags = FeatureFlags(flavor: AppFlavor.beta);

      await tester.pumpWidget(
        ChangeNotifierProvider<FeatureFlags>.value(
          value: betaFlags,
          child: const MaterialApp(home: Scaffold(body: BetaBadge())),
        ),
      );
      await tester.pump();
      expect(find.text('BETA'), findsOneWidget);
    });
  });

  group('Task 3 — Unified Offline-First Flow (Main & Beta)', () {
    late LocalDatabaseService dbService;
    late LocalStorageService storage;
    late SyncService syncService;
    late ApiClient apiClient;
    late AppEventBus eventBus;
    late ConnectivityService connectivity;
    late GuestUser alice;
    late Trip sampleTrip;
    late Expense seededExpense;

    final now = DateTime(2026, 11, 27, 12, 0);

    tearDown(OfflineModeNoticeDialog.resetSessionForTesting);

    Future<void> seedEnvironment({required bool online}) async {
      SharedPreferences.setMockInitialValues({});
      dbService = LocalDatabaseService.inMemory();
      storage = await LocalStorageService.init(dbService: dbService);
      syncService = SyncService(storage);
      apiClient = ApiClient(
        httpClient: MockClient((_) async {
          if (!online) {
            throw const SocketException('No internet');
          }
          return http.Response('{"data":{}}', 200);
        }),
      );
      if (!online) {
        syncService.handleConnectivityChange(false);
      }
      eventBus = AppEventBus();
      connectivity = ConnectivityService(
        apiClient: apiClient,
        syncService: syncService,
        overrideOnlineForTesting: online,
      );

      alice = GuestUser(
        id: 'usr_alice',
        kithId: 'KITH-ALIC-1111',
        displayName: 'Alice',
        recoveryKey: 'KITH-REC1-1111',
        anonymousToken: 'tok_alice',
        createdAt: now,
      );
      await storage.saveUser(alice.toJson());

      sampleTrip = Trip(
        id: 'trip_guard_1',
        name: 'Spiti Valley',
        emoji: '🏔️',
        creatorId: alice.id,
        inviteCode: 'SPITI1',
        members: [
          TripMember(
            id: 'mem_alice',
            userId: alice.id,
            displayName: 'Alice',
            role: 'creator',
            joinedAt: now,
          ),
          TripMember(
            id: 'mem_bob',
            userId: 'usr_bob',
            displayName: 'Bob',
            role: 'member',
            joinedAt: now,
          ),
        ],
        lifecycleState: TripLifecycle.active,
        createdAt: now,
        updatedAt: now,
      );

      seededExpense = Expense(
        id: 'exp_seeded_1',
        tripId: sampleTrip.id,
        paidById: 'mem_alice',
        amountInPaise: 100000, // ₹1,000 split ₹500 each
        title: 'Base Camp Tent',
        category: ExpenseCategory.stay,
        splits: const [
          ExpenseSplit(memberId: 'mem_alice', amountInPaise: 50000),
          ExpenseSplit(memberId: 'mem_bob', amountInPaise: 50000),
        ],
        createdAt: now,
        updatedAt: now,
      );

      await storage.saveTrips([sampleTrip.toJson()]);
      await storage.saveExpenses(sampleTrip.id, [seededExpense.toJson()]);
    }

    int outboxRowCount() => dbService.getOutboxMutations().length;

    final sha256Regex = RegExp(r'^[a-f0-9]{64}$');

    test('1. Repository & SQLite writes commit offline with deterministic SHA-256 client_mutation_id in Main and Beta', () async {
      await seedEnvironment(online: false);

      // A. AppFlavor.main permits offline writes immediately into SQLite + mutation_outbox
      final mainFlags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      expect(mainFlags.enableOfflineMutations, isTrue);
      expect(mainFlags.enableBleMeshSync, isTrue);
      expect(mainFlags.enablePartialPayments, isTrue);

      final tripRepoMain = TripRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: eventBus,
        featureFlags: mainFlags,
        connectivityService: connectivity,
      );
      final expenseRepoMain = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: eventBus,
        featureFlags: mainFlags,
        connectivityService: connectivity,
      );

      expect(tripRepoMain.getCachedTrips().length, equals(1));
      expect(expenseRepoMain.getCachedExpenses(sampleTrip.id).length, equals(1));

      final newExpense = Expense(
        id: 'exp_offline_main_1',
        tripId: sampleTrip.id,
        paidById: 'mem_alice',
        amountInPaise: 50000,
        title: 'Chai Stop',
        category: ExpenseCategory.food,
        splits: const [
          ExpenseSplit(memberId: 'mem_alice', amountInPaise: 25000),
          ExpenseSplit(memberId: 'mem_bob', amountInPaise: 25000),
        ],
        createdAt: now,
        updatedAt: now,
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 20000,
        remainingAmountInPaise: 30000,
        paymentStatus: ExpensePaymentStatus.partiallyPaid,
      );

      await expenseRepoMain.addExpense(newExpense);
      await expenseRepoMain.updateExpense(newExpense.copyWith(title: 'Chai & Bun'));
      await expenseRepoMain.recordPartialPayment(
        tripId: sampleTrip.id,
        expenseId: newExpense.id,
        paidByMemberId: 'mem_bob',
        amountInPaise: 25000,
      );
      await expenseRepoMain.recordSettlement(
        tripId: sampleTrip.id,
        fromMemberId: 'mem_bob',
        toMemberId: 'mem_alice',
        amountInPaise: 50000,
      );

      expect(dbService.getSavedExpenses(sampleTrip.id).length, equals(2));
      expect(storage.getSavedTripSettlements(sampleTrip.id).length, equals(1));
      final mainOutbox = dbService.getOutboxMutations();
      expect(mainOutbox.length, equals(4));
      for (final row in mainOutbox) {
        expect(row['client_mutation_id']?.toString() ?? '', matches(sha256Regex));
      }

      // B. AppFlavor.beta also writes offline seamlessly with deterministic client_mutation_id
      final betaFlags = FeatureFlags(flavor: AppFlavor.beta, storage: storage);
      expect(betaFlags.enableOfflineMutations, isTrue);
      expect(betaFlags.enableBleMeshSync, isTrue);

      final tripRepoBeta = TripRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: eventBus,
        featureFlags: betaFlags,
        connectivityService: connectivity,
      );
      final expenseRepoBeta = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: eventBus,
        featureFlags: betaFlags,
        connectivityService: connectivity,
      );

      await expenseRepoBeta.deleteExpense(tripId: sampleTrip.id, expenseId: newExpense.id);
      expect(dbService.getSavedExpenses(sampleTrip.id).length, equals(1));

      final updatedTrip = await tripRepoBeta.updateLifecycle(
        tripId: sampleTrip.id,
        newLifecycle: TripLifecycle.completed,
      );
      expect(
        updatedTrip.lifecycleState,
        anyOf(TripLifecycle.completed, TripLifecycle.completing),
      );
      expect(outboxRowCount(), equals(6));
    });

    Widget wrapTestApp({
      required Widget home,
      required FeatureFlags flags,
      required AuthViewModel authVm,
      required HomeViewModel homeVm,
      required TripDetailViewModel tripDetailVm,
      required TripRepository tripRepo,
      required ExpenseRepository expenseRepo,
      AddExpenseViewModel? addExpenseVm,
    }) {
      final authService = AuthService(storage: storage, apiClient: apiClient);
      final p2pService = P2PSyncService(storage, syncService);
      final notifService = NotificationService(storage, null);
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<FeatureFlags>.value(value: flags),
          ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
          Provider<LocalStorageService>.value(value: storage),
          Provider<SyncService>.value(value: syncService),
          Provider<ApiClient>.value(value: apiClient),
          Provider<P2PSyncService>.value(value: p2pService),
          Provider<NotificationService>.value(value: notifService),
          Provider<UserRepository>.value(value: UserRepository(authService: authService)),
          Provider<TripRepository>.value(value: tripRepo),
          Provider<ExpenseRepository>.value(value: expenseRepo),
          ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
          ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
          ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
          ChangeNotifierProvider<CurrencyViewModel>(
            create: (_) => CurrencyViewModel(storage: storage),
          ),
          if (addExpenseVm != null)
            ChangeNotifierProvider<AddExpenseViewModel>.value(value: addExpenseVm),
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
          home: home,
        ),
      );
    }

    testWidgets('2. AddExpenseView saves offline with deterministic clientMutationId and shows OfflineModeNoticeDialog once', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await seedEnvironment(online: false);
      final flags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      final authVm = AuthViewModel(userRepo: UserRepository(authService: AuthService(storage: storage, apiClient: apiClient)));
      await authVm.initSession();
      final tripRepo = TripRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
        connectivityService: connectivity,
      );
      final expenseRepo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
        connectivityService: connectivity,
      );
      final homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo, storage: storage);
      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        featureFlags: flags,
        connectivityService: connectivity,
        enablePeriodicHeartbeat: false,
      );
      await tripDetailVm.loadTrip(sampleTrip.id, alice.id);

      final addVm = AddExpenseViewModel(
        expenseRepo: expenseRepo,
        featureFlags: flags,
        connectivityService: connectivity,
      );

      await tester.pumpWidget(
        wrapTestApp(
          home: AddExpenseView(
            tripId: sampleTrip.id,
            initialAmountInPaise: 40000,
            initialTitle: 'Offline Lunch',
          ),
          flags: flags,
          authVm: authVm,
          homeVm: homeVm,
          tripDetailVm: tripDetailVm,
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          addExpenseVm: addVm,
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 3));

      // Verify Save Expense succeeds offline immediately and shows non-blocking OfflineModeNoticeDialog ONCE
      final saveFinder = find.textContaining('Save Expense');
      expect(saveFinder, findsOneWidget);
      await tester.ensureVisible(saveFinder);
      await tester.tap(saveFinder);
      await tester.pumpAndSettle();

      expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsOneWidget);
      expect(find.text(OfflineModeNoticeDialog.defaultMessage), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      expect(dbService.getSavedExpenses(sampleTrip.id).length, equals(2));
      expect(outboxRowCount(), equals(1));
      expect(
        dbService.getOutboxMutations().first['client_mutation_id']?.toString() ?? '',
        matches(sha256Regex),
      );

      // Let floating toast dismiss before tapping Save Expense a second time
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      // Second offline save in the same session (distinct expense) does NOT re-show OfflineModeNoticeDialog
      addVm.setTitle('Evening Chai');
      await tester.pump();
      await tester.tap(saveFinder);
      await tester.pumpAndSettle();
      expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsNothing);
      expect(dbService.getSavedExpenses(sampleTrip.id).length, equals(3));
      expect(outboxRowCount(), equals(2));
    });

    testWidgets('3. SettlementSheet records payment offline with client_mutation_id and shows OfflineModeNoticeDialog', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await seedEnvironment(online: false);
      final flags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      final authVm = AuthViewModel(userRepo: UserRepository(authService: AuthService(storage: storage, apiClient: apiClient)));
      await authVm.initSession();
      final tripRepo = TripRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
        connectivityService: connectivity,
      );
      final expenseRepo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
        connectivityService: connectivity,
      );
      final homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo, storage: storage);
      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        featureFlags: flags,
        connectivityService: connectivity,
        enablePeriodicHeartbeat: false,
      );
      await tripDetailVm.loadTrip(sampleTrip.id, alice.id);

      final summary = BalanceEngine.calculateBalances(
        members: sampleTrip.members,
        expenses: [seededExpense],
        currentUserId: alice.id,
      );

      await tester.pumpWidget(
        wrapTestApp(
          home: Scaffold(
            body: SettlementSheet(
              trip: sampleTrip,
              balanceSummary: summary,
              currentUserId: alice.id,
              paymentService: PaymentService(),
              onRecordTransfer: (fromId, toId, amt, {paymentReference, recipientUpiId, fromName, toName, paymentStatus}) async {
                await tripDetailVm.recordSettlement(
                  fromMemberId: fromId,
                  toMemberId: toId,
                  amountInPaise: amt,
                  currentUserId: alice.id,
                );
              },
            ),
          ),
          flags: flags,
          authVm: authVm,
          homeVm: homeVm,
          tripDetailVm: tripDetailVm,
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
        ),
      );
      await tester.pumpAndSettle();

      final markReceivedFinder = find.text('Mark Received');
      if (markReceivedFinder.evaluate().isEmpty) {
        await tester.scrollUntilVisible(markReceivedFinder, 120, scrollable: find.byType(Scrollable).first);
      }
      await tester.tap(markReceivedFinder.first);
      await tester.pumpAndSettle();

      // Confirm received in dialog using localized CTA label
      final l10n = AppLocalizations(const Locale('en'));
      final confirmBtn = find.text(l10n.settlementYesReceived);
      expect(confirmBtn, findsOneWidget);
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      expect(storage.getSavedTripSettlements(sampleTrip.id).length, equals(1));
      expect(outboxRowCount(), equals(1));
      expect(
        dbService.getOutboxMutations().first['client_mutation_id']?.toString() ?? '',
        matches(sha256Regex),
      );
    });

    testWidgets('4. Solo TripDetailView displays CloudBackupStatusPill with Offline • Saved locally when offline', (tester) async {
      await seedEnvironment(online: false);
      final flags = FeatureFlags(flavor: AppFlavor.main, storage: storage);
      final authVm = AuthViewModel(userRepo: UserRepository(authService: AuthService(storage: storage, apiClient: apiClient)));
      await authVm.initSession();

      // Solo / virtual-only trip shows CloudBackupStatusPill offline status
      final soloTrip = sampleTrip.copyWith(
        members: [sampleTrip.members.first],
      );
      await storage.saveTrips([soloTrip.toJson()]);

      final tripRepo = TripRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
        connectivityService: connectivity,
      );
      final expenseRepo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        featureFlags: flags,
        connectivityService: connectivity,
      );
      final homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo, storage: storage);
      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        featureFlags: flags,
        connectivityService: connectivity,
        enablePeriodicHeartbeat: false,
      );

      await tester.pumpWidget(
        wrapTestApp(
          home: TripDetailView(tripId: soloTrip.id),
          flags: flags,
          authVm: authVm,
          homeVm: homeVm,
          tripDetailVm: tripDetailVm,
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CloudBackupStatusPill), findsOneWidget);
      expect(find.textContaining('Offline • Saved locally'), findsOneWidget);

      tripDetailVm.stopHeartbeat();
    });
  });
}

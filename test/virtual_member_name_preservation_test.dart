import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/payment/payment_service.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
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
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 4, 16, 0);

  group('Virtual Member Display Name Preservation', () {
    test('TripMember.sanitizeDisplayName strips (fast) and refuses to overwrite real names with Member <hex> placeholders', () {
      expect(TripMember.isPlaceholderDisplayName('Member'), isTrue);
      expect(TripMember.isPlaceholderDisplayName('Member a1b2c3'), isTrue);
      expect(TripMember.isPlaceholderDisplayName('Member a1b2c3 (fast)'), isTrue);
      expect(TripMember.isPlaceholderDisplayName('Darpan'), isFalse);

      expect(
        TripMember.sanitizeDisplayName('Darpan (fast)'),
        'Darpan',
      );
      expect(
        TripMember.sanitizeDisplayName('Member a1b2c3 (fast)', fallbackName: 'Darpan'),
        'Darpan',
      );

      final parsed = TripMember.fromJson({
        'id': 'm_darpan',
        'userId': '',
        'displayName': 'Member d1e115 (fast)',
        'originalDisplayName': 'Darpan',
        'isVirtual': true,
      });
      expect(parsed.displayName, 'Darpan');
      expect(parsed.isVirtual, isTrue);
    });

    test('Trip.mergeWith preserves stored real displayName when incoming sync has polluted Member <hex> (fast)', () {
      final localTrip = Trip(
        id: 'trip_merge_name',
        name: 'Goa Trip',
        currencyCode: 'INR',
        creatorId: 'u_neel',
        inviteCode: 'GOA111',
        createdAt: now,
        updatedAt: now,
        members: [
          TripMember(id: 'm_neel', userId: 'u_neel', displayName: 'Neel', role: 'creator', joinedAt: now),
          TripMember(id: 'm_darpan', userId: 'u_darpan', displayName: 'Darpan', role: 'member', joinedAt: now),
        ],
      );

      final pollutedRemote = Trip(
        id: 'trip_merge_name',
        name: 'Goa Trip',
        currencyCode: 'INR',
        creatorId: 'u_neel',
        inviteCode: 'GOA111',
        createdAt: now,
        updatedAt: now,
        members: [
          TripMember(id: 'm_neel', userId: 'u_neel', displayName: 'Neel', role: 'creator', joinedAt: now),
          TripMember(
            id: 'm_darpan',
            userId: '',
            displayName: 'Member d1e115 (fast)',
            status: 'VIRTUAL_CONVERTED',
            isClaimed: false,
            isVirtualMember: true,
            joinedAt: now,
          ),
        ],
      );

      final merged = localTrip.mergeWith(pollutedRemote);
      final darpan = merged.members.firstWhere((m) => m.id == 'm_darpan');
      expect(darpan.displayName, 'Darpan');
    });

    testWidgets(
      'Leave Trip preserves Darpan displayName and TripDetailView renders Darpan + VIRTUAL pill badge',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        late LocalStorageService storage;
        late SyncService syncService;
        late ApiClient apiClient;
        late AuthService authService;
        late UserRepository userRepo;
        late AuthViewModel authVm;
        late TripRepository tripRepo;
        late ExpenseRepository expenseRepo;
        late HomeViewModel homeVm;
        late TripDetailViewModel tripDetailVm;
        final neelUser = GuestUser(
          id: 'u_neel',
          displayName: 'Neel',
          recoveryKey: 'NK11-2222-3333-4444',
          anonymousToken: 'tok_neel',
          createdAt: now,
        );
        final trip = Trip(
          id: 'trip_leave_name',
          name: 'Goa Trip',
          emoji: '🏖️',
          creatorId: 'u_neel',
          currencyCode: 'INR',
          inviteCode: 'GOA222',
          lifecycleState: TripLifecycle.active,
          startedAt: now,
          createdAt: now,
          updatedAt: now,
          members: [
            TripMember(id: 'm_neel', userId: 'u_neel', displayName: 'Neel', role: 'creator', joinedAt: now),
            TripMember(id: 'm_darpan', userId: 'u_darpan', displayName: 'Darpan', role: 'member', joinedAt: now),
          ],
        );

        await tester.runAsync(() async {
          storage = await LocalStorageService.init();
          syncService = SyncService(storage);
          apiClient = ApiClient();
          authService = AuthService(apiClient: apiClient, storage: storage);
          userRepo = UserRepository(authService: authService);
          authVm = AuthViewModel(userRepo: userRepo);

          await storage.saveUser(neelUser.toJson());
          await authVm.initSession();

          tripRepo = TripRepository(storage: storage, syncService: syncService, apiClient: apiClient);
          expenseRepo = ExpenseRepository(storage: storage, syncService: syncService, apiClient: apiClient);
          await storage.saveTrips([trip.toJson()]);

          // Darpan leaves the trip -> converts to VIRTUAL in-place with displayName == 'Darpan'
          final afterLeave = await tripRepo.leaveTrip(tripId: trip.id, currentUserId: 'u_darpan');
          final darpanAfter = afterLeave.members.firstWhere((m) => m.id == 'm_darpan');
          expect(darpanAfter.displayName, 'Darpan');
          expect(darpanAfter.isVirtual, isTrue);

          // Persist updated shared trip on Neel's device before loading TripDetailView as Neel
          await storage.saveTrips([afterLeave.toJson()]);
          tripRepo = TripRepository(storage: storage, syncService: syncService, apiClient: apiClient);

          homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo, storage: storage);
          tripDetailVm = TripDetailViewModel(
            tripRepo: tripRepo,
            expenseRepo: expenseRepo,
            storage: storage,
            enablePeriodicHeartbeat: false,
          );
          await tripDetailVm.loadTrip(trip.id, neelUser.id);
        });
        addTearDown(() {
          tripDetailVm.stopHeartbeat();
          AppConfig.resetFlavorForTesting();
        });

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ApiClient>.value(value: apiClient),
              Provider<SyncService>.value(value: syncService),
              Provider<P2PSyncService>.value(value: P2PSyncService(storage, syncService)),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              Provider<UserRepository>.value(value: userRepo),
              Provider<NotificationService>.value(value: NotificationService(storage)),
              ChangeNotifierProvider<SecurityLockService>.value(value: SecurityLockService(storage)),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
              ChangeNotifierProvider<ThemeViewModel>.value(value: ThemeViewModel(storage: storage)),
              ChangeNotifierProvider(create: (_) => CurrencyViewModel(storage: storage)),
              ChangeNotifierProvider<KithWidgetService>.value(value: KithWidgetService(storage: storage)),
              Provider<PaymentService>(create: (_) => PaymentService()),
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
              home: TripDetailView(tripId: trip.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Darpan'), findsOneWidget);
        expect(find.text('VIRTUAL'), findsOneWidget);
        expect(find.textContaining('(fast)'), findsNothing);
      },
    );
  });
}

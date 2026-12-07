import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/widgets/leave_trip_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 4, 20, 0);

  Trip buildSampleTrip() => Trip(
        id: 'trip_goa_leave',
        name: 'Goa Beach Trip',
        emoji: '🏖️',
        creatorId: 'u_darpan',
        currencyCode: 'INR',
        inviteCode: 'GOA777',
        lifecycleState: TripLifecycle.active,
        startedAt: now,
        createdAt: now,
        updatedAt: now,
        members: [
          TripMember(
            id: 'm_darpan',
            userId: 'u_darpan',
            displayName: 'Darpan',
            role: 'creator',
            joinedAt: now,
          ),
          TripMember(
            id: 'm_neel',
            userId: 'u_neel',
            displayName: 'Neel',
            role: 'member',
            joinedAt: now.add(const Duration(minutes: 2)),
          ),
        ],
      );

  group('Leave Trip & Creator Cartoon Blocker', () {
    test(
      'Non-creator Leave Trip converts member to VIRTUAL with preserved displayName, records left_trip_ids, and enqueues idempotent mutation',
      () async {
        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        final storage = await LocalStorageService.init();
        final syncService = SyncService(storage);
        final apiClient = ApiClient();
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );

        final neel = GuestUser(
          id: 'u_neel',
          displayName: 'Neel',
          recoveryKey: 'NK11-2222-3333-4444',
          anonymousToken: 'tok_neel',
          createdAt: now,
        );
        await storage.saveUser(neel.toJson());
        final trip = buildSampleTrip();
        await storage.saveTrips([trip.toJson()]);

        final convertedTrip = await tripRepo.leaveTrip(
          tripId: trip.id,
          currentUserId: neel.id,
        );

        final neelAfter =
            convertedTrip.members.firstWhere((m) => m.id == 'm_neel');
        expect(neelAfter.isVirtual, isTrue);
        expect(neelAfter.userId, isEmpty);
        expect(neelAfter.displayName, 'Neel');
        expect(neelAfter.status, 'VIRTUAL_CONVERTED');

        // Left trip is excluded from active cached trips and tracked in left_trip_ids
        expect(storage.getLeftTripIds(), contains(trip.id));
        expect(tripRepo.getCachedTrips().any((t) => t.id == trip.id), isFalse);

        // Outbox contains idempotent convertMemberToVirtual / leaveTrip mutation
        final mutations = syncService.getAllMutations();
        expect(
          mutations.any(
            (m) =>
                m.payload['tripId'] == trip.id &&
                m.payload['isLeaveTrip'] == true &&
                (m.clientMutationId?.isNotEmpty ?? false),
          ),
          isTrue,
        );
      },
    );

    test(
      'Trip creator calling TripRepository.leaveTrip throws CreatorCannotLeaveException',
      () async {
        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        final storage = await LocalStorageService.init();
        final syncService = SyncService(storage);
        final apiClient = ApiClient();
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );
        final trip = buildSampleTrip();
        await storage.saveTrips([trip.toJson()]);

        await expectLater(
          () => tripRepo.leaveTrip(
            tripId: trip.id,
            currentUserId: 'u_darpan',
          ),
          throwsA(isA<CreatorCannotLeaveException>()),
        );
        // Creator trip remains intact
        expect(tripRepo.getCachedTrips().any((t) => t.id == trip.id), isTrue);
      },
    );

    testWidgets(
      'Non-creator tapping Leave Trip in LeaveTripSheet exits trip cleanly and updates HomeViewModel',
      (tester) async {
        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        late LocalStorageService storage;
        late SyncService syncService;
        late ApiClient apiClient;
        late TripRepository tripRepo;
        late ExpenseRepository expenseRepo;
        late HomeViewModel homeVm;
        final trip = buildSampleTrip();

        await tester.runAsync(() async {
          storage = await LocalStorageService.init();
          syncService = SyncService(storage);
          apiClient = ApiClient();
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
          await storage.saveTrips([trip.toJson()]);
          homeVm = HomeViewModel(
            tripRepo: tripRepo,
            expenseRepo: expenseRepo,
            storage: storage,
          );
          await homeVm.loadTrips('u_neel');
        });
        addTearDown(AppConfig.resetFlavorForTesting);

        bool leftCallbackFired = false;

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<TripRepository>.value(value: tripRepo),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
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
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => LeaveTripSheet.show(
                        ctx,
                        trip: trip,
                        currentUserId: 'u_neel',
                        onLeftTrip: () => leftCallbackFired = true,
                      ),
                      child: const Text('Open Leave'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Leave'));
        await tester.pumpAndSettle();

        expect(find.text('Leave Goa Beach Trip?'), findsOneWidget);
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('confirm_leave_trip_btn')));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();

        expect(leftCallbackFired, isTrue);
        expect(storage.getLeftTripIds(userId: 'u_neel'), contains(trip.id));
        expect(homeVm.trips.any((t) => t.id == trip.id), isFalse);
      },
    );

    testWidgets(
      'Trip creator tapping Leave Trip is blocked and sees animated cartoon with "Uff! You can\'t leave as you are the creator"',
      (tester) async {
        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        late LocalStorageService storage;
        late SyncService syncService;
        late ApiClient apiClient;
        late TripRepository tripRepo;
        final trip = buildSampleTrip();

        await tester.runAsync(() async {
          storage = await LocalStorageService.init();
          syncService = SyncService(storage);
          apiClient = ApiClient();
          tripRepo = TripRepository(
            storage: storage,
            syncService: syncService,
            apiClient: apiClient,
          );
          await storage.saveTrips([trip.toJson()]);
        });
        addTearDown(AppConfig.resetFlavorForTesting);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<TripRepository>.value(value: tripRepo),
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
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => LeaveTripSheet.show(
                        ctx,
                        trip: trip,
                        currentUserId: 'u_darpan',
                      ),
                      child: const Text('Creator Leave'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Creator Leave'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(
          find.byKey(const ValueKey('creator_cannot_leave_sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('creator_cannot_leave_cartoon')),
          findsOneWidget,
        );
        expect(
          find.text("Uff! You can't leave as you are the creator"),
          findsOneWidget,
        );
        expect(find.text('Got it, Captain'), findsOneWidget);

        // Dismiss via CTA button
        await tester.tap(find.byKey(const ValueKey('creator_cannot_leave_cta')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          find.byKey(const ValueKey('creator_cannot_leave_sheet')),
          findsNothing,
        );
        // Creator's trip remains untouched
        expect(tripRepo.getCachedTrips().any((t) => t.id == trip.id), isTrue);
      },
    );
  });
}

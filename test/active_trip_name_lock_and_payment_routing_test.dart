import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/network/api_exceptions.dart';
import 'package:kith_app/core/payment/payment_models.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/views/profile/nirniq_profile_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_payments_tab.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopApiClient extends ApiClient {
  @override
  Future<dynamic> patch(String path, {dynamic body, bool retry = true}) async {
    return {'data': body};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 6, 11, 0);

  Trip buildTrip({required TripLifecycle lifecycle, String memberName = 'Rishi'}) {
    return Trip(
      id: 'trip_lock_1',
      name: 'Coorg Trip',
      emoji: '🌿',
      creatorId: 'u_darpan',
      currencyCode: 'INR',
      inviteCode: 'COORG1',
      lifecycleState: lifecycle,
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
          id: 'm_rishi',
          userId: 'u_rishi',
          displayName: memberName,
          role: 'member',
          joinedAt: now.add(const Duration(minutes: 1)),
        ),
      ],
    );
  }

  group('Active-Trip Profile Name Lock & Immutable ID Payment Routing', () {
    test(
      '1. AuthService locks displayName during active trips (409), unlocks after completion, and propagates name to trip_members without altering IDs',
      () async {
        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        final storage = await LocalStorageService.init();
        final authService = AuthService(
          apiClient: _NoopApiClient(),
          storage: storage,
        );

        final rishi = GuestUser(
          id: 'u_rishi',
          displayName: 'Rishi',
          recoveryKey: 'RK11-2222-3333-4444',
          anonymousToken: 'tok_rishi',
          createdAt: now,
        );
        await storage.saveUser(rishi.toJson());
        await storage.saveTrips([
          buildTrip(lifecycle: TripLifecycle.active).toJson(),
        ]);

        expect(authService.hasActiveTripsForUser(rishi.id), isTrue);

        // Changing displayName while in an active trip throws 409 ACTIVE_TRIP_NAME_LOCKED
        await expectLater(
          () => authService.updateUserProfile(displayName: 'Neil'),
          throwsA(
            isA<ApiException>().having(
              (e) => e.code,
              'code',
              'ACTIVE_TRIP_NAME_LOCKED',
            ),
          ),
        );

        // Once all trips are completed, displayName unlocks and propagates cleanly
        await storage.saveTrips([
          buildTrip(lifecycle: TripLifecycle.completed).toJson(),
        ]);
        expect(authService.hasActiveTripsForUser(rishi.id), isFalse);

        final updated = await authService.updateUserProfile(displayName: 'Neil');
        expect(updated.displayName, 'Neil');
        expect(updated.id, 'u_rishi');

        final savedTrip = Trip.fromJson(storage.getSavedTrips().first);
        final member = savedTrip.members.firstWhere((m) => m.id == 'm_rishi');
        expect(member.userId, 'u_rishi');
        expect(member.displayName, 'Neil');
      },
    );

    testWidgets(
      '2. NirniqProfileView locks Display Name with inline banner during active trip and unlocks when completed',
      (tester) async {
        AppConfig.setFlavor(AppFlavor.main);
        final storage = await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          final s = await LocalStorageService.init();
          await s.saveUser(
            GuestUser(
              id: 'u_rishi',
              displayName: 'Rishi',
              recoveryKey: 'RK11-2222-3333-4444',
              anonymousToken: 'tok_rishi',
              createdAt: now,
            ).toJson(),
          );
          await s.saveTrips([
            buildTrip(lifecycle: TripLifecycle.active).toJson(),
          ]);
          return s;
        });
        if (storage == null) fail('storage init failed');

        final authService = AuthService(
          apiClient: _NoopApiClient(),
          storage: storage,
        );
        final authVm = AuthViewModel(
          userRepo: UserRepository(authService: authService),
        );
        await tester.runAsync(() => authVm.initSession());

        Future<void> pumpProfile(Key viewKey) async {
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                Provider<LocalStorageService>.value(value: storage),
                ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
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
                home: NirniqProfileView(key: viewKey),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
        }

        // Active trip -> lock banner is visible and Display Name TextFormField is disabled
        await pumpProfile(const ValueKey('profile_active'));
        expect(
          find.byKey(const ValueKey('active_trip_name_lock_banner')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Name locked during active trips — Complete or leave your active trip(s) to change your display name.',
          ),
          findsOneWidget,
        );

        // Mark trip completed -> lock banner disappears
        await tester.runAsync(() async {
          await storage.saveTrips([
            buildTrip(lifecycle: TripLifecycle.completed).toJson(),
          ]);
        });
        await pumpProfile(const ValueKey('profile_completed'));
        expect(
          find.byKey(const ValueKey('active_trip_name_lock_banner')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '3. TripPaymentsTab routes ₹3,500 incoming confirmation strictly by userId/memberId even after Rishi renames to Neil',
      (tester) async {
        AppConfig.setFlavor(AppFlavor.main);
        final tripAfterRename = buildTrip(
          lifecycle: TripLifecycle.active,
          memberName: 'Neil',
        );

        final settlement = SettlementTransaction(
          id: 'stl_3500',
          fromMemberId: 'm_rishi',
          toMemberId: 'm_darpan',
          payerName: 'Rishi', // stale name from before rename
          recipientName: 'Darpan',
          amountInPaise: 350000,
          status: PaymentStatus.markedPaid,
          markedPaidAt: now,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: SingleChildScrollView(
                child: TripPaymentsTab(
                  trip: tripAfterRename,
                  currentUserId: 'u_darpan',
                  simplifiedSettlements: const [],
                  inFlightSettlements: [settlement],
                  onPayViaUpi: (_) async {},
                  onMarkPaid: (_, _) async {},
                  onConfirmReceived: (_) async {},
                  onMarkNotReceived: (_) async {},
                  onSubmitProof: (_, _) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Verify Incoming Payments'), findsOneWidget);
        expect(find.text('Neil paid you'), findsOneWidget);
        expect(find.byKey(const ValueKey('received_btn_stl_3500')), findsOneWidget);
        expect(find.byKey(const ValueKey('not_received_btn_stl_3500')), findsOneWidget);
      },
    );
  });
}

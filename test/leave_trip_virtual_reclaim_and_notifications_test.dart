import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/models/trip_preview.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/views/trip/widgets/join_preview_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockApiClient extends ApiClient {
  final Map<String, dynamic>? joinResponse;
  final List<Map<String, dynamic>> serverNotifications;

  _MockApiClient({
    this.joinResponse,
    this.serverNotifications = const [],
  });

  @override
  Future<dynamic> get(
    String path, {
    Map<String, dynamic>? queryParams,
  }) async {
    if (path == '/notifications') {
      return {'data': serverNotifications};
    }
    return null;
  }

  @override
  Future<dynamic> post(
    String path, {
    dynamic body,
    bool retry = true,
  }) async {
    if (path == '/trips/join' && joinResponse != null) {
      return joinResponse;
    }
    return {'left': true, 'convertedToVirtual': true};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 6, 10, 0);

  group('Leave Trip -> Virtual Preservation -> Zero Notif -> Join as Nil Claim Flow', () {
    test(
      '1. Nil leaves trip -> displayName stays "Nil" (not Member E146), left_trip_ids blocks new expense notifications, and re-joining clears left_trip_ids',
      () async {
        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        final storage = await LocalStorageService.init();

        final nilUser = GuestUser(
          id: 'u_nil',
          displayName: 'Nil',
          recoveryKey: 'NK11-2222-3333-4444',
          anonymousToken: 'tok_nil',
          createdAt: now,
        );
        await storage.saveUser(nilUser.toJson());

        final trip = Trip(
          id: 'trip_goa_nil',
          name: 'Goa Beach Trip',
          emoji: '🏖️',
          creatorId: 'u_darpan',
          currencyCode: 'INR',
          inviteCode: 'D3AXVX',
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
              id: 'm_nil',
              userId: 'u_nil',
              displayName: 'Nil',
              role: 'member',
              joinedAt: now.add(const Duration(minutes: 1)),
            ),
          ],
        );
        await storage.saveTrips([trip.toJson()]);

        final reclaimedTripJson = trip
            .copyWith(
              members: [
                trip.members.first,
                trip.members[1].copyWith(
                  userId: 'u_nil',
                  displayName: 'Nil',
                  status: 'claimed',
                  isClaimed: true,
                  isVirtualMember: false,
                ),
              ],
            )
            .toJson();

        final mockApi = _MockApiClient(
          joinResponse: reclaimedTripJson,
          serverNotifications: [
            {
              'id': 'notif_after_leave',
              'type': 'EXPENSE_CREATED',
              'title': 'New expense added',
              'body': 'Darpan added ₹400 to Goa Beach Trip.',
              'tripId': trip.id,
              'createdAt': now.add(const Duration(minutes: 5)).toIso8601String(),
            },
          ],
        );

        final syncService = SyncService(storage);
        final tripRepo = TripRepository(
          storage: storage,
          apiClient: mockApi,
          syncService: syncService,
        );
        final notifService = NotificationService(storage);

        // Nil leaves the trip
        final convertedTrip = await tripRepo.leaveTrip(
          tripId: trip.id,
          currentUserId: nilUser.id,
        );
        final convertedNil =
            convertedTrip.members.firstWhere((m) => m.id == 'm_nil');
        expect(convertedNil.displayName, 'Nil');
        expect(convertedNil.isVirtual, isTrue);
        expect(convertedNil.isClaimed, isFalse);
        expect(convertedNil.isUnclaimed, isTrue);
        expect(convertedNil.userId, isEmpty);
        expect(storage.getLeftTripIds(userId: nilUser.id), contains(trip.id));
        expect(tripRepo.getCachedTrips().any((t) => t.id == trip.id), isFalse);

        // Host adds an expense after Nil left -> client NotificationService discards it
        await notifService.addNotification(
          title: 'New expense added',
          description: 'Darpan added ₹400 to Goa Beach Trip.',
          type: NotificationType.expense,
          tripId: trip.id,
          idempotencyKey: 'exp_after_leave_1',
        );
        await notifService.syncServerNotifications(mockApi);
        expect(
          notifService.getNotifications().where((n) => n.tripId == trip.id),
          isEmpty,
        );

        // Nil re-joins claiming "m_nil" -> left_trip_ids cleared and trip restored
        final rejoinedTrip = await tripRepo.joinTrip(
          inviteCodeOrId: trip.inviteCode,
          user: nilUser,
          claimMemberId: 'm_nil',
        );
        expect(rejoinedTrip.id, trip.id);
        expect(
          storage.getLeftTripIds(userId: nilUser.id),
          isNot(contains(trip.id)),
        );
        expect(tripRepo.getCachedTrips().any((t) => t.id == trip.id), isTrue);
      },
    );

    testWidgets(
      '2. JoinPreviewSheet displays "Join as Nil" in CLAIM YOUR SPOT above "Join as New Member" and passes claimMemberId on tap',
      (tester) async {
        AppConfig.setFlavor(AppFlavor.main);
        SharedPreferences.setMockInitialValues({});
        final storage = await tester.runAsync(() async {
          final s = await LocalStorageService.init();
          await s.saveUser(
            GuestUser(
              id: 'u_nil',
              displayName: 'Nil',
              recoveryKey: 'NK11-2222-3333-4444',
              anonymousToken: 'tok_nil',
              createdAt: now,
            ).toJson(),
          );
          return s;
        });
        if (storage == null) fail('LocalStorageService.init returned null');

        // Verify TripMember.fromJson preserves "Nil" and marks VIRTUAL_CONVERTED as unclaimed
        final departedNil = TripMember.fromJson({
          'id': 'm_nil',
          'userId': null,
          'displayName': 'Nil',
          'status': 'VIRTUAL_CONVERTED',
          'isClaimed': false,
          'isVirtual': true,
          'joinedAt': now.toIso8601String(),
        });
        expect(departedNil.displayName, 'Nil');
        expect(departedNil.isUnclaimed, isTrue);

        const preview = TripPreview(
          tripId: 'trip_goa_nil',
          name: 'Goa Beach Trip',
          emoji: '🏖️',
          coverGradientIndex: 0,
          currencyCode: 'INR',
          creatorName: 'Darpan',
          memberCount: 7,
          lifecycleState: 'active',
          inviteCode: 'D3AXVX',
          unclaimedMembers: [
            UnclaimedMemberPreview(id: 'm_yash', displayName: 'Yash'),
            UnclaimedMemberPreview(id: 'm_karan', displayName: 'Karan'),
            UnclaimedMemberPreview(id: 'm_nil', displayName: 'Nil'),
          ],
        );

        String? claimedMemberId;

        await tester.pumpWidget(
          Provider<LocalStorageService>.value(
            value: storage,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: const [Locale('en')],
              home: Scaffold(
                body: SingleChildScrollView(
                  child: JoinPreviewSheet(
                    preview: preview,
                    isJoining: false,
                    onConfirmJoin: ({claimMemberId, claimToken}) async {
                      claimedMemberId = claimMemberId;
                    },
                    onCancel: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('CLAIM YOUR SPOT'), findsOneWidget);
        expect(find.text('Claim your spot: Join as Nil'), findsOneWidget);
        expect(find.text('Join as Yash'), findsOneWidget);
        expect(find.text('Join as Karan'), findsOneWidget);
        expect(find.text('Join as New Member'), findsOneWidget);

        await tester.tap(find.text('Claim your spot: Join as Nil'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(claimedMemberId, 'm_nil');
      },
    );
  });
}

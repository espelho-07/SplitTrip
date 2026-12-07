import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/join_trip_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_preview_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> buildJoinedTripJson(String userId) {
    final now = DateTime.utc(2026, 11, 30, 1, 0).toIso8601String();
    return {
      'id': 'trip_invite_1',
      'name': 'Goa Invite Trip',
      'creatorId': 'usr_host',
      'inviteCode': 'GOA999',
      'currencyCode': 'INR',
      'tripMode': 'split_only',
      'lifecycleState': 'active',
      'createdAt': now,
      'updatedAt': now,
      'members': [
        {
          'id': 'mbr_host',
          'userId': 'usr_host',
          'displayName': 'Host',
          'role': 'creator',
          'isVirtualMember': false,
          'isClaimed': true,
          'status': 'joined',
          'joinedAt': now,
        },
        {
          'id': 'mbr_neel',
          'userId': userId,
          'displayName': 'Neel',
          'role': 'member',
          'isVirtualMember': false,
          'isClaimed': true,
          'status': 'claimed',
          'joinedAt': now,
        },
      ],
    };
  }

  Map<String, dynamic> buildPreviewResponseJson() {
    return {
      'data': {
        'tripId': 'trip_invite_1',
        'name': 'Goa Invite Trip',
        'inviteCode': 'GOA999',
        'creatorName': 'Host',
        'currencyCode': 'INR',
        'memberCount': 2,
        'lifecycleState': 'active',
        'unclaimedMembers': [
          {
            'id': 'mbr_neel',
            'displayName': 'Neel',
          },
        ],
      },
    };
  }

  group('Trip Join Session Recovery Regression Tests', () {
    test(
      'joinTrip auto-recovers expired session token on 401 and completes Join as Neel seamlessly',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);

        final neelUser = GuestUser(
          id: 'usr_neel_old',
          kithId: 'KITH-NEEL-0001',
          displayName: 'Neel',
          recoveryKey: 'KITH-NEEL-1234',
          anonymousToken: 'expired_tok_after_update',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(neelUser.toJson());

        int joinCalls = 0;
        int recoverCalls = 0;

        final mockClient = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/auth/refresh') || path.endsWith('/auth/recover')) {
            recoverCalls++;
            return http.Response(
              jsonEncode({
                'data': {
                  'user': {
                    ...neelUser.toJson(),
                    'anonymousToken': 'fresh_tok_after_update',
                  },
                  'token': 'fresh_tok_after_update',
                },
              }),
              200,
            );
          }
          if (path.endsWith('/auth/sync-guest')) {
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }
          if (path.endsWith('/trips/join')) {
            joinCalls++;
            final auth = request.headers['Authorization'] ?? '';
            if (auth == 'Bearer fresh_tok_after_update') {
              return http.Response(
                jsonEncode({'data': buildJoinedTripJson(neelUser.id)}),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'UNAUTHORIZED',
                  'message': 'Session expired or invalid. Please sign in again.',
                },
              }),
              401,
            );
          }
          return http.Response('{}', 200);
        });

        final apiClient = ApiClient(httpClient: mockClient);
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final syncService = SyncService(storage);
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
          authService: authService,
        );

        final joined = await tripRepo.joinTrip(
          inviteCodeOrId: 'GOA999',
          user: neelUser,
          claimMemberId: 'mbr_neel',
        );

        expect(recoverCalls, 1);
        expect(joinCalls, 2);
        expect(joined.id, 'trip_invite_1');
        expect(
          joined.members.any((m) => m.id == 'mbr_neel' && m.userId == neelUser.id && !m.isVirtual),
          isTrue,
        );

        authService.dispose();
        syncService.dispose();
        db.dispose();
      },
    );

    testWidgets(
      'TripPreviewView opens Quick Sign-In / Recover Kith ID modal when silent recovery cannot refresh and auto-joins after recovery',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await tester.runAsync(() => LocalStorageService.init(dbService: db)) ??
            await LocalStorageService.init(dbService: db);

        final neelUser = GuestUser(
          id: 'usr_neel_widget',
          kithId: 'KITH-NEEL-0002',
          displayName: 'Neel',
          recoveryKey: 'KITH-NEEL-5678',
          anonymousToken: 'expired_tok_widget',
          createdAt: DateTime.now(),
        );
        await tester.runAsync(() => storage.saveUser(neelUser.toJson()));

        bool allowRecover = false;
        int joinCalls = 0;

        final mockClient = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/trips/preview')) {
            return http.Response(jsonEncode(buildPreviewResponseJson()), 200);
          }
          if (path.endsWith('/auth/refresh') || path.endsWith('/auth/recover')) {
            if (!allowRecover) {
              return http.Response(
                jsonEncode({'error': {'message': 'Invalid session'}}),
                401,
              );
            }
            return http.Response(
              jsonEncode({
                'data': {
                  'user': {
                    ...neelUser.toJson(),
                    'anonymousToken': 'recovered_tok_widget',
                  },
                  'token': 'recovered_tok_widget',
                },
              }),
              200,
            );
          }
          if (path.endsWith('/auth/sync-guest')) {
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }
          if (path.endsWith('/trips/join')) {
            joinCalls++;
            final auth = request.headers['Authorization'] ?? '';
            if (auth == 'Bearer recovered_tok_widget') {
              return http.Response(
                jsonEncode({'data': buildJoinedTripJson(neelUser.id)}),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'UNAUTHORIZED',
                  'message': 'Session expired or invalid. Please sign in again.',
                },
              }),
              401,
            );
          }
          return http.Response('{}', 200);
        });

        final apiClient = ApiClient(httpClient: mockClient);
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final userRepo = UserRepository(authService: authService);
        final syncService = SyncService(storage);
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
          authService: authService,
        );

        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );

        final authVm = AuthViewModel(userRepo: userRepo);
        await tester.runAsync(() => authVm.initSession());
        final homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo);
        final joinVm = JoinTripViewModel(tripRepo: tripRepo);

        String? navigatedLocation;
        final router = GoRouter(
          initialLocation: '/preview/GOA999',
          routes: [
            GoRoute(
              path: '/preview/:code',
              builder: (_, state) => TripPreviewView(code: state.pathParameters['code']),
            ),
            GoRoute(
              path: '/trip/:id',
              builder: (_, state) {
                navigatedLocation = '/trip/${state.pathParameters['id']}';
                return Scaffold(body: Text('Joined ${state.pathParameters['id']}'));
              },
            ),
          ],
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<JoinTripViewModel>.value(value: joinVm),
            ],
            child: MaterialApp.router(
              theme: ThemeData.light(),
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: const [Locale('en')],
              routerConfig: router,
            ),
          ),
        );
        for (int i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        }
        final joinAsNeel = find.textContaining('Join as Neel');
        await tester.ensureVisible(joinAsNeel);
        await tester.tap(joinAsNeel);
        for (int i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        }
        expect(find.text('Quick Sign-In / Recover Kith ID'), findsOneWidget);

        // User enters their recovery key -> recovers session -> auto-completes Join as Neel!
        allowRecover = true;
        final keyField = find.byKey(const Key('quick_recover_key_field'));
        await tester.ensureVisible(keyField);
        await tester.enterText(keyField, 'KITH-NEEL-5678');
        await tester.pump();
        expect(tester.widget<TextField>(keyField).controller?.text, 'KITH-NEEL-5678');
        final submitBtn = find.byKey(const Key('quick_recover_submit_button'));
        await tester.ensureVisible(submitBtn);
        expect(tester.widget<ElevatedButton>(submitBtn).onPressed, isNotNull);
        await tester.tap(submitBtn, warnIfMissed: true);
        for (int i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        }
        for (int i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          find.text('Quick Sign-In / Recover Kith ID'),
          findsNothing,
          reason: 'Modal should have closed; joinError=${joinVm.errorMessage}',
        );
        expect(
          authVm.currentUser?.anonymousToken,
          'recovered_tok_widget',
          reason: 'authError=${authVm.errorMessage}, joinError=${joinVm.errorMessage}',
        );
        expect(navigatedLocation, '/trip/trip_invite_1');
        expect(find.text('Joined trip_invite_1'), findsOneWidget);
        expect(joinCalls, greaterThanOrEqualTo(2));

        await tester.pumpWidget(const SizedBox.shrink());
        authVm.dispose();
        homeVm.dispose();
        joinVm.dispose();
        authService.dispose();
        syncService.dispose();
        db.dispose();
      },
    );

    test(
      'Expired JWT + valid stored kithId recovery secret silently refreshes token on startup/sync without showing expired session banner',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);

        final user = GuestUser(
          id: 'usr_goa_sync',
          kithId: 'KITH-GOA-0001',
          displayName: 'Darpan',
          recoveryKey: 'KITH-GOA-9999',
          anonymousToken: 'expired_jwt_token',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(user.toJson());

        int recoverCalls = 0;
        int createTripCalls = 0;

        final mockClient = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/auth/refresh') || path.endsWith('/auth/recover')) {
            recoverCalls++;
            return http.Response(
              jsonEncode({
                'data': {
                  'user': {
                    ...user.toJson(),
                    'anonymousToken': 'fresh_jwt_token',
                  },
                  'token': 'fresh_jwt_token',
                },
              }),
              200,
            );
          }
          if (path.endsWith('/auth/sync-guest')) {
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }
          if (path.endsWith('/trips')) {
            createTripCalls++;
            final auth = request.headers['Authorization'] ?? '';
            if (auth == 'Bearer fresh_jwt_token') {
              return http.Response(
                jsonEncode({
                  'data': {
                    'id': 'trip_goa_sync_1',
                    'name': 'Goa Beach Trip',
                    'emoji': '🌴',
                    'creatorId': user.id,
                    'inviteCode': 'GOA123',
                    'members': [],
                  },
                }),
                201,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'UNAUTHORIZED',
                  'message': 'Session expired or invalid.',
                },
              }),
              401,
            );
          }
          return http.Response('{}', 200);
        });

        final apiClient = ApiClient(httpClient: mockClient);
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final syncService = SyncService(storage);

        await syncService.enqueueMutation(
          MutationType.createTrip,
          {
            'id': 'trip_goa_sync_1',
            'name': 'Goa Beach Trip',
            'emoji': '🌴',
            'creatorId': user.id,
            'inviteCode': 'GOA123',
          },
        );

        syncService.handleConnectivityChange(true);
        syncService.attachAuthService(authService, apiClient: apiClient);
        await syncService.flushOutbox(apiClient: apiClient);

        expect(recoverCalls, greaterThanOrEqualTo(1));
        expect(createTripCalls, 1);
        expect(apiClient.authToken, 'fresh_jwt_token');
        expect(syncService.isSessionExpired, isFalse);
        expect(syncService.isAuthPaused, isFalse);
        expect(syncService.currentStatus, isNot(SyncStatus.error));
        expect(
          syncService.pendingCount,
          0,
          reason: syncService
              .getAllMutations()
              .map((m) => '${m.type}:${m.outboxStatus}:${m.syncState}:${m.lastError}')
              .join(', '),
        );

        authService.dispose();
        syncService.dispose();
        db.dispose();
      },
    );
  });
}

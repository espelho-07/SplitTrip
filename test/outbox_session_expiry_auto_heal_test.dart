import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/views/cloud/cloud_sync_sheet.dart';
import 'package:kith_app/presentation/widgets/progress/global_sync_status_bar.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _buildExpiredJwtToken() {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}')).replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode('{"sub":"usr_heal_1","exp":1700000000}'))
      .replaceAll('=', '');
  return '$header.$payload.sig_expired';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('Outbox Session Expiry Auto-Heal & Kith ID Recovery UI', () {
    testWidgets(
      '1. 2 pending changes queued under expired token silently renew via kithId, drain to 0, use dynamic Bearer token, and clear warning banner in CloudSyncSheet',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);
        final expiredJwt = _buildExpiredJwtToken();

        final user = GuestUser(
          id: 'usr_heal_1',
          kithId: 'KITH-HEAL-0001',
          displayName: 'Darpan',
          recoveryKey: 'KITH-HEAL-9999',
          anonymousToken: expiredJwt,
          createdAt: DateTime.now(),
        );
        await storage.saveUser(user.toJson());

        int refreshCalls = 0;
        final List<String> mutationAuthHeaders = [];
        final List<Map<String, dynamic>> sentMutationBodies = [];

        final mockHttp = MockClient((request) async {
          final path = request.url.path;
          final authHeader = request.headers['Authorization'] ?? '';

          if (path.endsWith('/health')) {
            return http.Response(jsonEncode({'status': 'ok'}), 200);
          }
          if (path.endsWith('/auth/sync-guest')) {
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }
          if (path.endsWith('/auth/refresh')) {
            refreshCalls++;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['kithId'], 'KITH-HEAL-0001');
            expect(body['recoveryKey'], 'KITH-HEAL-9999');
            return http.Response(
              jsonEncode({
                'data': {
                  'user': {
                    ...user.toJson(),
                    'anonymousToken': 'fresh_token_from_kith_refresh',
                  },
                  'token': 'fresh_token_from_kith_refresh',
                },
              }),
              200,
            );
          }

          if (request.method == 'POST' &&
              (path.endsWith('/trips') || path.contains('/expenses'))) {
            mutationAuthHeaders.add(authHeader);
            if (authHeader != 'Bearer fresh_token_from_kith_refresh') {
              return http.Response(
                jsonEncode({
                  'error': {'code': 'UNAUTHORIZED', 'message': 'Token expired'}
                }),
                401,
              );
            }
            if (request.body.isNotEmpty) {
              sentMutationBodies.add(
                Map<String, dynamic>.from(jsonDecode(request.body) as Map),
              );
            }
            return http.Response(jsonEncode({'data': {'ok': true}}), 201);
          }

          if (path.contains('/trips/trip_heal_1')) {
            return http.Response(
              jsonEncode({
                'trip': {'id': 'trip_heal_1', 'name': 'Goa Heal', 'members': []},
                'expenses': [],
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final syncService = SyncService(storage);
        syncService.attachAuthService(authService, apiClient: apiClient);
        final connectivity = ConnectivityService(
          apiClient: apiClient,
          syncService: syncService,
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        syncService.attachConnectivityService(connectivity, apiClient: apiClient);
        final authVm = AuthViewModel(
          userRepo: UserRepository(authService: authService),
        );

        // Seed 2 pending mutations while offline, including stale token fields
        await syncService.enqueueMutation(
          MutationType.createTrip,
          {
            'id': 'trip_heal_1',
            'name': 'Goa Heal',
            'creatorId': user.id,
            'token': 'stale_cached_outbox_token',
            'anonymousToken': 'stale_cached_outbox_token',
          },
          userId: user.id,
        );
        await syncService.enqueueMutation(
          MutationType.addExpense,
          {
            'id': 'exp_heal_1',
            'tripId': 'trip_heal_1',
            'title': 'Dinner',
            'amountInPaise': 120000,
            'paidById': 'mbr_1',
            'token': 'stale_cached_outbox_token',
            'splits': const [
              {'memberId': 'mbr_1', 'amountInPaise': 120000},
            ],
          },
          userId: user.id,
        );

        expect(syncService.pendingCount, 2);

        // Simulate expired session state prior to coming back online & opening CloudSyncSheet
        syncService.pauseForAuth();
        connectivity.setOnlineForTesting(true);
        expect(SyncService.isJwtTokenExpired(expiredJwt), isTrue);

        // Force flushOutbox / syncNow cleanly via CloudSyncSheet autoSyncOnOpen
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
              Provider<SyncService>.value(value: syncService),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    GlobalSyncStatusBar(),
                    Expanded(child: CloudSyncSheet(autoSyncOnOpen: true)),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pumpAndSettle();

        expect(refreshCalls, 1, reason: 'Expired token auto-heals via single /auth/refresh');
        expect(mutationAuthHeaders.length, 2);
        expect(
          mutationAuthHeaders,
          everyElement('Bearer fresh_token_from_kith_refresh'),
          reason: 'Dynamic fresh Authorization Bearer header must be attached to every outbox call',
        );
        for (final sentBody in sentMutationBodies) {
          expect(sentBody.containsKey('token'), isFalse);
          expect(sentBody.containsKey('anonymousToken'), isFalse);
        }

        expect(syncService.pendingCount, 0);
        expect(syncService.isSessionExpired, isFalse);
        expect(syncService.isAuthPaused, isFalse);
        expect(syncService.requiresManualAuthRecovery, isFalse);
        expect(syncService.lastErrorMessage, isNull);

        expect(find.text('0 pending changes'), findsOneWidget);
        expect(find.byKey(const ValueKey('cloud_sync_auth_recovery_card')), findsNothing);
        expect(find.byKey(const ValueKey('global_auth_recovery_banner')), findsNothing);

        authService.dispose();
        connectivity.dispose();
        syncService.dispose();
        db.dispose();
      },
    );

    testWidgets(
      '2. Genuine 404 deleted/missing account preserves pending queue and surfaces Sign In / Restore with Kith ID CTA routing to /onboarding',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);

        final user = GuestUser(
          id: 'usr_404_missing',
          kithId: 'KITH-MISS-0404',
          displayName: 'Darpan',
          recoveryKey: 'KITH-MISS-4040',
          anonymousToken: _buildExpiredJwtToken(),
          createdAt: DateTime.now(),
        );
        await storage.saveUser(user.toJson());

        final mockHttp = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/health')) {
            return http.Response(jsonEncode({'status': 'ok'}), 200);
          }
          if (path.endsWith('/auth/sync-guest')) {
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }
          if (path.endsWith('/auth/refresh') || path.endsWith('/auth/recover')) {
            return http.Response(
              jsonEncode({'error': {'code': 'NOT_FOUND', 'message': 'Account not found'}}),
              404,
            );
          }
          return http.Response(
            jsonEncode({'error': {'code': 'UNAUTHORIZED', 'message': 'Session expired'}}),
            401,
          );
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final syncService = SyncService(storage);
        syncService.attachAuthService(authService, apiClient: apiClient);
        final connectivity = ConnectivityService(
          apiClient: apiClient,
          syncService: syncService,
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        syncService.attachConnectivityService(connectivity, apiClient: apiClient);
        final authVm = AuthViewModel(
          userRepo: UserRepository(authService: authService),
        );

        await syncService.enqueueMutation(
          MutationType.createTrip,
          {'id': 'trip_404_1', 'name': 'Lost Trip', 'creatorId': user.id},
          userId: user.id,
        );
        await syncService.enqueueMutation(
          MutationType.addExpense,
          {
            'id': 'exp_404_1',
            'tripId': 'trip_404_1',
            'title': 'Train',
            'amountInPaise': 50000,
            'paidById': 'mbr_1',
            'splits': const [
              {'memberId': 'mbr_1', 'amountInPaise': 50000},
            ],
          },
          userId: user.id,
        );

        connectivity.setOnlineForTesting(true);
        await tester.runAsync(() async {
          await syncService.flushOutbox(apiClient: apiClient, force: true);
        });

        expect(syncService.pendingCount, 2, reason: 'Pending changes must not be discarded on 404 auth failure');
        expect(syncService.isSessionExpired, isTrue);
        expect(syncService.requiresManualAuthRecovery, isTrue);

        final router = GoRouter(
          initialLocation: '/sync-test',
          routes: [
            GoRoute(
              path: '/sync-test',
              builder: (_, _) => const Scaffold(
                body: Column(
                  children: [
                    GlobalSyncStatusBar(),
                    Expanded(child: CloudSyncSheet(autoSyncOnOpen: false)),
                  ],
                ),
              ),
            ),
            GoRoute(
              path: '/onboarding',
              builder: (_, _) => const Scaffold(
                body: Center(child: Text('Sign In Recovery Screen')),
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
              Provider<SyncService>.value(value: syncService),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('global_auth_recovery_banner')), findsOneWidget);
        expect(find.byKey(const ValueKey('cloud_sync_auth_recovery_card')), findsOneWidget);
        expect(find.text('Sign In / Restore with Kith ID'), findsNWidgets(2));

        // Tap CTA in Cloud Synchronization sheet -> routes cleanly to /onboarding
        await tester.tap(find.byKey(const ValueKey('cloud_sync_sign_in_restore_btn')));
        await tester.pumpAndSettle();

        expect(find.text('Sign In Recovery Screen'), findsOneWidget);

        authService.dispose();
        connectivity.dispose();
        syncService.dispose();
        db.dispose();
      },
    );

    testWidgets(
      '3. Missing local credentials triggers Sign In / Restore with Kith ID CTA cleanly with zero auth spam',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);

        await storage.saveUser({
          'id': '',
          'displayName': 'Traveler',
          'recoveryKey': '',
          'anonymousToken': _buildExpiredJwtToken(),
        });

        int networkCalls = 0;
        final mockHttp = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/health')) {
            return http.Response(jsonEncode({'status': 'ok'}), 200);
          }
          if (path.endsWith('/auth/sync-guest')) {
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }
          networkCalls++;
          return http.Response(
            jsonEncode({'error': {'code': 'UNAUTHORIZED', 'message': 'Expired'}}),
            401,
          );
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final syncService = SyncService(storage);
        syncService.attachAuthService(authService, apiClient: apiClient);
        final connectivity = ConnectivityService(
          apiClient: apiClient,
          syncService: syncService,
          overrideOnlineForTesting: true,
          enableNativeNetworkEvents: false,
        );
        syncService.attachConnectivityService(connectivity, apiClient: apiClient);
        final authVm = AuthViewModel(
          userRepo: UserRepository(authService: authService),
        );

        await storage.saveMutationQueue([
          SyncMutation(
            id: 'mut_nocreds_1',
            type: MutationType.createTrip,
            payload: {'id': 'trip_nocreds_1', 'name': 'No Creds Trip'},
            createdAt: DateTime.now(),
          ).toJson(),
        ]);

        await tester.runAsync(() async {
          await syncService.syncNow(apiClient: apiClient);
        });

        expect(networkCalls, 0);
        expect(syncService.requiresManualAuthRecovery, isTrue);
        expect(syncService.isSessionExpired, isTrue);
        expect(syncService.pendingCount, 1);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
              Provider<SyncService>.value(value: syncService),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: CloudSyncSheet(autoSyncOnOpen: false),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('cloud_sync_sign_in_restore_btn')), findsOneWidget);
        expect(find.text('Sign In / Restore with Kith ID'), findsOneWidget);

        authService.dispose();
        connectivity.dispose();
        syncService.dispose();
        db.dispose();
      },
    );
  });
}

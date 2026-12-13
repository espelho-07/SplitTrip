import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/network/api_exceptions.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Auth Rate-Limit Circuit-Breaker & Single-Flight Mutex Tests', () {
    test(
      '1. 5 simultaneous 401 responses pause SyncService immediately and coalesce into strictly 1 refresh call',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);

        final user = GuestUser(
          id: 'usr_burst_5',
          kithId: 'KITH-BRST-0005',
          displayName: 'Darpan',
          recoveryKey: 'KITH-BRST-5555',
          anonymousToken: 'expired_tok_5',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(user.toJson());

        int refreshCalls = 0;
        int recoverCalls = 0;
        int kithLoginCalls = 0;
        bool observedPausedDuringRefresh = false;

        late SyncService syncService;
        final mockHttp = MockClient((request) async {
          final path = request.url.path;
          final auth = request.headers['Authorization'] ?? '';

          if (path.endsWith('/auth/sync-guest')) {
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }

          if (path.endsWith('/auth/recover')) {
            recoverCalls++;
            return http.Response('{}', 500);
          }

          if (path.endsWith('/auth/kith-login')) {
            kithLoginCalls++;
            return http.Response('{}', 500);
          }

          if (path.endsWith('/auth/refresh')) {
            refreshCalls++;
            // Verify SyncService already paused background loops while refresh is in-flight
            observedPausedDuringRefresh = syncService.isAuthPaused;
            await Future<void>.delayed(const Duration(milliseconds: 30));
            return http.Response(
              jsonEncode({
                'data': {
                  'user': {
                    ...user.toJson(),
                    'anonymousToken': 'fresh_tok_burst_5',
                  },
                  'token': 'fresh_tok_burst_5',
                },
              }),
              200,
            );
          }

          if (auth != 'Bearer fresh_tok_burst_5') {
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'UNAUTHORIZED',
                  'message': 'Session token is invalid.',
                },
              }),
              401,
            );
          }

          if (path.endsWith('/trips') || path.endsWith('/notifications')) {
            return http.Response(jsonEncode({'data': []}), 200);
          }
          if (path.endsWith('/account')) {
            return http.Response(
              jsonEncode({'data': {'status': 'deleted'}}),
              200,
            );
          }
          return http.Response(jsonEncode({'data': {'ok': true}}), 200);
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final authService = AuthService(storage: storage, apiClient: apiClient);
        syncService = SyncService(storage);
        syncService.attachAuthService(authService, apiClient: apiClient);
        syncService.startPeriodicSync(
          apiClient,
          interval: const Duration(milliseconds: 10),
        );

        // Enqueue an offline mutation without immediate flush, then trigger 5 concurrent 401s
        apiClient.setAuthToken('expired_tok_5');
        await Future<void>.delayed(const Duration(milliseconds: 15));

        final results = await Future.wait([
          apiClient.get('/trips'),
          apiClient.get('/notifications'),
          apiClient.post('/trips/t1/expenses', body: {'id': 'e1'}),
          apiClient.post('/trips/t1/heartbeat'),
          apiClient.delete('/account'),
        ]);

        expect(refreshCalls, 1, reason: '5 simultaneous 401s must coalesce into 1 refresh');
        expect(recoverCalls, 0);
        expect(kithLoginCalls, 0);
        expect(observedPausedDuringRefresh, isTrue, reason: 'SyncService must pause immediately on 401');
        expect(apiClient.authToken, 'fresh_tok_burst_5');
        expect(syncService.isAuthPaused, isFalse);
        expect(results[0], isA<List>());
        expect((results[4] as Map)['status'], 'deleted');

        authService.dispose();
        syncService.dispose();
        db.dispose();
      },
    );

    test(
      '2. 429 Retry-After cooldown (156s) halts concurrent 401 renewals, periodic sync, outbox, and resume retries',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);

        final user = GuestUser(
          id: 'usr_429_storm',
          kithId: 'KITH-4290-0001',
          displayName: 'Nil',
          recoveryKey: 'KITH-4290-1111',
          anonymousToken: 'stale_tok_429',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(user.toJson());

        int refreshCalls = 0;
        int recoverCalls = 0;
        int tripsCalls = 0;

        final mockHttp = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/auth/sync-guest')) {
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }
          if (path.endsWith('/auth/refresh')) {
            refreshCalls++;
            await Future<void>.delayed(const Duration(milliseconds: 15));
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'RATE_LIMIT_EXCEEDED',
                  'message': 'Too many requests for auth. Please retry after 156 seconds.',
                  'retryAfterSeconds': 156,
                },
              }),
              429,
              headers: {'retry-after': '156'},
            );
          }
          if (path.endsWith('/auth/recover')) {
            recoverCalls++;
            return http.Response('{}', 429, headers: {'retry-after': '156'});
          }
          if (path.endsWith('/auth/status')) {
            recoverCalls++;
            return http.Response('{}', 200);
          }
          tripsCalls++;
          return http.Response(
            jsonEncode({
              'error': {'code': 'UNAUTHORIZED', 'message': 'Session expired'},
            }),
            401,
          );
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final syncService = SyncService(storage);
        syncService.attachAuthService(authService, apiClient: apiClient);

        await syncService.enqueueMutation(
          MutationType.createTrip,
          {'id': 'trip_429_1', 'name': 'Goa', 'creatorId': user.id},
          userId: user.id,
        );

        // Fire 5 simultaneous 401 requests -> 1st /auth/refresh gets 429 (Retry-After: 156)
        await Future.wait(
          List.generate(
            5,
            (idx) => apiClient.get('/trips').catchError((_) => null),
          ),
        );

        expect(refreshCalls, 1, reason: 'At most 1 refresh attempted across 5 concurrent 401s');
        expect(recoverCalls, 0, reason: 'Must not fall back to /auth/recover after 429');
        expect(apiClient.isRateLimited, isTrue);
        expect(apiClient.remainingRateLimitCooldown!.inSeconds, greaterThan(140));
        expect(syncService.isRateLimited, isTrue);
        expect(syncService.isAuthPaused, isTrue);

        final tripsBeforeCooldownChecks = tripsCalls;

        // Start aggressive periodic polling, app resume, connectivity flaps, & direct refresh calls
        syncService.startPeriodicSync(
          apiClient,
          interval: const Duration(milliseconds: 10),
        );
        syncService.handleConnectivityChange(false);
        syncService.handleConnectivityChange(true);
        await syncService.onAppResumed(apiClient: apiClient);
        await syncService.flushOutbox(apiClient: apiClient);
        await syncService.pullTripDelta('trip_429_1', apiClient: apiClient);
        final secondRefreshOk = await authService.refreshSession();
        final ensureDuringCooldown = await authService.ensureValidSession();
        final statusDuringCooldown = await authService.validateActiveAccountStatus();
        await expectLater(
          apiClient.post('/auth/refresh', body: {'recoveryKey': user.recoveryKey}),
          throwsA(
            isA<ApiException>().having((e) => e.statusCode, 'statusCode', 429),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 45));

        expect(secondRefreshOk, isFalse);
        expect(ensureDuringCooldown, isNull);
        expect(statusDuringCooldown, isTrue);
        expect(refreshCalls, 1, reason: 'Zero /auth/refresh calls allowed during Retry-After cooldown');
        expect(recoverCalls, 0, reason: 'Zero /auth/recover or /auth/status calls during cooldown');
        expect(tripsCalls, tripsBeforeCooldownChecks, reason: 'Zero background sync retries during cooldown');

        authService.dispose();
        syncService.dispose();
        db.dispose();
      },
    );

    test(
      '3. Failed renewal (401) stops cascading onSessionRevoked / /auth/recover storms',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);

        final user = GuestUser(
          id: 'usr_revoked_storm',
          kithId: 'KITH-RVK-0001',
          displayName: 'Meet',
          recoveryKey: 'KITH-RVK-1111',
          anonymousToken: 'dead_tok_storm',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(user.toJson());

        int refreshCalls = 0;
        int recoverCalls = 0;

        final mockHttp = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/auth/sync-guest')) {
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }
          if (path.endsWith('/auth/refresh')) {
            refreshCalls++;
            await Future<void>.delayed(const Duration(milliseconds: 10));
            return http.Response(
              jsonEncode({'error': {'code': 'UNAUTHORIZED', 'message': 'Invalid credentials'}}),
              401,
            );
          }
          if (path.endsWith('/auth/recover')) {
            recoverCalls++;
            return http.Response('{}', 401);
          }
          return http.Response(
            jsonEncode({'error': {'code': 'UNAUTHORIZED', 'message': 'Session token is invalid.'}}),
            401,
          );
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final syncService = SyncService(storage);
        syncService.attachAuthService(authService, apiClient: apiClient);

        await Future.wait(
          List.generate(
            5,
            (_) => apiClient.get('/trips').catchError((_) => null),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(refreshCalls, 1, reason: '5 concurrent 401s must trigger at most 1 refresh');
        expect(recoverCalls, 0, reason: 'onSessionRevoked must not chain /auth/recover after 401 refresh failure');
        expect(syncService.isAuthPaused, isTrue);

        authService.dispose();
        syncService.dispose();
        db.dispose();
      },
    );

    test(
      '4. Startup/resume syncLocalGuestSession and validateActiveAccountStatus coalesce & deduplicate',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);

        final user = GuestUser(
          id: 'usr_dedup_boot',
          kithId: 'KITH-DDUP-0001',
          displayName: 'Darpan',
          recoveryKey: 'KITH-DDUP-1111',
          anonymousToken: 'tok_dedup_boot',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(user.toJson());

        int syncGuestCalls = 0;
        int statusCalls = 0;
        final mockHttp = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/auth/sync-guest')) {
            syncGuestCalls++;
            await Future<void>.delayed(const Duration(milliseconds: 10));
            return http.Response(jsonEncode({'data': {'ok': true}}), 200);
          }
          if (path.endsWith('/auth/status')) {
            statusCalls++;
            await Future<void>.delayed(const Duration(milliseconds: 10));
            return http.Response(jsonEncode({'data': {'status': 'ACTIVE'}}), 200);
          }
          return http.Response(jsonEncode({'data': {'ok': true}}), 200);
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final authService = AuthService(storage: storage, apiClient: apiClient);

        // Immediately invoke syncLocalGuestSession concurrently & sequentially on boot, plus status twice
        await Future.wait([
          authService.syncLocalGuestSession(user),
          authService.syncLocalGuestSession(user),
          authService.validateActiveAccountStatus(),
          authService.validateActiveAccountStatus(),
        ]);
        await authService.syncLocalGuestSession(user);
        await authService.validateActiveAccountStatus();

        expect(syncGuestCalls, 1, reason: 'Boot/resume /auth/sync-guest must deduplicate identical calls');
        expect(statusCalls, 1, reason: 'Duplicate /auth/status calls must debounce cleanly');

        authService.dispose();
        db.dispose();
      },
    );

    test(
      '5. Login/recover 429 isolates login bucket without blocking session refresh or sync',
      () async {
        int refreshCalls = 0;
        int tripsCalls = 0;
        final mockHttp = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/auth/recover')) {
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'RATE_LIMIT_EXCEEDED',
                  'message': 'Too many recovery attempts. Please try again after 45 seconds.',
                  'retryAfterSeconds': 45,
                },
              }),
              429,
              headers: {'retry-after': '45'},
            );
          }
          if (path.endsWith('/auth/refresh')) {
            refreshCalls++;
            return http.Response(jsonEncode({'data': {'token': 'ok_tok'}}), 200);
          }
          if (path.endsWith('/trips')) {
            tripsCalls++;
            return http.Response(jsonEncode({'data': []}), 200);
          }
          return http.Response('{}', 200);
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        await expectLater(
          apiClient.post('/auth/recover', body: {'recoveryKey': 'KITH-FAIL-0001'}),
          throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 429)),
        );

        expect(apiClient.isLoginRateLimited, isTrue);
        expect(apiClient.isRateLimited, isFalse);

        // /auth/recover is blocked locally during cooldown, while /auth/refresh & /trips still succeed
        await expectLater(
          apiClient.post('/auth/kith-login', body: {'recoveryKey': 'KITH-FAIL-0001'}),
          throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 429)),
        );
        await apiClient.post('/auth/refresh', body: {'recoveryKey': 'KITH-OK-0001'});
        await apiClient.get('/trips');

        expect(refreshCalls, 1);
        expect(tripsCalls, 1);
      },
    );
  });
}

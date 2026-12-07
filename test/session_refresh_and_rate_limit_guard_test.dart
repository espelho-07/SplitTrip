import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/network/api_exceptions.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Session Token Expiry & Rate-Limit Lockout Storm Guard', () {
    test('1. Concurrent 401 responses coalesce into at most 1 silent refresh and retry once cleanly', () async {
      int refreshCalls = 0;
      int tripsCalls = 0;
      int deleteCalls = 0;

      final mockHttp = MockClient((request) async {
        final auth = request.headers['Authorization'];
        if (request.url.path.endsWith('/trips')) {
          tripsCalls++;
          if (auth == 'Bearer stale_token') {
            return http.Response(
              jsonEncode({
                'error': {'code': 'UNAUTHORIZED', 'message': 'Session expired'}
              }),
              401,
            );
          }
          return http.Response(jsonEncode({'data': [{'id': 'trip_1'}]}), 200);
        }

        if (request.url.path.endsWith('/account') && request.method == 'DELETE') {
          deleteCalls++;
          if (auth == 'Bearer stale_token') {
            return http.Response(
              jsonEncode({
                'error': {'code': 'UNAUTHORIZED', 'message': 'Session expired'}
              }),
              401,
            );
          }
          return http.Response(jsonEncode({'data': {'status': 'deleted'}}), 200);
        }

        return http.Response('{}', 404);
      });

      final apiClient = ApiClient(httpClient: mockHttp);
      apiClient.setAuthToken('stale_token');
      apiClient.onRefreshSession = () async {
        refreshCalls++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return 'fresh_token_123';
      };

      // Fire 3 concurrent requests with stale_token -> must trigger ONLY 1 silent renewal!
      final results = await Future.wait([
        apiClient.get('/trips'),
        apiClient.get('/trips'),
        apiClient.delete('/account'),
      ]);

      expect(refreshCalls, 1);
      expect(tripsCalls, 4); // 2 initial 401s + 2 retries
      expect(deleteCalls, 2); // 1 initial 401 + 1 retry
      expect(apiClient.authToken, 'fresh_token_123');
      expect((results[0] as List).length, 1);
      expect((results[2] as Map)['status'], 'deleted');
    });

    test('2. Failed silent renewal triggers onSessionRevoked once and throws UnauthorizedException', () async {
      int refreshCalls = 0;
      int revokedCalls = 0;

      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {'code': 'UNAUTHORIZED', 'message': 'Session token is invalid'}
          }),
          401,
        );
      });

      final apiClient = ApiClient(httpClient: mockHttp);
      apiClient.setAuthToken('dead_token');
      apiClient.onRefreshSession = () async {
        refreshCalls++;
        return null;
      };
      apiClient.onSessionRevoked = () {
        revokedCalls++;
      };

      await expectLater(
        apiClient.get('/trips'),
        throwsA(isA<UnauthorizedException>()),
      );

      expect(refreshCalls, 1);
      expect(revokedCalls, 1);
    });

    test('3. SyncService pauses background retries immediately on 429 RATE_LIMIT_EXCEEDED', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorageService.init();
      await storage.saveUser({
        'id': 'usr_sync_429',
        'displayName': 'Darpan',
        'recoveryKey': 'RL11-2222-3333-4444',
        'anonymousToken': 'tok_429',
        'kithId': 'KITH-1111-2222',
      });

      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {
              'code': 'RATE_LIMIT_EXCEEDED',
              'message': 'Too many requests. Please retry after 30 seconds.',
              'retryAfterSeconds': 30,
            }
          }),
          429,
          headers: {'retry-after': '30'},
        );
      });

      final apiClient = ApiClient(httpClient: mockHttp);
      apiClient.setAuthToken('tok_429');
      final syncService = SyncService(storage);

      await syncService.enqueueMutation(
        MutationType.createTrip,
        {'id': 'trip_429', 'name': 'Test'},
        userId: 'usr_sync_429',
      );

      await syncService.flushOutbox(apiClient: apiClient);
      expect(syncService.isAuthPaused, isTrue);
      expect(syncService.currentStatus, SyncStatus.error);
    });
  });
}

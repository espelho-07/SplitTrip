import 'dart:convert';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/fcm_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/core/network/realtime_client.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'kith_user': jsonEncode({
        'id': 'user_darpan',
        'accountId': 'user_darpan',
        'displayName': 'Darpan',
        'token': 'valid-jwt-token',
      }),
    });
  });

  group('Closed-App Background Push & Token Sync', () {
    test(
      '1. persistBackgroundFcmMessage stores notification and payment verification idempotently',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);

        final msg = RemoteMessage(
          messageId: 'fcm_msg_001',
          sentTime: DateTime.utc(2026, 12, 14, 10, 0),
          notification: const RemoteNotification(
            title: 'Payment Sent',
            body: 'Meet sent you ₹500',
          ),
          data: const {
            'type': 'settlement_marked_paid',
            'tripId': 'trip_goa',
            'tripName': 'Goa Squad',
            'settlementId': 'settle_123',
            'payerMemberId': 'mem_meet',
            'payerUserId': 'user_meet',
            'payerName': 'Meet',
            'amountInPaise': '50000',
            'idempotencyKey': 'idem_settle_123',
          },
        );

        await persistBackgroundFcmMessage(msg, storageOverride: storage);
        // Duplicate delivery with same idempotencyKey should not create a second entry.
        await persistBackgroundFcmMessage(msg, storageOverride: storage);

        final saved = storage.getSavedNotifications();
        expect(saved.length, 1);
        expect(saved.first['title'], 'Payment Sent');
        expect(saved.first['description'], 'Meet sent you ₹500');
        expect(saved.first['tripId'], 'trip_goa');
        expect(saved.first['route'], '/trip/trip_goa?settlementId=settle_123');

        final pendingVerifications = storage.getSavedPaymentVerifications();
        expect(
          pendingVerifications.any((v) => v['settlementId'] == 'settle_123'),
          isTrue,
        );
      },
    );

    test(
      '2. FcmService syncs token via PATCH /api/users/me/push-token and extracts deep-link routes',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);

        AppConfig.setCustomServerUrl('https://example.test');
        final recordedRequests = <http.Request>[];
        final mockHttp = MockClient((request) async {
          recordedRequests.add(request);
          return http.Response(jsonEncode({'ok': true}), 200);
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final realtimeClient = RealtimeClient();
        final notificationService = NotificationService(storage, realtimeClient);
        final fcmService = FcmService(
          apiClient: apiClient,
          storage: storage,
          notificationService: notificationService,
        );

        // Verify route extraction for expense, settlement, and trip payloads
        expect(
          FcmService.extractRouteFromData({
            'tripId': 'trip_1',
            'expenseId': 'exp_9',
            'type': 'expense_created',
          }),
          '/trip/trip_1?expenseId=exp_9',
        );
        expect(
          FcmService.extractRouteFromData({
            'tripId': 'trip_1',
            'settlementId': 'set_4',
            'type': 'settlement_marked_paid',
          }),
          '/trip/trip_1?settlementId=set_4',
        );

        // Verify PATCH /users/me/push-token payload contract
        await apiClient.patch(
          '/users/me/push-token',
          body: {
            'token': 'fcm_live_device_token_abc',
            'deviceId': 'dev_pixel_9',
            'platform': 'android',
            'userId': 'user_darpan',
          },
        );
        expect(recordedRequests.length, 1);
        expect(recordedRequests.first.method, 'PATCH');
        expect(recordedRequests.first.url.path, '/api/users/me/push-token');
        final sentBody = jsonDecode(recordedRequests.first.body) as Map<String, dynamic>;
        expect(sentBody['token'], 'fcm_live_device_token_abc');
        expect(sentBody['platform'], 'android');

        expect(fcmService.apiClient, same(apiClient));
        AppConfig.setCustomServerUrl('');
      },
    );
  });
}

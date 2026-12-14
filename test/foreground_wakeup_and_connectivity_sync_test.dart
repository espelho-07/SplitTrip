import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/presentation/widgets/progress/global_sync_status_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'kith_user': jsonEncode({
        'id': 'user_darpan',
        'displayName': 'Darpan',
        'token': 'valid-token',
      }),
    });
  });

  group('Foreground Wake-Up, DeviceConnectivityState & Immediate Delta Sync', () {
    testWidgets(
      '1. Cold-start / 12-hour idle wake-up keeps device online, shows Syncing banner (never offline), and pulls delta immediately',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        AppConfig.setCustomServerUrl('https://example.test');

        int healthAttempts = 0;
        bool deltaPulled = false;
        final List<String> syncedExpenses = [];

        final mockHttp = MockClient((request) async {
          if (request.url.path.endsWith('/health')) {
            healthAttempts++;
            // Simulate cold-starting Render backend returning 502 on first 2 probes, then 200 OK
            if (healthAttempts < 3) {
              return http.Response('Bad Gateway', 502);
            }
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          return http.Response(jsonEncode({'ok': true}), 200);
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final syncService = SyncService(storage);
        final connectivityService = ConnectivityService(
          apiClient: apiClient,
          syncService: syncService,
          onlineProbe: () async => true, // Device has active 5G/Wi-Fi
          observeLifecycle: false,
          enableNativeNetworkEvents: false,
        );
        syncService.attachConnectivityService(connectivityService);
        syncService.onDeltaPullRequested = (client) async {
          deltaPulled = true;
          syncedExpenses.add('exp_remote_dinner');
        };

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<ConnectivityService>.value(
                value: connectivityService,
              ),
              Provider<SyncService>.value(
                value: syncService,
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: GlobalSyncStatusBar(),
              ),
            ),
          ),
        );

        final syncFuture = syncService.triggerPriorityForegroundSync(
          apiClient: apiClient,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // While backend is waking up, device state is onlineBackendWaking (NEVER offline)
        expect(
          connectivityService.connectivityState,
          DeviceConnectivityState.onlineBackendWaking,
        );
        expect(find.text('Your device is offline'), findsNothing);
        expect(
          find.textContaining('Currently you are looking like you are offline'),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('global_waking_sync_banner')), findsOneWidget);

        // Advance timers for exponential backoff wake-up (1s + 2s)
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(seconds: 3));
        await syncFuture;
        await tester.pump();

        expect(healthAttempts, greaterThanOrEqualTo(3));
        expect(deltaPulled, isTrue);
        expect(syncedExpenses, contains('exp_remote_dinner'));
        expect(
          connectivityService.connectivityState,
          DeviceConnectivityState.online,
        );
        expect(find.text('Your device is offline'), findsNothing);

        AppConfig.setCustomServerUrl('');
        connectivityService.dispose();
        syncService.dispose();
      },
    );
  });
}

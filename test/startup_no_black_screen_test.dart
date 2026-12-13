import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/app_bootstrap.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/secure_id_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/presentation/router/app_router.dart';
import 'package:kith_app/presentation/views/home/home_view.dart';
import 'package:kith_app/presentation/views/onboarding/onboarding_view.dart';
import 'package:kith_app/presentation/views/splash/splash_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Startup & Resume No-Black-Screen Hardening', () {
    setUp(() {
      AppConfig.setFlavor(AppFlavor.main);
      LocalDatabaseService.resetStaticInstance();
    });

    testWidgets(
      '1. Cold start with hanging SecureStorage/NotificationService, 401 expired token & 500/slow backend renders HomeView directly within 3s',
      (tester) async {
        final savedUser = {
          'id': 'usr_cold_boot_1',
          'kithId': 'KITH-BOOT-0001',
          'displayName': 'Darpan',
          'recoveryKey': 'BOOT-1111-2222-3333',
          'anonymousToken': 'expired_cold_token',
          'createdAt': DateTime.now().toIso8601String(),
        };
        SharedPreferences.setMockInitialValues({
          'kith_guest_user': jsonEncode(savedUser),
          'kith_onboarding_completed': true,
        });

        final mockHttp = MockClient((request) async {
          if (request.url.path.endsWith('/health')) {
            return http.Response('{"status":"ok"}', 200);
          }
          if (request.url.path.contains('/trips')) {
            // Simulate expired session or transient backend outage
            return http.Response(
              jsonEncode({'error': {'code': 'UNAUTHORIZED', 'message': 'Token expired'}}),
              401,
            );
          }
          if (request.url.path.contains('/auth/status')) {
            // Simulate cold Render backend stall without blocking cold UI
            await Future<void>.delayed(const Duration(milliseconds: 500));
            return http.Response('{"error":{"message":"Upstream timeout"}}', 503);
          }
          return http.Response('{"error":{"message":"Backend warming up"}}', 500);
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        final stopwatch = Stopwatch()..start();

        final rootWidget = await tester.runAsync(() async {
          return buildKithAppRoot(
            AppFlavor.main,
            apiClientOverride: apiClient,
            navigatorKeyOverride: GlobalKey<NavigatorState>(),
            enableExternalSdks: false,
            secureTokenReader: (_) => Completer<String?>().future, // Hangs forever
            notificationInitOverride: () => Completer<void>().future, // Hangs forever
            remoteSyncOverride: () => Completer<void>().future, // Hangs forever
          );
        });
        stopwatch.stop();

        expect(
          stopwatch.elapsedMilliseconds,
          lessThan(3000),
          reason: 'Cold-start pre-frame init must stay under 3 seconds',
        );

        await tester.pumpWidget(rootWidget!);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(tester.takeException(), isNull);
        expect(
          find.byType(HomeView),
          findsOneWidget,
          reason: 'Signed-in local profile must render HomeShell immediately without splash/black screen',
        );
        expect(find.byType(SplashView), findsNothing);

        // Drain 2.5s post-frame timeouts cleanly so no pending test timers linger
        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
        expect(find.byType(HomeView), findsOneWidget);
      },
    );

    testWidgets(
      '2. Cold start with hanging storage init hits 2.5s hard timeout fallback and still renders HomeView within 3s',
      (tester) async {
        final savedUser = {
          'id': 'usr_cold_timeout_1',
          'kithId': 'KITH-TIME-0002',
          'displayName': 'Nil',
          'recoveryKey': 'TIME-1111-2222-3333',
          'anonymousToken': 'tok_timeout',
          'createdAt': DateTime.now().toIso8601String(),
        };
        SharedPreferences.setMockInitialValues({
          'kith_guest_user': jsonEncode(savedUser),
          'kith_onboarding_completed': true,
        });

        final mockHttp = MockClient((request) async => http.Response('{}', 503));
        final apiClient = ApiClient(httpClient: mockHttp);
        final stopwatch = Stopwatch()..start();

        final rootWidget = await tester.runAsync(() async {
          return buildKithAppRoot(
            AppFlavor.main,
            apiClientOverride: apiClient,
            navigatorKeyOverride: GlobalKey<NavigatorState>(),
            enableExternalSdks: false,
            // Simulate stuck SQLite/Keystore init that never resolves
            storageInitializer: () => Completer<Never>().future,
          );
        });
        stopwatch.stop();

        expect(kStartupStepTimeout, const Duration(milliseconds: 2500));
        expect(
          stopwatch.elapsedMilliseconds,
          lessThan(3000),
          reason: 'Hard 2.5s storage timeout must unblock boot in < 3s',
        );

        await tester.pumpWidget(rootWidget!);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(tester.takeException(), isNull);
        expect(find.byType(HomeView), findsOneWidget);

        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '3. Cold start without local user profile routes directly to Sign-In (OnboardingView) when SQLite fails',
      (tester) async {
        await tester.runAsync(() => SecureIdService().clearSecureIdentity());
        SharedPreferences.setMockInitialValues({
          'kith_onboarding_completed': true,
        });

        final mockHttp = MockClient((request) async => http.Response('{}', 500));
        final apiClient = ApiClient(httpClient: mockHttp);

        final rootWidget = await tester.runAsync(() async {
          return buildKithAppRoot(
            AppFlavor.main,
            apiClientOverride: apiClient,
            navigatorKeyOverride: GlobalKey<NavigatorState>(),
            enableExternalSdks: false,
            storageInitializer: () async => throw StateError('Corrupt SQLite file'),
          );
        });

        await tester.pumpWidget(rootWidget!);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(tester.takeException(), isNull);
        expect(find.byType(OnboardingView), findsOneWidget);
        expect(find.byType(SplashView), findsNothing);

        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '4. Rapid app resume & duplicate AppRouter.goSafely redirects never leave an empty black navigator',
      (tester) async {
        final savedUser = {
          'id': 'usr_resume_1',
          'kithId': 'KITH-RESM-0003',
          'displayName': 'Meet',
          'recoveryKey': 'RESM-1111-2222-3333',
          'anonymousToken': 'tok_resume',
          'createdAt': DateTime.now().toIso8601String(),
        };
        SharedPreferences.setMockInitialValues({
          'kith_guest_user': jsonEncode(savedUser),
          'kith_onboarding_completed': true,
        });

        final navKey = GlobalKey<NavigatorState>();
        final mockHttp = MockClient((request) async => http.Response('{}', 401));
        final rootWidget = await tester.runAsync(() async {
          return buildKithAppRoot(
            AppFlavor.main,
            apiClientOverride: ApiClient(httpClient: mockHttp),
            navigatorKeyOverride: navKey,
            enableExternalSdks: false,
          );
        });

        await tester.pumpWidget(rootWidget!);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(HomeView), findsOneWidget);

        // Simulate rapid pause -> resume cycles while network fails with 401
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump(const Duration(milliseconds: 100));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump(const Duration(milliseconds: 100));

        // Duplicate redirect calls to the same route must stay safe and never pop stack
        AppRouter.goSafely('/home');
        AppRouter.goSafely('/home');
        await tester.pump(const Duration(seconds: 3));

        expect(tester.takeException(), isNull);
        expect(find.byType(HomeView), findsOneWidget);
      },
    );
  });
}

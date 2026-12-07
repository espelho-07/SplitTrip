import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/join_trip_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_preview_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.now();
  final nilUser = GuestUser(
    id: 'usr_nil_join',
    displayName: 'Nil',
    recoveryKey: 'JN11-2222-3333-4444',
    anonymousToken: 'stale_join_token',
    kithId: 'KITH-5544-3322',
    createdAt: now,
  );

  setUp(() {
    AppConfig.setFlavor(AppFlavor.main);
  });

  tearDown(() {
    AppConfig.resetFlavorForTesting();
  });

  Future<Widget> buildPreviewScreen({
    required String code,
    required MockClient mockHttp,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorageService.init();
    await storage.saveUser(nilUser.toJson());

    final apiClient = ApiClient(httpClient: mockHttp);
    final authService = AuthService(storage: storage, apiClient: apiClient);
    final authVm = AuthViewModel(userRepo: UserRepository(authService: authService));
    await authVm.initSession();

    final syncService = SyncService(storage);
    final tripRepo = TripRepository(
      storage: storage,
      apiClient: apiClient,
      syncService: syncService,
    );
    final expenseRepo = ExpenseRepository(
      storage: storage,
      apiClient: apiClient,
      syncService: syncService,
    );
    final homeVm = HomeViewModel(
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      storage: storage,
    );
    final joinVm = JoinTripViewModel(tripRepo: tripRepo);

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
        ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
        ChangeNotifierProvider<JoinTripViewModel>.value(value: joinVm),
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
        home: TripPreviewView(code: code),
      ),
    );
  }

  group('Join Trip Preview & Code Lookup Normalization', () {
    testWidgets('1. Lowercase/spaced code " xk6png " refreshes expired token and shows Join as Nil', (tester) async {
      int refreshCalls = 0;
      final mockHttp = MockClient((request) async {
        if (request.url.path.endsWith('/auth/refresh')) {
          refreshCalls++;
          return http.Response(
            jsonEncode({
              'data': {
                'user': nilUser.copyWith(anonymousToken: 'fresh_join_token').toJson(),
                'token': 'fresh_join_token',
              }
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/trips/preview')) {
          expect(request.url.queryParameters['code'], 'XK6PNG');
          if (request.headers['Authorization'] == 'Bearer stale_join_token') {
            return http.Response(
              jsonEncode({
                'error': {'code': 'UNAUTHORIZED', 'message': 'Session expired'}
              }),
              401,
            );
          }
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'data': {
                  'id': 'trip_goa_1',
                  'tripId': 'trip_goa_1',
                  'name': 'Goa Beach Trip',
                  'emoji': '🏖️',
                  'coverGradientIndex': 0,
                  'currencyCode': 'INR',
                  'creatorName': 'Darpan',
                  'memberCount': 3,
                  'lifecycleState': 'active',
                  'inviteCode': 'XK6PNG',
                  'unclaimedMembers': [
                    {
                      'id': 'mbr_nil_virtual',
                      'displayName': 'Nil',
                      'isVirtual': true,
                    }
                  ],
                }
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      });

      late Widget screen;
      await tester.runAsync(() async {
        screen = await buildPreviewScreen(code: ' xk6png ', mockHttp: mockHttp);
      });

      await tester.pumpWidget(screen);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(refreshCalls, 1);
      expect(find.text('Goa Beach Trip'), findsOneWidget);
      expect(find.textContaining('Join as Nil'), findsOneWidget);
    });

    testWidgets('2. Not-found code renders Kith Traveler Cartoon & helpful subtext (not generic icon)', (tester) async {
      final mockHttp = MockClient((request) async {
        if (request.url.path.endsWith('/trips/preview')) {
          return http.Response(
            jsonEncode({
              'error': {'code': 'NOT_FOUND', 'message': 'No trip found for this invite code'}
            }),
            404,
          );
        }
        return http.Response('{}', 200);
      });

      late Widget screen;
      await tester.runAsync(() async {
        screen = await buildPreviewScreen(code: 'BAD123', mockHttp: mockHttp);
      });

      await tester.pumpWidget(screen);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('trip_preview_error_cartoon')), findsOneWidget);
      expect(
        find.text('Double-check the 6-character code with your trip host, or ask them to sync their trip first'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.error_outline_rounded), findsNothing);
    });

    testWidgets('3. Completed trip shows specific "This trip has already been completed" message', (tester) async {
      final mockHttp = MockClient((request) async {
        if (request.url.path.endsWith('/trips/preview')) {
          return http.Response(
            jsonEncode({
              'error': {
                'code': 'TRIP_ALREADY_COMPLETED',
                'message': 'This trip has already been completed'
              }
            }),
            410,
          );
        }
        return http.Response('{}', 200);
      });

      late Widget screen;
      await tester.runAsync(() async {
        screen = await buildPreviewScreen(code: 'CMP999', mockHttp: mockHttp);
      });

      await tester.pumpWidget(screen);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('This trip has already been completed'), findsOneWidget);
      expect(find.byKey(const ValueKey('trip_preview_error_cartoon')), findsOneWidget);
    });
  });
}

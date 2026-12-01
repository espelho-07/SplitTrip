import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/secure_id_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/core/utils/kith_id_generator.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/user.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/locale_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/views/profile/profile_home_tab.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('Canonical Kith ID (KITH-XXXX-XXXX) Identity Tests', () {
    late LocalStorageService storage;
    late SecureIdService secureIdService;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      storage = LocalStorageService(prefs);
      secureIdService = SecureIdService();
    });

    test('1. KithIdGenerator produces unique valid uppercase alphanumeric KITH-XXXX-XXXX IDs', () {
      final generated = <String>{};
      final regex = RegExp(r'^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$');

      for (var i = 0; i < 200; i++) {
        final id = KithIdGenerator.generate(notEqualTo: 'KITH-AAAA-BBBB');
        expect(regex.hasMatch(id), isTrue, reason: 'Invalid kith_id: $id');
        expect(KithIdGenerator.isValid(id), isTrue);
        expect(id, isNot('KITH-AAAA-BBBB'));
        expect(generated.add(id), isTrue, reason: 'Duplicate kith_id generated: $id');
      }

      expect(KithIdGenerator.normalize(' kith-abcd-2345 '), equals('KITH-ABCD-2345'));
      expect(KithIdGenerator.normalize('abcd2345'), equals('KITH-ABCD-2345'));
      expect(KithIdGenerator.isValid('INVALID'), isFalse);
    });

    test('2. User / GuestUser model enforces API serialization and kith_id immutability', () {
      final createdAt = DateTime(2026, 11, 27, 10, 0);
      final user = User.fromJson({
        'id': 'usr_serial_1',
        'kith_id': 'KITH-7M4K-9P2Q',
        'displayName': 'Aarav',
        'recoveryKey': 'KITH-REC1-KEY2',
        'anonymousToken': 'tok_123',
        'createdAt': createdAt.toIso8601String(),
      });

      expect(user.kithId, equals('KITH-7M4K-9P2Q'));
      expect(user.hasKithId, isTrue);

      final serialized = user.toJson();
      expect(serialized['kithId'], equals('KITH-7M4K-9P2Q'));
      expect(serialized['kith_id'], equals('KITH-7M4K-9P2Q'));

      // Immutability once assigned
      final attemptedMutation = user.copyWith(kithId: 'KITH-ZZZZ-8888');
      expect(attemptedMutation.kithId, equals('KITH-7M4K-9P2Q'));
    });

    test('3. Guest creation (/api/auth/guest) & Google auth (/api/auth/google) persist encrypted kith_id', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/auth/guest')) {
          return http.Response(
            jsonEncode({
              'data': {
                'user': {
                  'id': 'usr_srv_guest_1',
                  'kith_id': 'KITH-GST1-9988',
                  'displayName': 'Guest Explorer',
                  'recoveryKey': 'KITH-SEC1-KEY9',
                  'anonymousToken': 'tok_srv_guest',
                  'createdAt': DateTime.now().toIso8601String(),
                },
                'token': 'tok_srv_guest',
              },
            }),
            201,
          );
        }
        if (request.url.path.endsWith('/auth/google')) {
          return http.Response(
            jsonEncode({
              'data': {
                'user': {
                  'id': 'usr_google_1',
                  'kithId': 'KITH-GGL2-4455',
                  'displayName': 'Linked User',
                  'email': 'linked@example.com',
                  'googleId': 'g_123',
                  'recoveryKey': 'KITH-REC9-8877',
                  'anonymousToken': 'tok_srv_google',
                  'isLinkedToAccount': true,
                  'createdAt': DateTime.now().toIso8601String(),
                },
                'token': 'tok_srv_google',
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'data': {'success': true}}), 200);
      });

      final apiClient = ApiClient(httpClient: mockClient);
      final authService = AuthService(
        storage: storage,
        apiClient: apiClient,
        secureIdService: secureIdService,
      );

      final guest = await authService.createGuestUser(displayName: 'Guest Explorer');
      expect(guest.kithId, equals('KITH-GST1-9988'));
      expect(await secureIdService.getPersistedKithId(), equals('KITH-GST1-9988'));

      final linked = await authService.signInWithGoogle(
        email: 'linked@example.com',
        displayName: 'Linked User',
        googleId: 'g_123',
      );
      expect(linked.kithId, equals('KITH-GGL2-4455'));
      expect(await secureIdService.getPersistedKithId(), equals('KITH-GGL2-4455'));

      await authService.logout();
      expect(await secureIdService.getPersistedKithId(), isNull);
    });

    test('4. Legacy guest session missing kith_id is seamlessly backfilled and persisted', () async {
      final syncedBodies = <Map<String, dynamic>>[];
      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/auth/sync-guest')) {
          syncedBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        }
        return http.Response(jsonEncode({'data': {'success': true}}), 200);
      });

      // Seed legacy user JSON without kithId
      await storage.saveUser({
        'id': 'usr_legacy_local',
        'displayName': 'Legacy User',
        'recoveryKey': 'KITH-OLD1-KEY2',
        'anonymousToken': 'tok_legacy_1',
        'createdAt': DateTime(2026, 8, 1).toIso8601String(),
        'isLinkedToAccount': false,
      });

      final apiClient = ApiClient(httpClient: mockClient);
      final authService = AuthService(
        storage: storage,
        apiClient: apiClient,
        secureIdService: secureIdService,
      );

      final restored = await authService.restoreGuestIfNeeded();
      expect(restored, isNotNull);
      expect(restored!.hasKithId, isTrue);
      expect(KithIdGenerator.isValid(restored.kithId), isTrue);
      expect(restored.kithId, isNot('KITH-OLD1-KEY2'));

      // Verify backfilled kithId persisted in both LocalStorage and FlutterSecureStorage
      final cachedJson = storage.getSavedUser();
      expect(cachedJson?['kithId'], equals(restored.kithId));
      expect(cachedJson?['kith_id'], equals(restored.kithId));
      expect(await secureIdService.getPersistedKithId(), equals(restored.kithId));

      // Backfilling again remains idempotent/immutable & sends kithId on sync
      await authService.syncLocalGuestSession(restored);
      final again = await authService.ensureCanonicalKithId();
      expect(again?.kithId, equals(restored.kithId));
      expect(syncedBodies.any((b) => b['kithId'] == restored.kithId), isTrue);
    });

    testWidgets('5. ProfileHomeTab displays canonical Kith ID and copies it cleanly', (tester) async {
      final mockClient = MockClient((_) async => http.Response('{"data":{}}', 200));
      final apiClient = ApiClient(httpClient: mockClient);
      final syncService = SyncService(storage);
      final authService = AuthService(
        storage: storage,
        apiClient: apiClient,
        secureIdService: secureIdService,
      );
      final userRepo = UserRepository(authService: authService);
      final tripRepo = TripRepository(storage: storage, syncService: syncService, apiClient: apiClient);
      final expenseRepo = ExpenseRepository(storage: storage, syncService: syncService, apiClient: apiClient);

      await storage.saveUser(
        GuestUser(
          id: 'usr_prof_1',
          kithId: 'KITH-PROF-8822',
          displayName: 'Darpan',
          recoveryKey: 'KITH-SEC1-KEY2',
          anonymousToken: 'tok_prof_1',
          createdAt: DateTime(2026, 11, 20),
        ).toJson(),
      );

      final authVm = AuthViewModel(userRepo: userRepo);
      await authVm.initSession();
      final homeVm = HomeViewModel(tripRepo: tripRepo, expenseRepo: expenseRepo);

      String? copiedClipboardText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            copiedClipboardText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: storage),
            Provider<SyncService>.value(value: syncService),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
            ChangeNotifierProvider<ThemeViewModel>(
              create: (_) => ThemeViewModel(storage: storage),
            ),
            ChangeNotifierProvider<LocaleViewModel>(
              create: (_) => LocaleViewModel(storage: storage),
            ),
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
            home: const Scaffold(body: ProfileHomeTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Kith ID'), findsOneWidget);
      expect(find.text('KITH-PROF-8822'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('KITH-PROF-8822'), 150);
      await tester.tap(find.text('KITH-PROF-8822'));
      await tester.pumpAndSettle();

      expect(copiedClipboardText, equals('KITH-PROF-8822'));
      expect(find.text('Kith ID copied to clipboard'), findsOneWidget);
    });
  });
}

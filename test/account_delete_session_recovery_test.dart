import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/views/profile/account_deleted_farewell_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.now();
  final testUser = GuestUser(
    id: 'usr_del_rec_1',
    displayName: 'Darpan',
    recoveryKey: 'DR11-2222-3333-4444',
    anonymousToken: 'stale_token',
    kithId: 'KITH-9988-7766',
    createdAt: now,
  );

  setUp(() {
    AppConfig.setFlavor(AppFlavor.main);
  });

  tearDown(() {
    AppConfig.resetFlavorForTesting();
  });

  group('Delete Account & Data Session Recovery', () {
    test('1. Expired token triggers silent refresh before DELETE /api/account and wipes local state', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorageService.init();
      await storage.saveUser(testUser.toJson());
      await storage.saveTrips([
        {'id': 'trip_local_1', 'name': 'Goa'}
      ]);

      int refreshCount = 0;
      int deleteCount = 0;
      final mockHttp = MockClient((request) async {
        if (request.url.path.endsWith('/auth/refresh')) {
          refreshCount++;
          return http.Response(
            jsonEncode({
              'data': {
                'user': testUser.copyWith(anonymousToken: 'fresh_token').toJson(),
                'token': 'fresh_token',
              }
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/account') && request.method == 'DELETE') {
          deleteCount++;
          if (request.headers['Authorization'] == 'Bearer stale_token') {
            return http.Response(
              jsonEncode({
                'error': {'code': 'UNAUTHORIZED', 'message': 'Session token is invalid'}
              }),
              401,
            );
          }
          return http.Response(jsonEncode({'data': {'status': 'deleted'}}), 200);
        }
        return http.Response('{}', 200);
      });

      final apiClient = ApiClient(httpClient: mockHttp);
      final authService = AuthService(storage: storage, apiClient: apiClient);
      final userRepo = UserRepository(authService: authService);
      final authVm = AuthViewModel(userRepo: userRepo);
      await authVm.initSession();

      final deleted = await authVm.deleteAccountAndPurgeData();
      expect(deleted, isTrue);
      expect(refreshCount, 1);
      expect(deleteCount, 2);
      expect(authVm.isAccountDeletedFarewellActive, isTrue);
      expect(storage.getSavedUser(), isNull);
      expect(storage.getSavedTrips(), isEmpty);
    });

    test('2. 401/404 after failed refresh still wipes local data cleanly without stranding user', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorageService.init();
      await storage.saveUser(testUser.toJson());
      await storage.saveTrips([
        {'id': 'trip_local_2', 'name': 'Manali'}
      ]);

      final mockHttp = MockClient((request) async {
        if (request.url.path.endsWith('/auth/refresh')) {
          return http.Response(
            jsonEncode({
              'error': {'code': 'NOT_FOUND', 'message': 'Account not found'}
            }),
            404,
          );
        }
        if (request.url.path.endsWith('/account') && request.method == 'DELETE') {
          return http.Response(
            jsonEncode({
              'error': {'code': 'UNAUTHORIZED', 'message': 'Session token is invalid'}
            }),
            401,
          );
        }
        return http.Response('{}', 200);
      });

      final apiClient = ApiClient(httpClient: mockHttp);
      final authService = AuthService(storage: storage, apiClient: apiClient);
      final userRepo = UserRepository(authService: authService);
      final authVm = AuthViewModel(userRepo: userRepo);
      await authVm.initSession();

      final deleted = await authVm.deleteAccountAndPurgeData();
      expect(deleted, isTrue);
      expect(authVm.isAccountDeletedFarewellActive, isTrue);
      expect(storage.getSavedUser(), isNull);
      expect(storage.getSavedTrips(), isEmpty);
    });

    testWidgets('3. AccountDeletedFarewellView displays bittersweet farewell cartoon copy', (tester) async {
      late AuthViewModel authVm;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final storage = await LocalStorageService.init();
        final apiClient = ApiClient(httpClient: MockClient((_) async => http.Response('{}', 200)));
        final authService = AuthService(storage: storage, apiClient: apiClient);
        authVm = AuthViewModel(userRepo: UserRepository(authService: authService));
      });

      await tester.pumpWidget(
        ChangeNotifierProvider<AuthViewModel>.value(
          value: authVm,
          child: const MaterialApp(home: AccountDeletedFarewellView()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('account_deleted_farewell_view')), findsOneWidget);
      expect(find.text('We had a great time together'), findsOneWidget);
    });
  });
}

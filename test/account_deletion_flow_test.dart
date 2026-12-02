import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/network/api_exceptions.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/core/widgets/wax_seal_button.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/views/profile/account_deleted_farewell_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TrackingApiClient extends ApiClient {
  final List<String> deletedPaths = [];
  bool shouldFailDelete = false;

  @override
  Future<dynamic> delete(String path, {dynamic body}) async {
    deletedPaths.add(path);
    if (shouldFailDelete) {
      throw ApiException(
        statusCode: 500,
        code: 'SERVER_ERROR',
        message: 'Backend unavailable',
      );
    }
    return {
      'status': 'deleted',
      'deletedAt': DateTime.now().toIso8601String(),
    };
  }

  @override
  Future<dynamic> post(String path, {dynamic body}) async {
    return {'ok': true};
  }
}

void main() {
  tearDown(() {
    ConnectivityService.setInstance(null);
  });

  test(
      'Offline deleteAccountAndPurgeData blocks deletion with explanatory message and preserves local data',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    await storage.saveUser({
      'id': 'u-offline',
      'kithId': 'KITH-1111-2222',
      'displayName': 'Darpan',
      'recoveryKey': 'REC-KEY-OFFLINE',
      'anonymousToken': 'tok-offline',
    });

    final api = _TrackingApiClient();
    final connectivity = ConnectivityService(
      initialOnline: false,
      overrideOnlineForTesting: false,
      enableNativeNetworkEvents: false,
      onlineProbe: () async => false,
    );
    ConnectivityService.setInstance(connectivity);

    final authService = AuthService(storage: storage, apiClient: api);
    final userRepo = UserRepository(authService: authService);
    final authVm = AuthViewModel(userRepo: userRepo);
    await authVm.initSession();

    final ok = await authVm.deleteAccountAndPurgeData();

    expect(ok, isFalse);
    expect(api.deletedPaths, isEmpty);
    expect(
      authVm.errorMessage,
      contains('Connect to the internet so we can permanently erase your account'),
    );
    expect(authVm.currentUser, isNotNull);
    expect(storage.getSavedUser(), isNotNull);

    connectivity.dispose();
  });

  test(
      'Cloud 500 failure blocks local wipe so cloud data is never orphaned',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    await storage.saveUser({
      'id': 'u-fail',
      'kithId': 'KITH-3333-4444',
      'displayName': 'Darpan',
      'recoveryKey': 'REC-KEY-FAIL',
      'anonymousToken': 'tok-fail',
    });

    final api = _TrackingApiClient()..shouldFailDelete = true;
    final connectivity = ConnectivityService(
      initialOnline: true,
      overrideOnlineForTesting: true,
      enableNativeNetworkEvents: false,
      onlineProbe: () async => true,
    );
    ConnectivityService.setInstance(connectivity);

    final authService = AuthService(storage: storage, apiClient: api);
    final userRepo = UserRepository(authService: authService);
    final authVm = AuthViewModel(userRepo: userRepo);
    await authVm.initSession();

    final ok = await authVm.deleteAccountAndPurgeData();

    expect(ok, isFalse);
    expect(api.deletedPaths, contains('/account'));
    expect(authVm.currentUser, isNotNull);
    expect(storage.getSavedUser(), isNotNull);

    connectivity.dispose();
  });

  test(
      'Online deleteAccountAndPurgeData calls DELETE /account, clears local data & Kith ID, and signs out',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    await storage.saveUser({
      'id': 'u-online',
      'kithId': 'KITH-5555-6666',
      'displayName': 'Darpan',
      'recoveryKey': 'REC-KEY-ONLINE',
      'anonymousToken': 'tok-online',
    });

    final api = _TrackingApiClient();
    final connectivity = ConnectivityService(
      initialOnline: true,
      overrideOnlineForTesting: true,
      enableNativeNetworkEvents: false,
      onlineProbe: () async => true,
    );
    ConnectivityService.setInstance(connectivity);

    final authService = AuthService(storage: storage, apiClient: api);
    final userRepo = UserRepository(authService: authService);
    final authVm = AuthViewModel(userRepo: userRepo);
    await authVm.initSession();

    final ok = await authVm.deleteAccountAndPurgeData();

    expect(ok, isTrue);
    expect(api.deletedPaths, contains('/account'));
    expect(authVm.currentUser, isNull);
    expect(authVm.authState, AuthState.signedOut);
    expect(storage.getSavedUser(), isNull);

    connectivity.dispose();
  });

  testWidgets(
      'WaxSealButton animates squash + ripple and fires onStamped once without double-firing',
      (tester) async {
    int stampCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: WaxSealButton(
              onStamped: () => stampCount++,
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('wax_seal_button')), findsOneWidget);
    expect(find.text('Stamp to Delete Account'), findsOneWidget);

    // Rapid double tap while stamping should still fire onStamped only once
    await tester.tap(find.byKey(const ValueKey('wax_seal_button')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey('wax_seal_button')));
    await tester.pumpAndSettle();

    expect(stampCount, 1);
  });

  testWidgets(
      'AccountDeletedFarewellView renders animated cartoon painter, heartfelt copy, and Continue CTA',
      (tester) async {
    bool continued = false;

    await tester.pumpWidget(
      MaterialApp(
        home: AccountDeletedFarewellView(
          onContinue: () => continued = true,
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 120));

    expect(
      find.byKey(const ValueKey('account_deleted_farewell_view')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('farewell_cartoon_painter')),
      findsOneWidget,
    );
    expect(find.text('We had a great time together'), findsOneWidget);
    expect(
      find.textContaining('From spontaneous plans to late-night splits'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('farewell_continue_btn')));
    await tester.pump();
    expect(continued, isTrue);
  });
}

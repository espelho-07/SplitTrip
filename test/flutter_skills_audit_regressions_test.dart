import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/logging/diagnostic_logger.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/views/security/app_lock_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Flutter Skills Audit Regressions', () {
    test(
      '1. LocalDatabaseService.commitAtomicMutationBatch uses ON CONFLICT DO UPDATE so trip_members survive trip metadata updates under PRAGMA foreign_keys = ON',
      () {
        final rawDb = sqlite3.openInMemory();
        final db = LocalDatabaseService(rawDb, isInMemory: true);
        try {
          db.configureAndUpgradeForTesting();

          final seeded = db.commitAtomicMutationBatch(
            updatedTrips: [
              {
                'id': 'trip_fk_1',
                'name': 'Spiti Valley',
                'creatorId': 'usr_1',
                'inviteCode': 'SPITI1',
                'members': [
                  {
                    'id': 'mbr_1',
                    'tripId': 'trip_fk_1',
                    'userId': 'usr_1',
                    'displayName': 'Darpan',
                    'role': 'creator',
                  },
                  {
                    'id': 'mbr_2',
                    'tripId': 'trip_fk_1',
                    'userId': 'usr_2',
                    'displayName': 'Nil',
                    'role': 'member',
                  },
                ],
              },
            ],
          );
          expect(seeded, isTrue);

          // Update trip metadata WITHOUT passing members array.
          // Before fix: INSERT OR REPLACE deleted the trips row and fired ON DELETE CASCADE,
          // wiping all trip_members rows.
          final updated = db.commitAtomicMutationBatch(
            updatedTrips: [
              {
                'id': 'trip_fk_1',
                'name': 'Spiti Valley Updated',
                'creatorId': 'usr_1',
                'inviteCode': 'SPITI1',
              },
            ],
          );
          expect(updated, isTrue);

          final trips = db.getSavedTrips();
          expect(trips, hasLength(1));
          expect(trips.first['name'], 'Spiti Valley Updated');

          final memberRows = rawDb.select(
            'SELECT display_name FROM trip_members WHERE trip_id = ?;',
            ['trip_fk_1'],
          );
          expect(memberRows, hasLength(2));
          expect(
            memberRows.map((r) => r['display_name']).toList(),
            containsAll(['Darpan', 'Nil']),
          );
        } finally {
          rawDb.close();
        }
      },
    );

    test(
      '2. DiagnosticLogger.logUnhandledError records sanitized error entries',
      () {
        final logger = DiagnosticLogger.instance;
        logger.clearLogs();
        logger.logUnhandledError(
          source: 'FLUTTER_ERROR',
          error: StateError('Test unhandled failure'),
          stackTrace: StackTrace.current,
        );
        expect(logger.recentLogs, hasLength(1));
        expect(logger.recentLogs.first.operationType, 'UNHANDLED_ERROR');
        expect(logger.recentLogs.first.errorCategory, 'FLUTTER_ERROR');
      },
    );

    testWidgets(
      '3. AppLockScreen fails closed when currentUser.recoveryKey is unavailable (no hardcoded fallback)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final storage = await tester.runAsync(() => LocalStorageService.init());
        final securityLock = SecurityLockService(storage!);
        final authService = AuthService(
          storage: storage,
          apiClient: ApiClient(),
        );
        final userRepo = UserRepository(authService: authService);
        final authVm = AuthViewModel(userRepo: userRepo);
        addTearDown(() {
          authVm.dispose();
          securityLock.dispose();
        });

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<SecurityLockService>.value(
                value: securityLock,
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(body: AppLockScreen()),
            ),
          ),
        );
        await tester.pump();

        final forgotFinder = find.text('Forgot PIN? Use Recovery Key');
        expect(forgotFinder, findsOneWidget);
        await tester.tap(forgotFinder);
        await tester.pump();

        expect(find.text('Reset PIN via Key'), findsNothing);
        expect(
          find.textContaining('Recovery key unavailable'),
          findsOneWidget,
        );
      },
    );
  });
}

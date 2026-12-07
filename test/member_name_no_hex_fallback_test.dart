import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_members_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopApiClient extends ApiClient {
  @override
  Future<dynamic> patch(String path, {dynamic body, bool retry = true}) async {
    return {'ok': true};
  }

  @override
  Future<dynamic> post(String path, {dynamic body, bool retry = true}) async {
    return {'left': true, 'convertedToVirtual': true};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 6, 11, 30);

  group('No "Member 959af6" Fallback & Creator Rename Virtual Member', () {
    testWidgets(
      '1. Nil pays Coffee & Train then leaves -> MembersView shows "Nil" + VIRTUAL (never Member 959af6) and Creator can rename virtual member',
      (tester) async {
        AppConfig.setFlavor(AppFlavor.main);
        final storage = await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          return LocalStorageService.init();
        });
        if (storage == null) fail('storage init failed');

        final apiClient = _NoopApiClient();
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

        final trip = Trip(
          id: 'trip_no_hex',
          name: 'Pune Trip',
          emoji: '☕',
          creatorId: 'u_darpan',
          currencyCode: 'INR',
          inviteCode: 'PUNE01',
          lifecycleState: TripLifecycle.active,
          startedAt: now,
          createdAt: now,
          updatedAt: now,
          members: [
            TripMember(
              id: 'm_darpan',
              userId: 'u_darpan',
              displayName: 'Darpan',
              role: 'creator',
              joinedAt: now,
            ),
            TripMember(
              id: 'mbr_959af6',
              userId: 'u_nil',
              displayName: 'Nil',
              role: 'member',
              joinedAt: now.add(const Duration(minutes: 1)),
            ),
          ],
        );

        final coffee = Expense(
          id: 'exp_coffee',
          tripId: trip.id,
          title: 'Coffee',
          amountInPaise: 20000,
          category: ExpenseCategory.food,
          paidById: 'mbr_959af6',
          splits: const [
            ExpenseSplit(memberId: 'm_darpan', amountInPaise: 10000),
            ExpenseSplit(memberId: 'mbr_959af6', amountInPaise: 10000),
          ],
          createdAt: now,
          updatedAt: now,
        );

        final authService = AuthService(apiClient: apiClient, storage: storage);
        final authVm = AuthViewModel(
          userRepo: UserRepository(authService: authService),
        );
        await tester.runAsync(() async {
          await storage.saveUser(
            GuestUser(
              id: 'u_darpan',
              displayName: 'Darpan',
              recoveryKey: 'DK11-2222-3333-4444',
              anonymousToken: 'tok_darpan',
              createdAt: now,
            ).toJson(),
          );
          await authVm.initSession();
          await storage.saveTrips([trip.toJson()]);
          await storage.saveExpenses(trip.id, [coffee.toJson()]);
          // Nil leaves trip -> converts to virtual preserving "Nil"
          await tripRepo.leaveTrip(tripId: trip.id, currentUserId: 'u_nil');
          // Restore trip on host's view with Nil converted to virtual
          final hostTrip = trip.copyWith(
            members: [
              trip.members.first,
              trip.members[1].copyWith(
                userId: '',
                status: 'VIRTUAL_CONVERTED',
                isClaimed: false,
                isVirtualMember: true,
              ),
            ],
          );
          await storage.removeLeftTripId(trip.id, userId: 'u_nil');
          await storage.saveTrips([hostTrip.toJson()]);
        });

        final hostTripRepo = TripRepository(
          storage: storage,
          apiClient: apiClient,
          syncService: syncService,
        );
        final vm = TripDetailViewModel(
          tripRepo: hostTripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
        );
        await tester.runAsync(() => vm.loadTrip(trip.id, 'u_darpan'));

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<TripRepository>.value(value: hostTripRepo),
              Provider<LocalStorageService>.value(value: storage),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: vm),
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
              home: TripMembersView(tripId: trip.id),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // MembersView displays "Nil" + VIRTUAL, never "Member 959af6"
        expect(find.text('Nil'), findsOneWidget);
        expect(find.textContaining('Member 959af6'), findsNothing);
        expect(
          find.byKey(const ValueKey('rename_virtual_member_btn_mbr_959af6')),
          findsOneWidget,
        );

        // Creator taps Rename on virtual member -> renames cleanly to "Nil Patel"
        await tester.tap(
          find.byKey(const ValueKey('rename_virtual_member_btn_mbr_959af6')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        await tester.enterText(
          find.byKey(const ValueKey('rename_virtual_member_input_mbr_959af6')),
          'Nil Patel',
        );
        await tester.tap(
          find.byKey(const ValueKey('rename_virtual_member_save_mbr_959af6')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          hostTripRepo.getCachedTripById(trip.id)!.members
              .firstWhere((m) => m.id == 'mbr_959af6')
              .displayName,
          'Nil Patel',
        );
      },
    );
  });
}

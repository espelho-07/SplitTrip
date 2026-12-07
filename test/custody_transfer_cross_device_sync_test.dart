import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/expense_merge.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_partial_payment.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/payments_remaining_section.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SimulatedServer {
  final Map<String, Map<String, dynamic>> serverExpenses = {};
}

class _DeviceApiClient extends ApiClient {
  final _SimulatedServer server;
  _DeviceApiClient(this.server);

  @override
  Future<dynamic> patch(String path, {dynamic body, bool retry = true}) async {
    final parts = path.split('/');
    // /trips/:tripId/expenses/:expenseId/custody
    if (parts.length >= 6 && parts.last == 'custody') {
      final expenseId = parts[4];
      final existing = server.serverExpenses[expenseId];
      if (existing != null && body is Map) {
        final target =
            body['targetMemberId'] ?? body['newCustodianMemberId'];
        server.serverExpenses[expenseId] = {
          ...existing,
          'remainingCustodianMemberId': target,
          'updatedAt': DateTime.now()
              .add(const Duration(seconds: 1))
              .toIso8601String(),
        };
      }
      return {'data': server.serverExpenses[expenseId]};
    }
    return null;
  }

  @override
  Future<dynamic> post(String path, {dynamic body, bool retry = true}) async {
    return {'ok': true};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 6, 10, 30);

  testWidgets(
    '2-Device Custody Transfer: Darpan transfers ₹6,500 custody to Nil -> Nil pulls delta -> "Managed by Darpan" disappears and + Pay Remaining unlocks',
    (tester) async {
      AppConfig.setFlavor(AppFlavor.main);

      final trip = Trip(
        id: 'trip_custody_sync',
        name: 'Goa Stay Trip',
        emoji: '🏖️',
        creatorId: 'u_darpan',
        currencyCode: 'INR',
        inviteCode: 'STAY99',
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
            id: 'm_nil',
            userId: 'u_nil',
            displayName: 'Nil',
            role: 'member',
            joinedAt: now.add(const Duration(minutes: 1)),
          ),
        ],
      );

      final stayExpense = Expense(
        id: 'exp_stay',
        tripId: trip.id,
        title: 'Stay',
        amountInPaise: 1000000, // ₹10,000
        category: ExpenseCategory.stay,
        paidById: 'm_darpan',
        splits: const [
          ExpenseSplit(memberId: 'm_darpan', amountInPaise: 500000),
          ExpenseSplit(memberId: 'm_nil', amountInPaise: 500000),
        ],
        createdAt: now,
        updatedAt: now,
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 350000, // ₹3,500 advance
        remainingAmountInPaise: 650000, // ₹6,500 left
        paymentStatus: ExpensePaymentStatus.partiallyPaid,
        remainingCustodianMemberId: 'm_darpan',
        partialPayments: [
          ExpensePartialPayment(
            id: 'pp_1',
            expenseId: 'exp_stay',
            tripId: trip.id,
            paidByMemberId: 'm_darpan',
            amountInPaise: 350000,
            paidAt: now,
            createdAt: now,
          ),
        ],
      );

      final server = _SimulatedServer();
      server.serverExpenses[stayExpense.id] = stayExpense.toJson();

      // Device A (Darpan) transfers custody to Nil
      final deviceAStorage = await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final s = await LocalStorageService.init();
        await s.saveTrips([trip.toJson()]);
        await s.saveExpenses(trip.id, [stayExpense.toJson()]);
        return s;
      });
      if (deviceAStorage == null) fail('Device A storage null');

      final deviceAApi = _DeviceApiClient(server);
      final deviceASync = SyncService(deviceAStorage);
      final deviceARepo = ExpenseRepository(
        storage: deviceAStorage,
        apiClient: deviceAApi,
        syncService: deviceASync,
      );

      final updatedOnDeviceA = await tester.runAsync(() async {
        return deviceARepo.transferRemainingCustody(
          tripId: trip.id,
          expenseId: stayExpense.id,
          newCustodianMemberId: 'm_nil',
          currentUserId: 'u_darpan',
        );
      });
      expect(updatedOnDeviceA?.remainingCustodianMemberId, 'm_nil');
      expect(
        server.serverExpenses[stayExpense.id]?['remainingCustodianMemberId'],
        'm_nil',
      );

      // Device B (Nil) starts with stale local Stay (Managed by Darpan)
      // and pulls server delta through ExpenseMerge.mergeExpenses
      final remoteExpense = Expense.fromJson(
        server.serverExpenses[stayExpense.id]!,
      );
      final mergedOnDeviceB = ExpenseMerge.mergeExpenses(
        local: stayExpense,
        remote: remoteExpense,
      );
      expect(mergedOnDeviceB.remainingCustodianMemberId, 'm_nil');

      // Render PaymentsRemainingSection on Device B (Nil)
      Expense? recordedExpense;
      int? recordedAmountPaise;
      final stateNotifier = ValueNotifier<List<Expense>>([mergedOnDeviceB]);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          home: Scaffold(
            body: ValueListenableBuilder<List<Expense>>(
              valueListenable: stateNotifier,
              builder: (context, expenses, _) {
                return SingleChildScrollView(
                  child: PaymentsRemainingSection(
                    trip: trip,
                    expenses: expenses,
                    currentUserId: 'u_nil',
                    onTransferCustody: (_, _) async {},
                    onRecordInstallment: (exp, input) async {
                      recordedExpense = exp;
                      recordedAmountPaise = input.amountInPaise;
                      stateNotifier.value = [
                        exp.copyWith(
                          paidAmountInPaise:
                              exp.paidAmountInPaise + input.amountInPaise,
                          remainingAmountInPaise: 0,
                          paymentStatus: ExpensePaymentStatus.paidFull,
                        ),
                      ];
                    },
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Lock pill is gone; Nil sees + Pay Remaining and Transfer Remaining
      expect(find.textContaining('Managed by Darpan'), findsNothing);
      expect(
        find.byKey(const ValueKey('pay_remaining_btn_exp_stay')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('transfer_remaining_btn_exp_stay')),
        findsOneWidget,
      );

      // Nil taps + Pay Remaining and records the remaining ₹6,500
      await tester.tap(
        find.byKey(const ValueKey('pay_remaining_btn_exp_stay')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final submitBtn = find.byKey(const ValueKey('record_installment_submit_btn'));
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(recordedExpense?.id, 'exp_stay');
      expect(recordedAmountPaise, 650000);
      expect(find.byKey(const ValueKey('payments_remaining_section')), findsNothing);
    },
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/config/feature_flags.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/core/theme/app_colors.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/core/widgets/morphing_accordion_sheet.dart';
import 'package:kith_app/core/widgets/offline_mode_notice_dialog.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:provider/provider.dart';

class _OfflineFakeConnectivity extends ConnectivityService {
  @override
  bool get isOnline => false;

  @override
  Future<bool> ensureOnline({bool forceProbe = false}) async => false;
}

class _OnlineFakeConnectivity extends ConnectivityService {
  @override
  bool get isOnline => true;

  @override
  Future<bool> ensureOnline({bool forceProbe = false}) async => true;
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  tearDown(() {
    OfflineModeNoticeDialog.resetSessionForTesting();
    FeatureFlags.setInstance(null);
  });

  group('Morphing Search & Accordion Flow Suite', () {
    test('formatMorphingDateRange formats same-month ranges cleanly as 10–12 Jan 2027', () {
      expect(
        formatMorphingDateRange(DateTime(2027, 1, 10), DateTime(2027, 1, 12)),
        '10–12 Jan 2027',
      );
      expect(
        formatMorphingDateRange(DateTime(2027, 1, 10), null),
        '10 Jan 2027',
      );
      expect(formatMorphingDateRange(null, null), 'Add dates');
    });

    testWidgets('Pill trigger renders 56dp stadium pill and hero-morphs into overlay', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (context) => Scaffold(
              backgroundColor: AppColors.canvasBackground,
              body: Padding(
                padding: const EdgeInsets.all(20),
                child: MorphingSearchPillTrigger(
                  heroTag: 'hero_test_pill',
                  onTap: () => MorphingAccordionSheet.show(
                    context,
                    heroTag: 'hero_test_pill',
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Find trip or add expense'), findsOneWidget);
      final pillSize = tester.getSize(find.byType(MorphingSearchPillTrigger));
      expect(pillSize.height, 56.0);

      await tester.tap(find.text('Find trip or add expense'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Trips'), findsOneWidget);
      expect(find.text('Expenses'), findsOneWidget);
      expect(find.text('Settle'), findsOneWidget);
      expect(find.text("What's this for?"), findsOneWidget);
      expect(find.text('Clear all'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.text("What's this for?"), findsNothing);
    });

    testWidgets('3-Step accordion collapses For -> When -> Who with calendar pop & 0-boundary steppers', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      MorphingAccordionResult? submitted;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: MorphingAccordionSheet(
            initialCalendarMonth: DateTime(2027, 1),
            onSubmitted: (res) async => submitted = res,
          ),
        ),
      );

      // Step 1: Enter title & choose Stay category -> switch mode to Expenses
      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Sea View Villa');
      await tester.tap(find.text('Stay'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Confirm & pick dates'));
      await tester.pumpAndSettle();

      // Step 1 collapsed into "For" pill
      expect(find.text('For'), findsOneWidget);
      expect(find.text('Sea View Villa · Stay & Hotel'), findsOneWidget);

      // Step 2 active: Dates | Flexible calendar grid (visible month Jan 2027)
      expect(find.text('Dates'), findsOneWidget);
      expect(find.text('Flexible'), findsOneWidget);
      expect(find.text('January 2027'), findsOneWidget);

      // Select start day 10 and end day 12
      await tester.tap(find.text('10'));
      await tester.pump();
      await tester.tap(find.text('12'));
      await tester.pump(const Duration(milliseconds: 240));

      // Advance to Step 3: Step 2 collapses into "When" pill showing "10–12 Jan 2027"
      await tester.tap(find.text('Next: Split crew'));
      await tester.pumpAndSettle();

      expect(find.text('When'), findsOneWidget);
      expect(find.text('10–12 Jan 2027'), findsOneWidget);
      expect(find.text("Who's splitting?"), findsOneWidget);

      // Step 3 tactile steppers: decrement Travelers from 2 -> 1 -> 0 (disabled border at 0)
      final removeBtns = find.byIcon(Icons.remove_rounded);
      await tester.tap(removeBtns.first);
      await tester.pumpAndSettle();
      await tester.tap(removeBtns.first);
      await tester.pumpAndSettle();
      expect(find.text('0'), findsNWidgets(2));

      // Extra tap at 0 must remain clamped at 0
      await tester.tap(removeBtns.first);
      await tester.pumpAndSettle();
      expect(find.text('0'), findsNWidgets(2));

      // Clear all resets back to Step 1
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      expect(find.text("What's this for?"), findsOneWidget);

      // Re-submit online Expenses flow
      await tester.enterText(find.byType(TextField), 'Beach Cab');
      await tester.tap(find.text('Transport'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Expense'));
      await tester.pumpAndSettle();

      expect(submitted, isNotNull);
      expect(submitted!.mode, MorphingFlowMode.expenses);
      expect(submitted!.query, 'Beach Cab');
      expect(submitted!.category, ExpenseCategory.transport);
    });

    testWidgets('Offline Main submits expense cleanly and shows OfflineModeNoticeDialog once', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mainFlags = FeatureFlags(flavor: AppFlavor.main);
      final offlineConn = _OfflineFakeConnectivity();
      MorphingAccordionResult? submitted;

      final now = DateTime.now();
      final sampleTrip = Trip(
        id: 'trip_goa',
        name: 'Goa Escape',
        creatorId: 'u1',
        inviteCode: 'GOA1',
        createdAt: now,
        updatedAt: now,
        members: [
          TripMember(id: 'm1', userId: 'u1', displayName: 'Darpan', joinedAt: now),
          TripMember(id: 'm2', userId: 'u2', displayName: 'Rohan', joinedAt: now),
        ],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<FeatureFlags>.value(value: mainFlags),
            ChangeNotifierProvider<ConnectivityService>.value(value: offlineConn),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: MorphingAccordionSheet(
              initialMode: MorphingFlowMode.expenses,
              trips: [sampleTrip],
              onSubmitted: (res) async => submitted = res,
            ),
          ),
        ),
      );

      await tester.tap(find.text('Add Expense'));
      await tester.pumpAndSettle();

      expect(submitted, isNotNull);
      expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      // Verify second offline submit in same session does not re-open OfflineModeNoticeDialog
      submitted = null;
      await tester.tap(find.text('Add Expense'));
      await tester.pumpAndSettle();
      expect(submitted, isNotNull);
      expect(find.text(OfflineModeNoticeDialog.defaultTitle), findsNothing);

      // Verify Online Connectivity also allows submission without notice dialog
      submitted = null;
      final onlineConn = _OnlineFakeConnectivity();
      await tester.pumpWidget(
        MultiProvider(
          key: const ValueKey('online_provider_tree'),
          providers: [
            ChangeNotifierProvider<FeatureFlags>.value(value: mainFlags),
            ChangeNotifierProvider<ConnectivityService>.value(value: onlineConn),
          ],
          child: MaterialApp(
            key: const ValueKey('online_material_app'),
            theme: AppTheme.lightTheme,
            home: MorphingAccordionSheet(
              initialMode: MorphingFlowMode.expenses,
              trips: [sampleTrip],
              onSubmitted: (res) async => submitted = res,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Expense'));
      await tester.pumpAndSettle();
      expect(submitted, isNotNull);
      expect(submitted!.selectedTrip?.id, 'trip_goa');
    });
  });
}

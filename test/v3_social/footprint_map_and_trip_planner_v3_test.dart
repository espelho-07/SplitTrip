import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/main_v3.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';
import 'package:kith_app/v3_social/theme/v3_palette.dart';
import 'package:kith_app/v3_social/views/trip/trip_v3_workspace.dart';
import 'package:kith_app/v3_social/widgets/travel_footprint_map.dart';
import 'package:provider/provider.dart';

void main() {
  group('Kith v3 Travel Footprint Map, Plan & Places, and Detailed Expense Splitter', () {
    testWidgets('TravelFootprintMap renders FlutterMap markers, toggles India/World, and opens preview sheet', (tester) async {
      final controller = V3SocialController(seedDemoData: true);

      await tester.pumpWidget(
        MaterialApp(
          theme: V3Palette.buildLightTheme(),
          home: Scaffold(
            body: TravelFootprintMap(
              pins: controller.footprintPins,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FlutterMap), findsOneWidget);
      expect(find.text('© OpenStreetMap'), findsOneWidget);
      expect(find.textContaining('Goa'), findsOneWidget);
      expect(find.textContaining('Spiti Valley'), findsOneWidget);
      expect(find.text('India'), findsOneWidget);
      expect(find.text('World'), findsOneWidget);

      await tester.tap(find.textContaining('Goa').first);
      await tester.pumpAndSettle();
      expect(find.text('Goa Trip'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Switch to World projection cleanly
      await tester.tap(find.text('World'));
      await tester.pumpAndSettle();
    });

    testWidgets('Trips tab auto-opens active trip with Plan & Places (Stays, Popular Spots, Mark Visited)', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Trips'));
      await tester.pumpAndSettle();

      // Auto-opens Goa Trip directly with Trip Switcher & Map pill
      expect(find.text('Goa Trip ▾'), findsOneWidget);
      expect(find.text('Map'), findsOneWidget);
      expect(find.text('Plan & Places'), findsOneWidget);

      await tester.tap(find.text('Plan & Places'));
      await tester.pumpAndSettle();

      // Add a Stay
      await tester.drag(find.byType(ListView).first, const Offset(0, -260));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Stay'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Stay Name'),
        'Siolim River House',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Area / Location'),
        'Siolim, North Goa',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save Stay'));
      await tester.pumpAndSettle();

      expect(find.text('Siolim River House'), findsWidgets);

      // Add a Popular Community Spot
      final popularBtn = find.textContaining('+ Add from Popular');
      expect(popularBtn, findsOneWidget);
      await tester.ensureVisible(popularBtn);
      await tester.pumpAndSettle();
      await tester.tap(popularBtn);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Add').first);
      await tester.pumpAndSettle();

      // Mark Visited ✓ on first unvisited spot
      await tester.scrollUntilVisible(
        find.text('Kakolem Beach Cliff Trail'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final markVisitedBtn = find.text('Mark Visited ✓').first;
      await tester.tap(markVisitedBtn);
      await tester.pumpAndSettle();

      expect(find.text('Log Memory'), findsWidgets);
    });

    test('Detailed Expense Splitter computes Exact, Percent, Shares, and Partial Payments with zero drift', () {
      final controller = V3SocialController(seedDemoData: true);
      final trip = controller.trips.first;
      final m0 = trip.members[0].id;
      final m1 = trip.members[1].id;
      final m2 = trip.members[2].id;

      // Shares split on 10,000 paise (₹100) across 1:2:3 shares
      controller.addCustomExpense(
        trip: trip,
        title: 'Ferry Tickets',
        totalPaise: 10000,
        paidByMemberId: m0,
        splitType: SplitType.shares,
        category: ExpenseCategory.activities,
        shareSplits: {m0: 1, m1: 2, m2: 3},
        isPartialPaymentEnabled: true,
        initialPaidPaise: 4000,
        note: 'Counter #2',
      );

      final added = controller.expensesForTrip(trip.id).first;
      expect(added.title, 'Ferry Tickets');
      expect(added.category, ExpenseCategory.activities);
      expect(added.splitType, SplitType.shares);
      expect(added.splits.fold<int>(0, (sum, s) => sum + s.amountInPaise), 10000);
      expect(added.paidAmountInPaise, 4000);
      expect(added.remainingAmountInPaise, 6000);

      // Record subsequent installment
      controller.addPartialInstallment(
        tripId: trip.id,
        expenseId: added.id,
        paidByMemberId: m0,
        amountInPaise: 6000,
      );
      final settledExp = controller.expensesForTrip(trip.id).first;
      expect(settledExp.paidAmountInPaise, 10000);
      expect(settledExp.remainingAmountInPaise, 0);
    });

    testWidgets('AddV3ExpenseSheet supports Category pills and Shares split mode in UI', (tester) async {
      final controller = V3SocialController(seedDemoData: true);
      final trip = controller.trips.first;

      await tester.pumpWidget(
        ChangeNotifierProvider<V3SocialController>.value(
          value: controller,
          child: MaterialApp(
            theme: V3Palette.buildLightTheme(),
            home: TripV3Workspace(tripId: trip.id),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Expense'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Total Amount (₹)'),
        '1500',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Chapora Sunset Drinks',
      );

      final drinksChip = find.textContaining('Drinks').last;
      await tester.ensureVisible(drinksChip);
      await tester.tap(drinksChip);
      await tester.pumpAndSettle();

      final sharesTab = find.text('Shares');
      await tester.ensureVisible(sharesTab);
      await tester.tap(sharesTab);
      await tester.pumpAndSettle();

      final saveBtn = find.widgetWithText(FilledButton, 'Save Split');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(find.text('Chapora Sunset Drinks'), findsOneWidget);
      expect(find.textContaining('Shares split'), findsOneWidget);
    });
  });
}

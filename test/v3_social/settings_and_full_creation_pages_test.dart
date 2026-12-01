import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/v3_social/data/v3_social_local_store.dart';
import 'package:kith_app/v3_social/models/v3_models.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';
import 'package:kith_app/v3_social/views/profile/profile_v3_view.dart';
import 'package:kith_app/v3_social/views/settings/settings_v3_view.dart';
import 'package:kith_app/v3_social/views/trip/add_trip_item_v3_page.dart';
import 'package:kith_app/v3_social/views/trip/create_trip_v3_page.dart';
import 'package:kith_app/v3_social/views/trip/trip_v3_workspace.dart';
import 'package:provider/provider.dart';

void main() {
  group('Kith v3 Full-Screen Settings, Create Trip & Add Studio Pages', () {
    testWidgets(
      '1. ProfileV3View -> SettingsV3View toggles privacy/auto-scan and triggers Force Sync Now',
      (tester) async {
        final controller = V3SocialController(
          localStore: V3SocialLocalStore(dbPathOverride: null),
          isOnlineProvider: () => false,
          seedDemoData: true,
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<V3SocialController>.value(
            value: controller,
            child: const MaterialApp(
              home: Scaffold(body: ProfileV3View()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap top-right gear icon
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();

        expect(find.byType(SettingsV3View), findsOneWidget);
        expect(find.text('Profile & Kith ID'), findsOneWidget);

        // Toggle default privacy to Trip Friends
        await tester.tap(find.text('Trip Friends'));
        await tester.pumpAndSettle();
        expect(controller.defaultDiaryVisibility, DiaryVisibility.tripMembers);

        // Toggle Auto-Scan Gallery off
        await tester.drag(find.byType(ListView), const Offset(0, -350));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Auto-Scan Gallery by Trip Dates & GPS'));
        await tester.pumpAndSettle();
        expect(controller.autoScanGallery, isFalse);

        // Trigger Force Sync Now
        await tester.drag(find.byType(ListView), const Offset(0, -350));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Force Sync Now'));
        await tester.pumpAndSettle();
        expect(controller.lastSyncAt, isNotNull);
      },
    );

    testWidgets(
      '2. CreateTripV3Page selects destination, updates animated day count, and opens TripV3Workspace',
      (tester) async {
        final controller = V3SocialController(
          localStore: V3SocialLocalStore(dbPathOverride: null),
          seedDemoData: true,
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<V3SocialController>.value(
            value: controller,
            child: const MaterialApp(
              home: CreateTripV3Page(openWorkspaceOnCreate: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select Varkala destination chip
        await tester.tap(find.text('Varkala'));
        await tester.pumpAndSettle();
        expect(find.text('📍 Varkala'), findsOneWidget);

        // Default is 3 days -> tap +1 Day -> Day 4 appears
        expect(find.text('Day 4'), findsNothing);
        await tester.ensureVisible(
          find.byKey(const ValueKey('create_trip_add_day')),
        );
        await tester.tap(find.byKey(const ValueKey('create_trip_add_day')));
        await tester.pumpAndSettle();
        expect(find.text('Day 4'), findsOneWidget);

        // Create Trip -> lands in TripV3Workspace
        await tester.tap(find.widgetWithText(FilledButton, 'Create Trip'));
        await tester.pumpAndSettle();
        expect(find.byType(TripV3Workspace), findsOneWidget);
        expect(
          controller.trips.any((t) => t.name.contains('Varkala')),
          isTrue,
        );
      },
    );

    testWidgets(
      '3. AddTripItemV3Page switches across all 4 studio modes and saves expense + diary entry',
      (tester) async {
        final controller = V3SocialController(
          localStore: V3SocialLocalStore(dbPathOverride: null),
          seedDemoData: true,
        );
        final trip = controller.trips.first;
        final initialExpenseCount = controller.expensesForTrip(trip.id).length;
        final initialDiaryCount = controller.diaryForTrip(trip.id).length;

        // Save an Expense Split
        await tester.pumpWidget(
          ChangeNotifierProvider<V3SocialController>.value(
            value: controller,
            child: MaterialApp(
              home: AddTripItemV3Page(trip: trip),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify all 4 studio tabs are accessible
        await tester.tap(find.byKey(const ValueKey('v3_morph_tab_2')));
        await tester.pumpAndSettle();
        expect(find.text('Post Live Moment'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('v3_morph_tab_3')));
        await tester.pumpAndSettle();
        expect(find.text('Save Stay'), findsOneWidget);

        // Switch back to Expense Split and save
        await tester.tap(find.byKey(const ValueKey('v3_morph_tab_0')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).at(0), '900');
        await tester.enterText(find.byType(TextField).at(1), 'Ferry Tickets');
        await tester.tap(find.text('Save Expense Split'));
        await tester.pumpAndSettle();

        expect(controller.expensesForTrip(trip.id).length, initialExpenseCount + 1);

        // Open Studio again on Diary & Note and save a diary entry
        await tester.pumpWidget(
          ChangeNotifierProvider<V3SocialController>.value(
            value: controller,
            child: MaterialApp(
              home: AddTripItemV3Page(
                key: const ValueKey('diary_studio'),
                trip: trip,
                initialTab: AddTripStudioTab.diaryNote,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).at(0), 'Morning Cliff Walk');
        await tester.enterText(find.byType(TextField).at(1), 'Clear sea breeze');
        await tester.tap(find.text('Save Diary Entry'));
        await tester.pumpAndSettle();

        expect(controller.diaryForTrip(trip.id).length, initialDiaryCount + 1);
      },
    );
  });
}

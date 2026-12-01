import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/main_v3.dart';
import 'package:kith_app/v3_social/models/v3_models.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';

void main() {
  group('Kith v3 Destination Discovery Highlights & Infinite Category Story Reel', () {
    test('highlightBucketsForDestination & loadMoreHighlightStories paginate all 6 categories cleanly', () {
      final controller = V3SocialController(seedDemoData: true);

      final goaBuckets = controller.highlightBucketsForDestination('goa');
      expect(goaBuckets.length, HighlightCategory.values.length);
      for (final b in goaBuckets) {
        expect(b.storyCount, greaterThanOrEqualTo(3));
      }

      final page1 = controller.loadMoreHighlightStories(
        'goa',
        HighlightCategory.mustVisit,
        offset: 0,
        limit: 2,
      );
      final page2 = controller.loadMoreHighlightStories(
        'goa',
        HighlightCategory.mustVisit,
        offset: 2,
        limit: 2,
      );
      expect(page1.length, 2);
      expect(page2, isNotEmpty);
      expect(page1.first.id, isNot(page2.first.id));
    });

    testWidgets('Search Goa -> Wanna know places in Goa? -> Must-Visit -> auto-advance & Save to Trip Plan', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Communities'));
      await tester.pumpAndSettle();

      // Search Goa and submit
      final searchField = find.byType(TextField).first;
      await tester.enterText(searchField, 'Goa');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.text('Wanna know places in Goa?'), findsOneWidget);

      // Tap "Wanna know places in Goa?"
      await tester.tap(find.text('Wanna know places in Goa?'));
      await tester.pumpAndSettle();

      expect(find.text('Goa Highlights'), findsOneWidget);
      expect(find.text('Must-Visit Places'), findsWidgets);

      // Launch Must-Visit Places story reel
      await tester.tap(find.text('Must-Visit Places').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.textContaining('Goa • Must-Visit Places'), findsOneWidget);
      expect(find.text('+ Save to My Trip Plan'), findsOneWidget);

      // Save first spot to active trip's Plan & Places
      await tester.tap(find.text('+ Save to My Trip Plan'));
      await tester.pump();
      expect(find.text('Saved to My Trip Plan ✓'), findsOneWidget);

      // Switch category via top category pill to Must-Try Food
      await tester.tap(find.text('Must-Try'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('Goa • Must-Try Food'), findsOneWidget);

      // Close story reel and verify spot was saved in Trips -> Plan & Places
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Trips'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Plan & Places'));
      await tester.pumpAndSettle();

      expect(find.text('Chapora Fort Golden Hour'), findsOneWidget);
    });
  });
}

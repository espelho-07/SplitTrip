import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/main_v3.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';
import 'package:kith_app/v3_social/theme/v3_palette.dart';
import 'package:kith_app/v3_social/views/explore/explore_v3_view.dart';
import 'package:provider/provider.dart';

void main() {
  group('Kith v3 Live Postcards (ExploreV3View, DropMomentSheet & PostcardViewerSheet)', () {
    testWidgets('ExploreV3View renders Live Postcards strip and DropMomentSheet archives into Diary', (tester) async {
      final controller = V3SocialController(seedDemoData: true);

      await tester.pumpWidget(
        ChangeNotifierProvider<V3SocialController>.value(
          value: controller,
          child: MaterialApp(
            theme: V3Palette.buildLightTheme(),
            home: Scaffold(
              body: ExploreV3View(
                onOpenTrip: () {},
                onOpenCommunity: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Live Postcards'), findsOneWidget);
      expect(find.text('Drop a\nMoment'), findsOneWidget);
      expect(find.textContaining('Anjuna Cliff'), findsOneWidget);

      // Tap Drop a Moment
      await tester.tap(find.text('Drop a\nMoment'));
      await tester.pumpAndSettle();

      expect(find.text('Drop a Live Postcard'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Spot Name'),
        'Morjim Quiet Dunes',
      );
      await tester.enterText(
        find.widgetWithText(TextField, '1-Line Micro-Note'),
        'Calm sea breeze at sunset',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Drop Postcard'));
      await tester.pumpAndSettle();

      // Appears in Live Postcards strip AND auto-archived into Goa Trip Diary
      expect(find.textContaining('Morjim Quiet Dunes'), findsOneWidget);
      final activeTripId = controller.activeUpcomingTrip!.id;
      expect(
        controller.diaryForTrip(activeTripId).any((d) => d.title == 'Morjim Quiet Dunes'),
        isTrue,
      );
    });

    testWidgets('PostcardViewerSheet marks moment viewed and saves spot to active trip Plan & Places', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      // Open Anjuna Cliff postcard
      await tester.tap(find.textContaining('Anjuna Cliff'));
      await tester.pumpAndSettle();

      expect(find.text('+ Save Spot to My Trip'), findsOneWidget);

      await tester.tap(find.text('+ Save Spot to My Trip'));
      await tester.pumpAndSettle();

      expect(find.text('Saved to My Trip ✓'), findsOneWidget);

      // Close viewer and verify spot is in Trips -> Plan & Places
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Trips'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Plan & Places'));
      await tester.pumpAndSettle();

      expect(find.text('Anjuna Cliff'), findsOneWidget);
    });
  });
}

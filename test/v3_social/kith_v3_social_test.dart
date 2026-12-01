import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/main_v3.dart';
import 'package:kith_app/v3_social/models/v3_models.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';
import 'package:kith_app/v3_social/theme/v3_palette.dart';
import 'package:kith_app/v3_social/views/home_v3_shell.dart';
import 'package:provider/provider.dart';

void main() {
  group('Kith v3 Social Isolated Architecture Tests', () {
    testWidgets('Smart Landing pins Goa Trip and toggles For Goa Trip vs General Feed', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      expect(find.text('Upcoming: Goa Trip • Open Diary & Expense Split'), findsOneWidget);
      expect(find.text('For Goa Trip'), findsOneWidget);
      expect(find.text('Explore All'), findsOneWidget);

      // Default context-aware feed shows Goa posts, hides Manali post
      await tester.scrollUntilVisible(
        find.text('Kakolem Beach cliff trail before 8 AM'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Kakolem Beach cliff trail before 8 AM'), findsOneWidget);
      expect(find.text('Layering checklist for Solang & Rohtang pass'), findsNothing);

      // Switch to Explore All
      await tester.tap(find.text('Explore All'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Layering checklist for Solang & Rohtang pass'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Layering checklist for Solang & Rohtang pass'), findsOneWidget);
    });

    testWidgets('Explore falls back to personalized feed when no upcoming trip exists', (tester) async {
      final controller = V3SocialController();
      controller.setHasActiveTripForTesting(false);

      await tester.pumpWidget(
        ChangeNotifierProvider<V3SocialController>.value(
          value: controller,
          child: MaterialApp(
            theme: V3Palette.buildLightTheme(),
            home: const HomeV3Shell(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Goa Trip • Open Diary & Expense Split'), findsNothing);
      expect(find.text('Explore trending destinations, saved places & travel stories'), findsOneWidget);
    });

    testWidgets('Communities view opens Goa Community with Place Guide Auto-Summary and Reddit voting', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Communities'));
      await tester.pumpAndSettle();
      expect(find.text('Goa Community'), findsOneWidget);

      await tester.tap(find.text('Goa Community'));
      await tester.pumpAndSettle();

      expect(find.text('Goa Place Guide'), findsOneWidget);
      expect(find.text('Packing'), findsOneWidget);
      expect(find.text('Places'), findsOneWidget);
      expect(find.text('Stays'), findsOneWidget);
      expect(find.text('Activities'), findsOneWidget);

      // Upvote first post
      final upvoteFinder = find.byIcon(Icons.arrow_upward_rounded);
      await tester.scrollUntilVisible(
        upvoteFinder,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(upvoteFinder.first);
      await tester.pumpAndSettle();
    });

    testWidgets('Trip Workspace switches Timeline & Diary, Split & Expenses (MoneyEngine), and Balances', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Trips'));
      await tester.pumpAndSettle();

      expect(find.text('Goa Trip ▾'), findsOneWidget);
      expect(find.text('Timeline'), findsOneWidget);
      expect(find.text('Plan & Places'), findsOneWidget);
      expect(find.text('Expenses'), findsOneWidget);
      expect(find.text('Balances'), findsOneWidget);
      expect(find.text('Landed at Mopa & picked up scooters'), findsOneWidget);

      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      expect(find.text('Assagao Boutique Villa (Advance)'), findsOneWidget);

      await tester.tap(find.text('Balances'));
      await tester.pumpAndSettle();
      expect(find.textContaining('pays'), findsWidgets);
    });

    testWidgets('Dual-Mode Profile switches Public Posts and Private Diary Vault', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();

      expect(find.text('KITH-DARPAN-09'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Private Diary Vault'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Public Posts'), findsOneWidget);
      expect(find.text('Private Diary Vault'), findsOneWidget);

      await tester.tap(find.text('Private Diary Vault'));
      await tester.pumpAndSettle();
      expect(find.text('Private memories visible only to you.'), findsOneWidget);
      expect(find.textContaining('Late night journal reflection'), findsOneWidget);
    });

    test('Public diary entry automatically routes into destination community', () {
      final controller = V3SocialController();
      final goaTrip = controller.trips.first;
      final beforeCount = controller.postsForCommunity('comm_goa').length;

      controller.addDiaryEntry(
        tripId: goaTrip.id,
        dayNumber: 2,
        title: 'Secret Palolem kayak cove',
        bodyNote: 'Rent kayaks at 7 AM for calm dolphins sighting.',
        visibility: DiaryVisibility.publicCommunity,
        publicTag: V3PostTag.hiddenGem,
      );

      final afterPosts = controller.postsForCommunity('comm_goa');
      expect(afterPosts.length, beforeCount + 1);
      expect(afterPosts.any((p) => p.title == 'Secret Palolem kayak cove'), isTrue);
    });
  });
}

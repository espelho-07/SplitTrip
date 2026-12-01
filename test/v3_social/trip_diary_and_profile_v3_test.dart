import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/main_v3.dart';
import 'package:kith_app/v3_social/models/v3_models.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';
import 'package:kith_app/v3_social/theme/v3_palette.dart';
import 'package:kith_app/v3_social/views/trip/trip_v3_workspace.dart';
import 'package:provider/provider.dart';

void main() {
  group('Kith v3 TripV3Workspace, Diary Visibility & Dual-Mode Profile Tests', () {
    test('Private Diary entry stays hidden from public community feed and appears in Private Vault', () {
      final controller = V3SocialController();
      final goaTrip = controller.trips.first;
      final beforeCommunityCount = controller.postsForCommunity('goa').length;

      final entry = controller.addDiaryEntry(
        tripId: goaTrip.id,
        dayNumber: 2,
        title: 'Midnight quiet reflection',
        bodyNote: 'Personal note kept completely private.',
        locationName: 'Assagao Balcony',
        visibility: DiaryVisibility.privateOnly,
      );

      expect(entry.linkedPostId, isNull);
      expect(controller.postsForCommunity('goa').length, beforeCommunityCount);
      expect(
        controller.privateDiaryVault.any((e) => e.id == entry.id),
        isTrue,
      );
      expect(
        controller.diaryForTrip(goaTrip.id).any((e) => e.id == entry.id),
        isTrue,
      );
    });

    test('Public to Community diary entry appears in both Trip Timeline and Goa Community feed', () {
      final controller = V3SocialController();
      final goaTrip = controller.trips.first;
      final beforeCommunityCount = controller.postsForCommunity('goa').length;

      final entry = controller.addDiaryEntry(
        tripId: goaTrip.id,
        dayNumber: 2,
        title: 'Butterfly Beach morning boat',
        bodyNote: 'Take a 7:30 AM fisherman boat from Palolem.',
        locationName: 'Butterfly Beach',
        visibility: DiaryVisibility.publicCommunity,
        publicTag: V3PostTag.hiddenGem,
      );

      expect(entry.linkedPostId, isNotNull);
      expect(controller.postsForCommunity('goa').length, beforeCommunityCount + 1);
      expect(
        controller.postsForCommunity('goa').any((p) => p.title == 'Butterfly Beach morning boat'),
        isTrue,
      );
      expect(
        controller.diaryForTrip(goaTrip.id).any((e) => e.id == entry.id),
        isTrue,
      );
    });

    testWidgets('TripV3Workspace switches smoothly between Timeline & Diary, Expenses & Split, and Balances', (tester) async {
      final controller = V3SocialController();

      await tester.pumpWidget(
        ChangeNotifierProvider<V3SocialController>.value(
          value: controller,
          child: MaterialApp(
            theme: V3Palette.buildLightTheme(),
            home: const TripV3Workspace(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Timeline'), findsOneWidget);
      expect(find.text('Plan & Places'), findsOneWidget);
      expect(find.text('Expenses'), findsOneWidget);
      expect(find.text('Balances'), findsOneWidget);
      expect(find.text('Landed at Mopa & picked up scooters'), findsOneWidget);

      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      expect(find.text('Assagao Boutique Villa (Advance)'), findsOneWidget);
      expect(find.textContaining('paid of'), findsOneWidget);

      await tester.tap(find.text('Balances'));
      await tester.pumpAndSettle();
      expect(find.textContaining('pays'), findsWidgets);
    });

    testWidgets('ProfileV3View adds friend by Kith ID and displays Private Diary Vault', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Friend by Kith ID'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'KITH-MEERA-88');
      await tester.tap(find.text('Add Friend'));
      await tester.pumpAndSettle();

      expect(find.text('3'), findsOneWidget); // Friends count incremented 2 -> 3

      await tester.scrollUntilVisible(
        find.text('Private Diary Vault'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Private Diary Vault'));
      await tester.pumpAndSettle();
      expect(find.text('Private memories visible only to you.'), findsOneWidget);
    });
  });
}

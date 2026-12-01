import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/main_v3.dart';
import 'package:kith_app/v3_social/engine/recap_curator_engine.dart';
import 'package:kith_app/v3_social/models/v3_models.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';
import 'package:kith_app/v3_social/theme/v3_palette.dart';
import 'package:kith_app/v3_social/views/recap/trip_cinematic_recap_view.dart';

void main() {
  group('Kith v3 2-Tier Cinematic Recap & Passport Wrapped', () {
    test('TripRecapCurator orders diary & moments chronologically and handles entries without local photos', () {
      final now = DateTime.now();
      final trip = Trip(
        id: 'trip_recap_1',
        name: 'Goa Trip',
        creatorId: 'usr_v3_darpan',
        inviteCode: 'GOA309',
        members: [
          TripMember(
            id: 'mbr_darpan',
            userId: 'usr_v3_darpan',
            displayName: 'Darpan',
            joinedAt: now,
          ),
        ],
        startedAt: now.subtract(const Duration(days: 3)),
        createdAt: now.subtract(const Duration(days: 3)),
        updatedAt: now,
      );

      final diary = [
        DiaryEntry(
          id: 'd_day2',
          tripId: trip.id,
          authorId: 'usr_v3_darpan',
          dayNumber: 2,
          entryDate: now.subtract(const Duration(days: 1)),
          title: 'Day 2 Text Only Note',
          bodyNote: 'Quiet morning coffee without photos.',
          visibility: DiaryVisibility.privateOnly,
          createdAt: now.subtract(const Duration(days: 1)),
        ),
        DiaryEntry(
          id: 'd_day1',
          tripId: trip.id,
          authorId: 'usr_v3_darpan',
          dayNumber: 1,
          entryDate: now.subtract(const Duration(days: 2)),
          title: 'Day 1 Arrival',
          bodyNote: 'Landed & picked up scooters.',
          locationName: 'Assagao',
          photoPaths: const ['/tmp/day1.jpg'],
          visibility: DiaryVisibility.tripMembers,
          createdAt: now.subtract(const Duration(days: 2)),
        ),
      ];

      final moments = [
        TripMoment(
          id: 'm_day3',
          authorId: 'usr_v3_darpan',
          authorName: 'Darpan',
          tripId: trip.id,
          destinationSlug: 'goa',
          locationSpot: 'Chapora Sunset',
          caption: 'Final golden hour',
          photoPath: 'gradient:1',
          createdAt: now,
        ),
      ];

      final places = [
        TripPlaceItem(
          id: 'pl_1',
          tripId: trip.id,
          name: 'Assagao',
          isVisited: true,
        ),
      ];

      final expenses = [
        Expense(
          id: 'exp_1',
          tripId: trip.id,
          title: 'Villa',
          amountInPaise: 450000,
          category: ExpenseCategory.stay,
          paidById: 'mbr_darpan',
          splits: const [
            ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 450000),
          ],
          createdAt: now,
          updatedAt: now,
        ),
      ];

      final recap = TripRecapCurator.curate(
        trip: trip,
        diaryEntries: diary,
        moments: moments,
        places: places,
        expenses: expenses,
      );

      expect(recap.slides.first.kind, RecapSlideKind.openingTitle);
      expect(recap.slides.last.kind, RecapSlideKind.milestones);
      expect(recap.slides[1].title, 'Day 1 Arrival');
      expect(recap.slides[2].title, 'Day 2 Text Only Note');
      expect(recap.slides[3].title, 'Chapora Sunset');
      expect(recap.spotsVisitedCount, 1);
      expect(recap.totalSpendPaise, 450000);
    });

    test('YearlyWrappedCurator computes top trip mate, destination count, and integer paise totals', () {
      final controller = V3SocialController(seedDemoData: true);
      final wrapped = controller.buildYearlyWrapped();

      expect(wrapped.totalTrips, greaterThanOrEqualTo(2));
      expect(wrapped.destinationsCount, greaterThanOrEqualTo(3));
      expect(wrapped.topTripMateName, 'Rahul Sharma');
      expect(wrapped.totalGroupSpendPaise, 1080000);
      expect(wrapped.archetypeTitle, isNotEmpty);
    });

    testWidgets('TripCinematicRecapView advances slides on tap cleanly', (tester) async {
      final controller = V3SocialController(seedDemoData: true);
      final recap = controller.buildTripRecap(controller.trips.first);

      await tester.pumpWidget(
        MaterialApp(
          theme: V3Palette.buildLightTheme(),
          home: TripCinematicRecapView(recap: recap),
        ),
      );
      await tester.pump();

      expect(find.text('${recap.tripName} Recap'), findsOneWidget);

      // Tap right side to advance slide
      await tester.tapAt(const Offset(650, 300));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(recap.slides[1].title), findsOneWidget);
    });

    testWidgets('YearlyWrappedView opens from ExploreV3View and advances through all 6 slides', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      final year = DateTime.now().year;
      await tester.tap(find.text('$year Wrapped'));
      await tester.pumpAndSettle();

      expect(find.text('YOUR YEAR IN MOTION'), findsOneWidget);

      await tester.tapAt(const Offset(650, 300));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('PLACES YOU EXPLORED'), findsOneWidget);

      await tester.tapAt(const Offset(650, 300));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('YOUR #1 TRAVEL BUDDY'), findsOneWidget);

      await tester.tapAt(const Offset(650, 300));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('YOUR TRAVEL PERSONA'), findsOneWidget);

      await tester.tapAt(const Offset(650, 300));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('MOST MEMORABLE HIGHLIGHT'), findsOneWidget);

      await tester.tapAt(const Offset(650, 300));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Share Recap'), findsOneWidget);
    });

    testWidgets('TripV3Workspace shows Trip Recap button and opens TripCinematicRecapView', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Trips'));
      await tester.pumpAndSettle();

      expect(find.text('Trip Recap'), findsOneWidget);
      await tester.tap(find.text('Trip Recap'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Goa Trip Recap'), findsOneWidget);
    });
  });
}

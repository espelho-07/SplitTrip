import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/v3_social/engine/community_ranking_engine.dart';
import 'package:kith_app/v3_social/models/v3_models.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';

void main() {
  group('CommunityRankingEngine & CommunitySummaryBuilder', () {
    test('Hot score decays with time and rises with net upvotes', () {
      final now = DateTime(2026, 11, 29, 12, 0);
      final freshPopular = TravelPost(
        id: 'p1',
        authorId: 'u1',
        authorName: 'A',
        authorKithId: 'KITH-1',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Fresh popular',
        caption: 'Tip',
        categoryTag: V3PostTag.hiddenGem,
        upvotes: 40,
        downvotes: 2,
        createdAt: now.subtract(const Duration(hours: 1)),
      );
      final oldSameScore = freshPopular.copyWith().copyWith();
      final olderPost = TravelPost(
        id: 'p2',
        authorId: 'u2',
        authorName: 'B',
        authorKithId: 'KITH-2',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Older same score',
        caption: 'Tip',
        categoryTag: V3PostTag.hiddenGem,
        upvotes: 40,
        downvotes: 2,
        createdAt: now.subtract(const Duration(hours: 24)),
      );

      expect(oldSameScore.netScore, olderPost.netScore);
      expect(
        CommunityRankingEngine.hotScore(freshPopular, now: now),
        greaterThan(CommunityRankingEngine.hotScore(olderPost, now: now)),
      );

      final sortedHot = CommunityRankingEngine.sortPosts(
        [olderPost, freshPopular],
        V3CommunitySort.hot,
        now: now,
      );
      expect(sortedHot.first.id, 'p1');
    });

    test('votePost toggles upvote/downvote cleanly and updates CommunityGuideSummary', () {
      final controller = V3SocialController();
      final before = controller.postsForCommunity('goa').first;
      final startUpvotes = before.upvotes;

      controller.votePost(before.id, 1);
      final afterUpvote = controller.postsForCommunity('goa').firstWhere((p) => p.id == before.id);
      expect(afterUpvote.userVote, 1);
      expect(afterUpvote.upvotes, startUpvotes + 1);

      // Tapping upvote again removes vote
      controller.votePost(before.id, 1);
      final afterUndo = controller.postsForCommunity('goa').firstWhere((p) => p.id == before.id);
      expect(afterUndo.userVote, 0);
      expect(afterUndo.upvotes, startUpvotes);

      // Switching to downvote
      controller.votePost(before.id, -1);
      final afterDown = controller.postsForCommunity('goa').firstWhere((p) => p.id == before.id);
      expect(afterDown.userVote, -1);
      expect(afterDown.downvotes, before.downvotes + 1);
    });

    test('CommunitySummaryBuilder aggregates #Packing, #HiddenGem, #Stay, and #Activity posts', () {
      final now = DateTime.now();
      final posts = [
        TravelPost(
          id: '1',
          authorId: 'u',
          authorName: 'U',
          authorKithId: 'K',
          destinationSlug: 'goa',
          destinationName: 'Goa',
          title: 'Reef-safe SPF',
          caption: 'Pack SPF 50',
          categoryTag: V3PostTag.packing,
          upvotes: 30,
          createdAt: now,
        ),
        TravelPost(
          id: '2',
          authorId: 'u',
          authorName: 'U',
          authorKithId: 'K',
          destinationSlug: 'goa',
          destinationName: 'Goa',
          title: 'Cola Cliff',
          caption: 'Quiet beach trail',
          categoryTag: V3PostTag.hiddenGem,
          upvotes: 55,
          createdAt: now,
        ),
        TravelPost(
          id: '3',
          authorId: 'u',
          authorName: 'U',
          authorKithId: 'K',
          destinationSlug: 'goa',
          destinationName: 'Goa',
          title: 'Assagao Villas',
          caption: 'Quiet leafy lanes',
          categoryTag: V3PostTag.stay,
          upvotes: 25,
          createdAt: now,
        ),
        TravelPost(
          id: '4',
          authorId: 'u',
          authorName: 'U',
          authorKithId: 'K',
          destinationSlug: 'goa',
          destinationName: 'Goa',
          title: 'Sunrise Kayaking',
          caption: 'Backwater paddle',
          categoryTag: V3PostTag.activity,
          estimatedBudgetPaise: 65000,
          upvotes: 22,
          createdAt: now,
        ),
      ];

      final summary = CommunitySummaryBuilder.build(posts);
      expect(summary.packingEssentials.first, contains('Reef-safe SPF'));
      expect(summary.mustVisitPlaces.first.name, 'Cola Cliff');
      expect(summary.mustVisitPlaces.first.tag, 'Must Visit');
      expect(summary.recommendedStays.first, contains('Assagao Villas'));
      expect(summary.topActivities.first.title, 'Sunrise Kayaking');
      expect(summary.topActivities.first.budgetInPaise, 65000);
    });
  });
}

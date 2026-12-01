import 'dart:math' as math;
import '../models/v3_models.dart';

/// Reddit-style Hot & Top ranking engine for Kith v3 destination feeds.
class CommunityRankingEngine {
  CommunityRankingEngine._();

  /// Computes Reddit-style time-decayed hot score:
  /// `(upvotes - downvotes) / pow(hoursSincePost + 2, 1.5)`.
  static double hotScore(TravelPost post, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final diffMinutes = ref.difference(post.createdAt).inMinutes;
    final hoursSincePost = math.max(0.0, diffMinutes / 60.0);
    return (post.upvotes - post.downvotes) / math.pow(hoursSincePost + 2.0, 1.5);
  }

  /// Sorts [posts] deterministically by [sort] (`Hot`, `Top`, or `New`).
  static List<TravelPost> sortPosts(
    List<TravelPost> posts,
    V3CommunitySort sort, {
    DateTime? now,
  }) {
    final sorted = List<TravelPost>.from(posts);
    switch (sort) {
      case V3CommunitySort.hot:
        sorted.sort((a, b) {
          final cmp = hotScore(b, now: now).compareTo(hotScore(a, now: now));
          return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
        });
        break;
      case V3CommunitySort.top:
        sorted.sort((a, b) {
          final cmp = b.netScore.compareTo(a.netScore);
          return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
        });
        break;
      case V3CommunitySort.newest:
        sorted.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        break;
    }
    return sorted;
  }
}

/// Automatically aggregates top-upvoted `#Packing`, `#HiddenGem`, `#Stay`, and
/// `#Activity` posts in a community into a structured [CommunityGuideSummary].
class CommunitySummaryBuilder {
  CommunitySummaryBuilder._();

  static CommunityGuideSummary build(List<TravelPost> communityPosts) {
    final byTop = CommunityRankingEngine.sortPosts(
      communityPosts,
      V3CommunitySort.top,
    );

    final packingEssentials = byTop
        .where((p) => p.categoryTag == V3PostTag.packing)
        .take(4)
        .map((p) => '${p.title}: ${p.caption}')
        .toList();

    final mustVisitPlaces = byTop
        .where((p) => p.categoryTag == V3PostTag.hiddenGem)
        .take(4)
        .map((p) => PlaceRecommendation(
              name: p.title,
              tag: p.netScore >= 40 ? 'Must Visit' : 'Hidden Gem',
              shortTip: p.caption,
            ))
        .toList();

    final recommendedStays = byTop
        .where((p) => p.categoryTag == V3PostTag.stay)
        .take(4)
        .map((p) => '${p.title} — ${p.caption}')
        .toList();

    final topActivities = byTop
        .where((p) =>
            p.categoryTag == V3PostTag.activity ||
            p.categoryTag == V3PostTag.food)
        .take(4)
        .map((p) => ActivityTip(
              title: p.title,
              budgetInPaise: p.estimatedBudgetPaise ?? 0,
            ))
        .toList();

    return CommunityGuideSummary(
      packingEssentials: packingEssentials,
      mustVisitPlaces: mustVisitPlaces,
      recommendedStays: recommendedStays,
      topActivities: topActivities,
    );
  }
}

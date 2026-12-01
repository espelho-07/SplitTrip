import 'dart:ui' show Offset;
import '../../core/utils/date_formatter.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/trip.dart';
import '../models/v3_models.dart';

enum RecapSlideKind {
  openingTitle,
  memorySlide,
  milestones,
}

class RecapSlide {
  final String id;
  final RecapSlideKind kind;
  final int dayNumber;
  final String title;
  final String subtitle;
  final String? locationLabel;
  final String? photoPath;
  final int score;
  final double kenBurnsStartScale;
  final double kenBurnsEndScale;
  final Offset kenBurnsPanOffset;

  const RecapSlide({
    required this.id,
    required this.kind,
    this.dayNumber = 1,
    required this.title,
    required this.subtitle,
    this.locationLabel,
    this.photoPath,
    this.score = 0,
    this.kenBurnsStartScale = 1.0,
    this.kenBurnsEndScale = 1.08,
    this.kenBurnsPanOffset = const Offset(10, -8),
  });
}

class CinematicTripRecap {
  final String tripId;
  final String tripName;
  final String emoji;
  final String dateRangeLabel;
  final int totalDays;
  final int spotsVisitedCount;
  final int memoriesCount;
  final int totalSpendPaise;
  final String currencyCode;
  final List<RecapSlide> slides;

  const CinematicTripRecap({
    required this.tripId,
    required this.tripName,
    required this.emoji,
    required this.dateRangeLabel,
    required this.totalDays,
    required this.spotsVisitedCount,
    required this.memoriesCount,
    required this.totalSpendPaise,
    this.currencyCode = 'INR',
    required this.slides,
  });
}

class YearlyTravelWrapped {
  final int year;
  final int totalTrips;
  final int destinationsCount;
  final List<String> destinations;
  final String topTripMateName;
  final int topTripMateSharedCount;
  final String archetypeTitle;
  final String archetypeSubtitle;
  final String highlightTitle;
  final String highlightSubtitle;
  final String? highlightPhotoPath;
  final int totalGroupSpendPaise;
  final int totalMemoriesCount;
  final List<TripGeoPin> pins;

  const YearlyTravelWrapped({
    required this.year,
    required this.totalTrips,
    required this.destinationsCount,
    required this.destinations,
    required this.topTripMateName,
    required this.topTripMateSharedCount,
    required this.archetypeTitle,
    required this.archetypeSubtitle,
    required this.highlightTitle,
    required this.highlightSubtitle,
    this.highlightPhotoPath,
    required this.totalGroupSpendPaise,
    required this.totalMemoriesCount,
    required this.pins,
  });
}

/// Auto-curates a chronological, scored [CinematicTripRecap] for a single trip.
class TripRecapCurator {
  TripRecapCurator._();

  static CinematicTripRecap curate({
    required Trip trip,
    required List<DiaryEntry> diaryEntries,
    required List<TripMoment> moments,
    required List<TripPlaceItem> places,
    required List<Expense> expenses,
  }) {
    final tripDiary = diaryEntries.where((d) => d.tripId == trip.id).toList();
    final tripMoments = moments.where((m) => m.tripId == trip.id).toList();
    final visitedPlaces = places
        .where((p) => p.tripId == trip.id && p.isVisited)
        .toList();

    final candidates = <_ScoredSlideCandidate>[];

    for (final d in tripDiary) {
      final hasRealPhoto = d.photoPaths.any(
        (p) => p.contains('/') || p.contains('\\') || p.startsWith('http'),
      );
      final hasAnyPhoto = d.photoPaths.isNotEmpty;
      final hasLocation = d.locationName?.trim().isNotEmpty == true;
      final score = (hasRealPhoto ? 40 : (hasAnyPhoto ? 20 : 5)) +
          (hasLocation ? 15 : 0) +
          (d.bodyNote.length > 30 ? 15 : 5);
      candidates.add(
        _ScoredSlideCandidate(
          dayNumber: d.dayNumber,
          createdAt: d.createdAt,
          score: score,
          slide: RecapSlide(
            id: 'recap_d_${d.id}',
            kind: RecapSlideKind.memorySlide,
            dayNumber: d.dayNumber,
            title: d.title,
            subtitle: d.bodyNote.isNotEmpty ? d.bodyNote : d.title,
            locationLabel: d.locationName,
            photoPath: d.photoPaths.firstOrNull ?? 'gradient:${d.dayNumber % 4}',
            score: score,
            kenBurnsPanOffset: d.dayNumber.isEven
                ? const Offset(-12, -8)
                : const Offset(12, -8),
          ),
        ),
      );
    }

    for (final m in tripMoments) {
      final isDuplicateDiary = tripDiary.any(
        (d) => d.title.toLowerCase() == m.locationSpot.toLowerCase(),
      );
      if (isDuplicateDiary) continue;
      final computedDay =
          (m.createdAt.difference(trip.startedAt).inDays + 1).clamp(1, 365);
      final hasRealPhoto =
          m.photoPath.contains('/') || m.photoPath.contains('\\') || m.photoPath.startsWith('http');
      final score = (hasRealPhoto ? 38 : 22) + 15;
      candidates.add(
        _ScoredSlideCandidate(
          dayNumber: computedDay,
          createdAt: m.createdAt,
          score: score,
          slide: RecapSlide(
            id: 'recap_m_${m.id}',
            kind: RecapSlideKind.memorySlide,
            dayNumber: computedDay,
            title: m.locationSpot,
            subtitle: m.caption,
            locationLabel: m.locationSpot,
            photoPath: m.photoPath,
            score: score,
            kenBurnsPanOffset: const Offset(10, 8),
          ),
        ),
      );
    }

    // Sort chronologically first, then keep top 8 highlights in chronological order
    candidates.sort((a, b) {
      final dayCmp = a.dayNumber.compareTo(b.dayNumber);
      if (dayCmp != 0) return dayCmp;
      return a.createdAt.compareTo(b.createdAt);
    });

    final selected = candidates.length <= 8
        ? candidates
        : (([...candidates]..sort((a, b) => b.score.compareTo(a.score)))
              .take(8)
              .toList()
            ..sort((a, b) {
              final dayCmp = a.dayNumber.compareTo(b.dayNumber);
              return dayCmp != 0
                  ? dayCmp
                  : a.createdAt.compareTo(b.createdAt);
            }));

    final totalDays = (candidates.isNotEmpty
            ? candidates.map((c) => c.dayNumber).reduce((a, b) => a > b ? a : b)
            : 1)
        .clamp(1, 365);

    final totalSpendPaise =
        expenses.fold<int>(0, (sum, e) => sum + e.amountInPaise);

    final slides = <RecapSlide>[
      RecapSlide(
        id: 'recap_open_${trip.id}',
        kind: RecapSlideKind.openingTitle,
        dayNumber: 1,
        title: '${trip.name} Recap',
        subtitle: DateFormatter.formatTripDateRange(
          trip.startedAt,
          trip.completedAt,
        ),
        locationLabel: DestinationGeoLookup.resolve(trip.name).label,
        photoPath: 'gradient:${trip.coverGradientIndex}',
      ),
      for (final item in selected) item.slide,
      RecapSlide(
        id: 'recap_end_${trip.id}',
        kind: RecapSlideKind.milestones,
        dayNumber: totalDays,
        title: 'Trip Milestones',
        subtitle:
            '$totalDays Days • ${visitedPlaces.length} Spots Visited • ${selected.length} Memories',
        photoPath: 'gradient:0',
      ),
    ];

    return CinematicTripRecap(
      tripId: trip.id,
      tripName: trip.name,
      emoji: trip.emoji,
      dateRangeLabel: DateFormatter.formatTripDateRange(
        trip.startedAt,
        trip.completedAt,
      ),
      totalDays: totalDays,
      spotsVisitedCount: visitedPlaces.length,
      memoriesCount: selected.length,
      totalSpendPaise: totalSpendPaise,
      currencyCode: trip.currencyCode,
      slides: slides,
    );
  }
}

class _ScoredSlideCandidate {
  final int dayNumber;
  final DateTime createdAt;
  final int score;
  final RecapSlide slide;

  const _ScoredSlideCandidate({
    required this.dayNumber,
    required this.createdAt,
    required this.score,
    required this.slide,
  });
}

/// Aggregates a full year's trips, friends, memories, and MoneyEngine paise totals
/// into a Spotify Wrapped-style [YearlyTravelWrapped].
class YearlyWrappedCurator {
  YearlyWrappedCurator._();

  static YearlyTravelWrapped curate({
    required int year,
    required String currentUserId,
    required List<Trip> trips,
    required List<DiaryEntry> diaryEntries,
    required List<TripMoment> moments,
    required List<TravelerFriend> friends,
    required Map<String, List<Expense>> expensesByTrip,
    required List<TripGeoPin> pins,
  }) {
    final yearTrips = trips
        .where((t) => t.startedAt.year == year || t.createdAt.year == year)
        .toList();
    final activeSet = yearTrips.isNotEmpty ? yearTrips : trips;

    final destSet = <String>{};
    for (final t in activeSet) {
      destSet.add(DestinationGeoLookup.resolve(t.name).label);
    }
    for (final p in pins) {
      destSet.add(p.destinationName);
    }

    // Count shared trips per non-self member across trips + friend metadata
    final mateCounts = <String, int>{};
    final mateNames = <String, String>{};
    for (final f in friends) {
      mateCounts[f.displayName.split(' ').first] = f.sharedTripsCount;
      mateNames[f.displayName.split(' ').first] = f.displayName;
    }
    for (final t in activeSet) {
      for (final m in t.members) {
        if (m.userId == currentUserId || m.id == 'mbr_darpan') continue;
        final key = m.displayName.split(' ').first;
        mateCounts[key] = (mateCounts[key] ?? 0) + 1;
        mateNames.putIfAbsent(key, () => m.displayName);
      }
    }

    String topMate = 'Solo Explorer';
    int topMateCount = 0;
    mateCounts.forEach((key, count) {
      if (count > topMateCount) {
        topMateCount = count;
        topMate = mateNames[key] ?? key;
      }
    });

    int totalGroupSpendPaise = 0;
    for (final t in activeSet) {
      final exps = expensesByTrip[t.id] ?? const [];
      totalGroupSpendPaise +=
          exps.fold<int>(0, (sum, e) => sum + e.amountInPaise);
    }

    // Archetype inference from visited destinations
    final lowerDests = destSet.map((d) => d.toLowerCase()).join(' ');
    final (archetypeTitle, archetypeSubtitle) =
        lowerDests.contains('manali') || lowerDests.contains('spiti')
            ? (
                'Mountain Nomad',
                'High passes, pine trails & calm homestay mornings.'
              )
            : lowerDests.contains('goa') || lowerDests.contains('kerala')
                ? (
                    'Coastal Explorer',
                    'Sunrise coves, scooter loops & unhurried sunsets.'
                  )
                : (
                    'Weekend Wanderer',
                    'Spontaneous escapes & fair group memories.'
                  );

    // Pick highlight memory
    String highlightTitle = 'Golden Hour on the Road';
    String highlightSubtitle = 'Memories captured with your travel crew.';
    String? highlightPhotoPath = 'gradient:1';
    if (diaryEntries.isNotEmpty) {
      final best = diaryEntries.firstWhere(
        (d) => d.photoPaths.isNotEmpty,
        orElse: () => diaryEntries.first,
      );
      highlightTitle = best.title;
      highlightSubtitle = best.bodyNote.isNotEmpty ? best.bodyNote : best.title;
      highlightPhotoPath = best.photoPaths.firstOrNull ?? 'gradient:1';
    } else if (moments.isNotEmpty) {
      highlightTitle = moments.first.locationSpot;
      highlightSubtitle = moments.first.caption;
      highlightPhotoPath = moments.first.photoPath;
    }

    return YearlyTravelWrapped(
      year: year,
      totalTrips: activeSet.length,
      destinationsCount: destSet.length,
      destinations: destSet.toList(),
      topTripMateName: topMate,
      topTripMateSharedCount: topMateCount,
      archetypeTitle: archetypeTitle,
      archetypeSubtitle: archetypeSubtitle,
      highlightTitle: highlightTitle,
      highlightSubtitle: highlightSubtitle,
      highlightPhotoPath: highlightPhotoPath,
      totalGroupSpendPaise: totalGroupSpendPaise,
      totalMemoriesCount: diaryEntries.length + moments.length,
      pins: pins,
    );
  }
}

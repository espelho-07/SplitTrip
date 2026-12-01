enum V3PostTag {
  packing('#Packing', 'Packing'),
  hiddenGem('#HiddenGem', 'Places'),
  stay('#Stay', 'Stays'),
  food('#Food', 'Food'),
  activity('#Activity', 'Activities'),
  story('#Story', 'Stories');

  final String hashtag;
  final String shortLabel;
  const V3PostTag(this.hashtag, this.shortLabel);

  static V3PostTag fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'packing':
      case '#packing':
        return V3PostTag.packing;
      case 'hiddengem':
      case 'hidden_gem':
      case '#hiddengem':
        return V3PostTag.hiddenGem;
      case 'stay':
      case '#stay':
        return V3PostTag.stay;
      case 'food':
      case '#food':
        return V3PostTag.food;
      case 'activity':
      case '#activity':
        return V3PostTag.activity;
      case 'story':
      case '#story':
      default:
        return V3PostTag.story;
    }
  }
}

enum DiaryVisibility {
  privateOnly('Private', 'Private Diary', 'Only visible in your Private Vault'),
  tripMembers('Trip Only', 'Trip Friends', 'Shared with this trip\'s mates'),
  publicCommunity('Public', 'Publish to Community', 'Published to destination community');

  final String badgeLabel;
  final String pickerLabel;
  final String description;
  const DiaryVisibility(this.badgeLabel, this.pickerLabel, this.description);

  static DiaryVisibility fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'tripmembers':
      case 'trip_members':
      case 'trip_friends':
        return DiaryVisibility.tripMembers;
      case 'publiccommunity':
      case 'public_community':
      case 'public':
        return DiaryVisibility.publicCommunity;
      case 'privateonly':
      case 'private_only':
      case 'private_diary':
      default:
        return DiaryVisibility.privateOnly;
    }
  }
}

enum TravelerFriendStatus {
  following,
  friend,
  pending;

  static TravelerFriendStatus fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'friend':
        return TravelerFriendStatus.friend;
      case 'pending':
        return TravelerFriendStatus.pending;
      case 'following':
      default:
        return TravelerFriendStatus.following;
    }
  }
}

enum V3FeedMode {
  forActiveTrip,
  exploreAll,
}

enum V3CommunitySort {
  hot('Hot'),
  top('Top'),
  newest('New');

  final String label;
  const V3CommunitySort(this.label);
}

class PlaceRecommendation {
  final String name;
  final String tag; // 'Hidden Gem' or 'Must Visit'
  final String shortTip;

  const PlaceRecommendation({
    required this.name,
    required this.tag,
    required this.shortTip,
  });
}

class ActivityTip {
  final String title;
  final int budgetInPaise;

  const ActivityTip({
    required this.title,
    required this.budgetInPaise,
  });
}

class CommunityGuideSummary {
  final List<String> packingEssentials;
  final List<PlaceRecommendation> mustVisitPlaces;
  final List<String> recommendedStays;
  final List<ActivityTip> topActivities;

  const CommunityGuideSummary({
    this.packingEssentials = const [],
    this.mustVisitPlaces = const [],
    this.recommendedStays = const [],
    this.topActivities = const [],
  });

  int get totalItems =>
      packingEssentials.length +
      mustVisitPlaces.length +
      recommendedStays.length +
      topActivities.length;
}

class DestinationCommunity {
  final String id;
  final String slug;
  final String name;
  final String region;
  final String tagline;
  final int coverGradientIndex;
  final int memberCount;
  final int postCount;
  final bool isJoined;
  final CommunityGuideSummary summary;

  const DestinationCommunity({
    required this.id,
    required this.slug,
    required this.name,
    this.region = 'India',
    this.tagline = '',
    this.coverGradientIndex = 0,
    required this.memberCount,
    this.postCount = 0,
    this.isJoined = false,
    this.summary = const CommunityGuideSummary(),
  });

  DestinationCommunity copyWith({
    int? memberCount,
    int? postCount,
    bool? isJoined,
    CommunityGuideSummary? summary,
  }) {
    return DestinationCommunity(
      id: id,
      slug: slug,
      name: name,
      region: region,
      tagline: tagline,
      coverGradientIndex: coverGradientIndex,
      memberCount: memberCount ?? this.memberCount,
      postCount: postCount ?? this.postCount,
      isJoined: isJoined ?? this.isJoined,
      summary: summary ?? this.summary,
    );
  }
}

class TravelPost {
  final String id;
  final String authorId;
  final String authorName;
  final String authorKithId;
  final String destinationSlug;
  final String destinationName;
  final String title;
  final String caption;
  final List<String> photoPaths;
  final V3PostTag categoryTag;
  final int upvotes;
  final int downvotes;
  final int userVote; // 1, -1, or 0
  final bool isSaved;
  final int? estimatedBudgetPaise;
  final DateTime createdAt;

  const TravelPost({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.authorKithId,
    required this.destinationSlug,
    required this.destinationName,
    required this.title,
    required this.caption,
    this.photoPaths = const [],
    required this.categoryTag,
    this.upvotes = 1,
    this.downvotes = 0,
    this.userVote = 0,
    this.isSaved = false,
    this.estimatedBudgetPaise,
    required this.createdAt,
  });

  int get netScore => upvotes - downvotes;

  TravelPost copyWith({
    int? upvotes,
    int? downvotes,
    int? userVote,
    bool? isSaved,
    List<String>? photoPaths,
  }) {
    return TravelPost(
      id: id,
      authorId: authorId,
      authorName: authorName,
      authorKithId: authorKithId,
      destinationSlug: destinationSlug,
      destinationName: destinationName,
      title: title,
      caption: caption,
      photoPaths: photoPaths ?? this.photoPaths,
      categoryTag: categoryTag,
      upvotes: upvotes ?? this.upvotes,
      downvotes: downvotes ?? this.downvotes,
      userVote: userVote ?? this.userVote,
      isSaved: isSaved ?? this.isSaved,
      estimatedBudgetPaise: estimatedBudgetPaise,
      createdAt: createdAt,
    );
  }
}

class DiaryEntry {
  final String id;
  final String tripId;
  final String authorId;
  final String authorName;
  final int dayNumber;
  final DateTime entryDate;
  final String title;
  final String bodyNote;
  final String? locationName;
  final List<String> photoPaths;
  final DiaryVisibility visibility;
  final String? linkedPostId;
  final bool isQueuedOffline;
  final DateTime createdAt;

  const DiaryEntry({
    required this.id,
    required this.tripId,
    required this.authorId,
    this.authorName = 'Darpan',
    required this.dayNumber,
    required this.entryDate,
    required this.title,
    required this.bodyNote,
    this.locationName,
    this.photoPaths = const [],
    required this.visibility,
    this.linkedPostId,
    this.isQueuedOffline = false,
    required this.createdAt,
  });

  DiaryEntry copyWith({List<String>? photoPaths, bool? isQueuedOffline}) {
    return DiaryEntry(
      id: id,
      tripId: tripId,
      authorId: authorId,
      authorName: authorName,
      dayNumber: dayNumber,
      entryDate: entryDate,
      title: title,
      bodyNote: bodyNote,
      locationName: locationName,
      photoPaths: photoPaths ?? this.photoPaths,
      visibility: visibility,
      linkedPostId: linkedPostId,
      isQueuedOffline: isQueuedOffline ?? this.isQueuedOffline,
      createdAt: createdAt,
    );
  }
}

class TravelerFriend {
  final String userId;
  final String kithId;
  final String displayName;
  final String? avatarUrl;
  final TravelerFriendStatus status;
  final int sharedTripsCount;

  const TravelerFriend({
    required this.userId,
    required this.kithId,
    required this.displayName,
    this.avatarUrl,
    this.status = TravelerFriendStatus.friend,
    this.sharedTripsCount = 0,
  });
}

class V3TravelerProfile {
  final String userId;
  final String displayName;
  final String kithId;
  final String bio;
  final String homeCity;
  final List<String> visitedPlaces;
  final int followersCount;
  final int followingCount;

  const V3TravelerProfile({
    required this.userId,
    required this.displayName,
    required this.kithId,
    required this.bio,
    this.homeCity = 'Mumbai',
    required this.visitedPlaces,
    required this.followersCount,
    required this.followingCount,
  });

  V3TravelerProfile copyWith({
    String? displayName,
    String? bio,
    String? homeCity,
  }) {
    return V3TravelerProfile(
      userId: userId,
      displayName: displayName ?? this.displayName,
      kithId: kithId,
      bio: bio ?? this.bio,
      homeCity: homeCity ?? this.homeCity,
      visitedPlaces: visitedPlaces,
      followersCount: followersCount,
      followingCount: followingCount,
    );
  }
}

class TripGeoPin {
  final String tripId;
  final String tripName;
  final String destinationSlug;
  final String destinationName;
  final double lat;
  final double lng;
  final String dateLabel;
  final List<String> photoPaths;
  final int memoryCount;
  final bool isCompleted;

  const TripGeoPin({
    required this.tripId,
    required this.tripName,
    required this.destinationSlug,
    required this.destinationName,
    required this.lat,
    required this.lng,
    required this.dateLabel,
    this.photoPaths = const [],
    this.memoryCount = 0,
    this.isCompleted = false,
  });
}

class TripStayPlan {
  final String id;
  final String tripId;
  final String stayName;
  final String area;
  final String checkInLabel;
  final String checkOutLabel;
  final String bookingNote;

  const TripStayPlan({
    required this.id,
    required this.tripId,
    required this.stayName,
    required this.area,
    required this.checkInLabel,
    required this.checkOutLabel,
    this.bookingNote = '',
  });
}

class TripPlaceItem {
  final String id;
  final String tripId;
  final String name;
  final String shortTip;
  final bool isVisited;
  final String? sourceCommunitySlug;

  const TripPlaceItem({
    required this.id,
    required this.tripId,
    required this.name,
    this.shortTip = '',
    this.isVisited = false,
    this.sourceCommunitySlug,
  });

  TripPlaceItem copyWith({bool? isVisited}) {
    return TripPlaceItem(
      id: id,
      tripId: tripId,
      name: name,
      shortTip: shortTip,
      isVisited: isVisited ?? this.isVisited,
      sourceCommunitySlug: sourceCommunitySlug,
    );
  }
}

class DestinationGeoLookup {
  static const Map<String, ({double lat, double lng, String label})> _coords = {
    'goa': (lat: 15.2993, lng: 74.1240, label: 'Goa'),
    'manali': (lat: 32.2432, lng: 77.1892, label: 'Manali'),
    'spiti-valley': (lat: 32.2461, lng: 78.0349, label: 'Spiti Valley'),
    'spiti': (lat: 32.2461, lng: 78.0349, label: 'Spiti Valley'),
    'jaipur': (lat: 26.9124, lng: 75.7873, label: 'Jaipur'),
    'varkala': (lat: 8.7379, lng: 76.7163, label: 'Varkala'),
    'ladakh': (lat: 34.1526, lng: 77.5771, label: 'Ladakh'),
    'leh': (lat: 34.1526, lng: 77.5771, label: 'Leh'),
    'rishikesh': (lat: 30.0869, lng: 78.2676, label: 'Rishikesh'),
    'kerala': (lat: 9.9312, lng: 76.2673, label: 'Kerala'),
    'udaipur': (lat: 24.5854, lng: 73.7125, label: 'Udaipur'),
    'mumbai': (lat: 19.0760, lng: 72.8777, label: 'Mumbai'),
    'delhi': (lat: 28.6139, lng: 77.2090, label: 'Delhi'),
    'bengaluru': (lat: 12.9716, lng: 77.5946, label: 'Bengaluru'),
    'bangalore': (lat: 12.9716, lng: 77.5946, label: 'Bengaluru'),
    'bali': (lat: -8.3405, lng: 115.0920, label: 'Bali'),
    'tokyo': (lat: 35.6762, lng: 139.6503, label: 'Tokyo'),
    'paris': (lat: 48.8566, lng: 2.3522, label: 'Paris'),
    'london': (lat: 51.5072, lng: -0.1276, label: 'London'),
  };

  static ({double lat, double lng, String label}) resolve(String nameOrSlug) {
    final lower = nameOrSlug.trim().toLowerCase();
    for (final entry in _coords.entries) {
      if (lower == entry.key || lower.contains(entry.key)) {
        return entry.value;
      }
    }
    return (lat: 21.1458, lng: 79.0882, label: nameOrSlug.trim());
  }
}

class V3OutboxMutation {
  final String clientMutationId;
  final String entityType;
  final String entityId;
  final Map<String, dynamic> payload;
  final String status;
  final int retryCount;
  final DateTime createdAt;

  const V3OutboxMutation({
    required this.clientMutationId,
    required this.entityType,
    required this.entityId,
    required this.payload,
    this.status = 'pending',
    this.retryCount = 0,
    required this.createdAt,
  });
}

class V3MediaUploadTask {
  final String id;
  final String localPath;
  final String entityType;
  final String entityId;
  final String? remoteUrl;
  final String status;
  final DateTime createdAt;

  const V3MediaUploadTask({
    required this.id,
    required this.localPath,
    required this.entityType,
    required this.entityId,
    this.remoteUrl,
    this.status = 'pending',
    required this.createdAt,
  });
}

enum MomentVisibility {
  tripOnly('Trip Circle'),
  publicCommunity('Public Community');

  final String label;
  const MomentVisibility(this.label);

  static MomentVisibility fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'triponly':
      case 'trip_only':
        return MomentVisibility.tripOnly;
      case 'publiccommunity':
      case 'public_community':
      default:
        return MomentVisibility.publicCommunity;
    }
  }
}

class TripMoment {
  final String id;
  final String authorId;
  final String authorName;
  final String? tripId;
  final String destinationSlug;
  final String locationSpot;
  final String caption;
  final String photoPath; // local file path, URL, or 'gradient:<index>'
  final MomentVisibility visibility;
  final bool isViewed;
  final DateTime createdAt;

  const TripMoment({
    required this.id,
    required this.authorId,
    required this.authorName,
    this.tripId,
    required this.destinationSlug,
    required this.locationSpot,
    required this.caption,
    required this.photoPath,
    this.visibility = MomentVisibility.publicCommunity,
    this.isViewed = false,
    required this.createdAt,
  });

  TripMoment copyWith({
    bool? isViewed,
    String? photoPath,
  }) {
    return TripMoment(
      id: id,
      authorId: authorId,
      authorName: authorName,
      tripId: tripId,
      destinationSlug: destinationSlug,
      locationSpot: locationSpot,
      caption: caption,
      photoPath: photoPath ?? this.photoPath,
      visibility: visibility,
      isViewed: isViewed ?? this.isViewed,
      createdAt: createdAt,
    );
  }
}

enum HighlightCategory {
  mustVisit('Must-Visit Places', 'Must-Visit', V3PostTag.story),
  mustTryFood('Must-Try Food', 'Must-Try', V3PostTag.food),
  hiddenGems('Hidden Gems', 'Hidden Gems', V3PostTag.hiddenGem),
  thingsToDo('Things to Do', 'Things to Do', V3PostTag.activity),
  bestStays('Best Stays', 'Best Stays', V3PostTag.stay),
  packingTips('Packing & Tips', 'Packing', V3PostTag.packing);

  final String title;
  final String shortTitle;
  final V3PostTag tag;
  const HighlightCategory(this.title, this.shortTitle, this.tag);
}

class HighlightStoryItem {
  final String id;
  final String destinationSlug;
  final HighlightCategory category;
  final String title;
  final String tipText;
  final String spotName;
  final String authorName;
  final int upvotes;
  final String photoPath;
  final DateTime createdAt;

  const HighlightStoryItem({
    required this.id,
    required this.destinationSlug,
    required this.category,
    required this.title,
    required this.tipText,
    required this.spotName,
    required this.authorName,
    this.upvotes = 1,
    required this.photoPath,
    required this.createdAt,
  });
}

class HighlightCategoryBucket {
  final HighlightCategory category;
  final List<HighlightStoryItem> stories;

  const HighlightCategoryBucket({
    required this.category,
    required this.stories,
  });

  int get storyCount => stories.length;
}

import '../../domain/models/expense.dart';
import '../../domain/models/trip.dart';
import '../models/v3_models.dart';

/// Web-safe fallback store for Kith v3 when `dart:io` / `dart:ffi` is unavailable.
class V3SocialLocalStore {
  final String? dbPathOverride;

  V3SocialLocalStore({this.dbPathOverride});

  Future<void> init() async {}
  Future<void> close() async {}
  Future<void> saveCommunities(List<DestinationCommunity> communities) async {}
  Future<void> savePosts(List<TravelPost> posts) async {}
  Future<void> saveVote(String postId, int vote) async {}
  Future<List<DestinationCommunity>> loadCommunities() async => const [];
  Future<List<TravelPost>> loadPosts() async => const [];
  Future<void> saveDiaryEntries(List<DiaryEntry> entries) async {}
  Future<List<DiaryEntry>> loadDiaryEntries() async => const [];
  Future<void> saveFriends(List<TravelerFriend> friends) async {}
  Future<List<TravelerFriend>> loadFriends() async => const [];

  Future<void> saveTrips(List<Trip> trips) async {}
  Future<List<Trip>> loadTrips() async => const [];
  Future<void> saveStays(List<TripStayPlan> stays) async {}
  Future<List<TripStayPlan>> loadStays() async => const [];
  Future<void> savePlaces(List<TripPlaceItem> places) async {}
  Future<List<TripPlaceItem>> loadPlaces() async => const [];
  Future<void> saveExpenses(List<Expense> expenses) async {}
  Future<List<Expense>> loadExpenses() async => const [];
  Future<void> saveSettlement(String tripId, Map<String, dynamic> settlement) async {}
  Future<Map<String, List<Map<String, dynamic>>>> loadSettlements() async => const {};

  Future<void> enqueueOutboxMutation(V3OutboxMutation mutation) async {}
  Future<List<V3OutboxMutation>> loadPendingOutboxMutations() async => const [];
  Future<void> markOutboxSynced(String clientMutationId) async {}
  Future<void> incrementOutboxRetry(String clientMutationId) async {}

  Future<void> enqueueMediaUpload(V3MediaUploadTask task) async {}
  Future<List<V3MediaUploadTask>> loadPendingMediaUploads() async => const [];
  Future<void> markMediaUploaded(String id, String remoteUrl) async {}

  Future<void> saveMoments(List<TripMoment> moments) async {}
  Future<List<TripMoment>> loadMoments() async => const [];
}

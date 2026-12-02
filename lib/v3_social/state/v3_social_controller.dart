import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../domain/engine/money_engine.dart';
import '../../domain/engine/settlement_engine.dart';
import '../../domain/enums/expense_category.dart';
import '../../domain/enums/split_type.dart';
import '../../domain/enums/trip_lifecycle.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/expense_partial_payment.dart';
import '../../domain/models/expense_split.dart';
import '../../domain/models/settlement_transaction.dart';
import '../../domain/models/trip.dart';
import '../../domain/models/trip_member.dart';
import '../data/v3_remote_sync_service.dart';
import '../data/v3_social_local_store.dart';
import '../engine/community_ranking_engine.dart';
import '../engine/on_device_face_clusterer.dart';
import '../engine/recap_curator_engine.dart';
import '../engine/smart_gallery_scanner.dart';
import '../models/v3_models.dart';
import '../services/v3_widget_sync_service.dart';

/// Isolated Kith v3 State Controller.
/// Connects read-only to [TripRepository], [MoneyEngine], and [SettlementEngine],
/// while persisting social posts, votes, communities, diary entries, trips,
/// stays, places, expenses, settlements, and outbox mutations in its own
/// isolated [V3SocialLocalStore] SQLite cache + [V3RemoteSyncService].
class V3SocialController extends ChangeNotifier {
  final List<Trip> Function()? externalTripsProvider;
  final bool Function()? isOnlineProvider;
  final V3SocialLocalStore _localStore;
  late final V3RemoteSyncService _syncService;
  final SmartTripGalleryScanner _galleryScanner;
  final OnDeviceFaceClusterer _faceClusterer;
  V3TravelerProfile profile;

  final List<DestinationCommunity> _communities = [];
  final List<TravelPost> _posts = [];
  final List<Trip> _trips = [];
  final Map<String, List<Expense>> _tripExpenses = {};
  final Map<String, List<Map<String, dynamic>>> _tripSettlements = {};
  final Map<String, List<TripStayPlan>> _tripStays = {};
  final Map<String, List<TripPlaceItem>> _tripPlaces = {};
  final List<DiaryEntry> _diaryEntries = [];
  final List<TravelerFriend> _friends = [];
  final List<TripMoment> _moments = [];
  final Map<String, SmartGalleryScanResult> _tripGalleryScans = {};
  final Map<String, List<TripPersonCluster>> _tripFaceClusters = {};
  final Map<String, String?> _activePersonFilterByTrip = {};

  V3FeedMode _feedMode = V3FeedMode.forActiveTrip;
  bool _hasActiveTripEnabled = true;
  bool _isLoading = false;
  Future<int>? _inFlightSync;
  bool _vaultLockEnabled = false;
  int _pendingOutboxCount = 0;
  DateTime? _lastDeltaSyncAt;
  DateTime? _lastSyncAt;
  DiaryVisibility _defaultDiaryVisibility = DiaryVisibility.privateOnly;
  bool _autoScanGallery = true;
  bool _faceClusteringEnabled = true;
  bool _hapticsEnabled = true;
  String _upiId = 'darpan@okicici';
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  V3SocialController({
    this.externalTripsProvider,
    this.isOnlineProvider,
    V3SocialLocalStore? localStore,
    V3RemoteSyncService? syncService,
    SmartTripGalleryScanner? galleryScanner,
    OnDeviceFaceClusterer? faceClusterer,
    bool seedDemoData = true,
  })  : _localStore = localStore ?? V3SocialLocalStore(),
        _galleryScanner = galleryScanner ?? SmartTripGalleryScanner(),
        _faceClusterer = faceClusterer ?? OnDeviceFaceClusterer(),
        profile = const V3TravelerProfile(
          userId: 'usr_v3_darpan',
          displayName: 'Darpan Parmar',
          kithId: 'KITH-DARPAN-09',
          bio: 'Slow coastal mornings, hidden mountain trails & fair group splits.',
          visitedPlaces: ['Goa', 'Manali', 'Spiti Valley', 'Jaipur'],
          followersCount: 148,
          followingCount: 92,
        ) {
    _syncService = syncService ??
        V3RemoteSyncService(
          localStore: _localStore,
          reachabilityCheck: isOnlineProvider != null
              ? () async => isOnlineProvider!.call()
              : null,
        );
    if (seedDemoData) {
      _seedInitialData();
    }
    _attachAutonomousConnectivitySync();
    unawaited(initializeFromCache());
  }

  void _attachAutonomousConnectivitySync() {
    if (isOnlineProvider != null) return;
    try {
      ServicesBinding.instance;
    } catch (_) {
      return;
    }
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen(
        (results) {
          final hasNetwork = results.any((r) => r != ConnectivityResult.none);
          if (hasNetwork) {
            unawaited(syncPendingChanges());
          }
        },
        onError: (_) {},
      );
    } catch (_) {
      // Safe no-op in headless widget tests without connectivity platform channel.
    }
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
    unawaited(V3WidgetSyncService.syncFromController(this));
  }

  @override
  void dispose() {
    _disposed = true;
    _connectivitySub?.cancel();
    super.dispose();
  }

  bool get isLoading => _isLoading;
  bool get isOffline => !(isOnlineProvider?.call() ?? true);
  bool get vaultLockEnabled => _vaultLockEnabled;
  int get pendingOutboxCount => _pendingOutboxCount;
  DateTime? get lastSyncAt => _lastSyncAt;
  DiaryVisibility get defaultDiaryVisibility => _defaultDiaryVisibility;
  bool get autoScanGallery => _autoScanGallery;
  bool get faceClusteringEnabled => _faceClusteringEnabled;
  bool get hapticsEnabled => _hapticsEnabled;
  String get upiId => _upiId;

  void updateProfile({
    String? displayName,
    String? bio,
    String? homeCity,
  }) {
    profile = profile.copyWith(
      displayName: displayName?.trim().isNotEmpty == true ? displayName!.trim() : null,
      bio: bio?.trim(),
      homeCity: homeCity?.trim(),
    );
    notifyListeners();
  }

  void setDefaultDiaryVisibility(DiaryVisibility visibility) {
    _defaultDiaryVisibility = visibility;
    notifyListeners();
  }

  void setAutoScanGallery(bool enabled) {
    _autoScanGallery = enabled;
    notifyListeners();
  }

  void setFaceClusteringEnabled(bool enabled) {
    _faceClusteringEnabled = enabled;
    notifyListeners();
  }

  void clearLocalFaceIndex() {
    _tripFaceClusters.clear();
    _activePersonFilterByTrip.clear();
    notifyListeners();
  }

  void setHapticsEnabled(bool enabled) {
    _hapticsEnabled = enabled;
    notifyListeners();
  }

  String exportTripArchiveCsv() {
    final buf = StringBuffer('Trip,Expense,AmountINR,CreatedAt\n');
    for (final t in trips) {
      for (final e in expensesForTrip(t.id)) {
        final inr = (e.amountInPaise / 100.0).toStringAsFixed(2);
        buf.writeln('"${t.name}","${e.title}",$inr,${e.createdAt.toIso8601String()}');
      }
    }
    return buf.toString();
  }
  V3SocialLocalStore get localStore => _localStore;

  List<DestinationCommunity> get communities => List.unmodifiable(_communities);
  List<TravelPost> get allPosts => List.unmodifiable(_posts);
  List<TravelerFriend> get friends => List.unmodifiable(_friends);
  List<Trip> get trips {
    final repoTrips = externalTripsProvider?.call() ?? const <Trip>[];
    if (repoTrips.isNotEmpty) return List.unmodifiable(repoTrips);
    return List.unmodifiable(_trips);
  }

  V3FeedMode get feedMode => _feedMode;

  Future<void> initializeFromCache() async {
    _isLoading = true;
    notifyListeners();
    try {
      await _localStore.init();
      final cachedCommunities = await _localStore.loadCommunities();
      final cachedPosts = await _localStore.loadPosts();
      final cachedDiary = await _localStore.loadDiaryEntries();
      final cachedFriends = await _localStore.loadFriends();
      final cachedTrips = await _localStore.loadTrips();
      final cachedStays = await _localStore.loadStays();
      final cachedPlaces = await _localStore.loadPlaces();
      final cachedExpenses = await _localStore.loadExpenses();
      final cachedSettlements = await _localStore.loadSettlements();
      final cachedMoments = await _localStore.loadMoments();

      if (cachedCommunities.isNotEmpty) {
        _communities
          ..clear()
          ..addAll(cachedCommunities);
      } else {
        await _localStore.saveCommunities(_communities);
      }
      if (cachedPosts.isNotEmpty) {
        _posts
          ..clear()
          ..addAll(cachedPosts);
      } else {
        await _localStore.savePosts(_posts);
      }
      if (cachedDiary.isNotEmpty) {
        _diaryEntries
          ..clear()
          ..addAll(cachedDiary);
      } else {
        await _localStore.saveDiaryEntries(_diaryEntries);
      }
      if (cachedFriends.isNotEmpty) {
        _friends
          ..clear()
          ..addAll(cachedFriends);
      } else {
        await _localStore.saveFriends(_friends);
      }
      if (cachedTrips.isNotEmpty) {
        _trips
          ..clear()
          ..addAll(cachedTrips);
      } else {
        await _localStore.saveTrips(_trips);
      }
      if (cachedStays.isNotEmpty) {
        _tripStays.clear();
        for (final s in cachedStays) {
          _tripStays.putIfAbsent(s.tripId, () => []).add(s);
        }
      } else {
        await _localStore.saveStays(_tripStays.values.expand((e) => e).toList());
      }
      if (cachedPlaces.isNotEmpty) {
        _tripPlaces.clear();
        for (final pl in cachedPlaces) {
          _tripPlaces.putIfAbsent(pl.tripId, () => []).add(pl);
        }
      } else {
        await _localStore.savePlaces(_tripPlaces.values.expand((e) => e).toList());
      }
      if (cachedExpenses.isNotEmpty) {
        _tripExpenses.clear();
        for (final exp in cachedExpenses) {
          _tripExpenses.putIfAbsent(exp.tripId, () => []).add(exp);
        }
      } else {
        await _localStore.saveExpenses(_tripExpenses.values.expand((e) => e).toList());
      }
      if (cachedSettlements.isNotEmpty) {
        _tripSettlements
          ..clear()
          ..addAll(cachedSettlements);
      }
      if (cachedMoments.isNotEmpty) {
        _moments
          ..clear()
          ..addAll(cachedMoments);
      } else {
        await _localStore.saveMoments(_moments);
      }
      _pendingOutboxCount = (await _localStore.loadPendingOutboxMutations()).length;
      _recomputeCommunityMeta();
    } catch (_) {
      // Headless / offline fallback already seeded in memory
    } finally {
      _isLoading = false;
      notifyListeners();
    }
    unawaited(syncPendingChanges());
  }

  CinematicTripRecap buildTripRecap(Trip trip) {
    return TripRecapCurator.curate(
      trip: trip,
      diaryEntries: _diaryEntries,
      moments: _moments,
      places: placesForTrip(trip.id),
      expenses: expensesForTrip(trip.id),
    );
  }

  YearlyTravelWrapped buildYearlyWrapped({int? year}) {
    return YearlyWrappedCurator.curate(
      year: year ?? DateTime.now().year,
      currentUserId: profile.userId,
      trips: trips,
      diaryEntries: _diaryEntries,
      moments: _moments,
      friends: _friends,
      expensesByTrip: _tripExpenses,
      pins: footprintPins,
    );
  }

  Future<void> _enqueueOutbox({
    required String entityType,
    required String entityId,
    required Map<String, dynamic> payload,
    String salt = '',
  }) async {
    final now = DateTime.now();
    final mutationId = V3RemoteSyncService.computeClientMutationId(
      entityType: entityType,
      entityId: entityId,
      timestampMs: now.millisecondsSinceEpoch,
      salt: salt,
    );
    await _localStore.enqueueOutboxMutation(
      V3OutboxMutation(
        clientMutationId: mutationId,
        entityType: entityType,
        entityId: entityId,
        payload: payload,
        createdAt: now,
      ),
    );
    _pendingOutboxCount = (await _localStore.loadPendingOutboxMutations()).length;
    _lastSyncAt = DateTime.now();
    notifyListeners();
    await syncPendingChanges();
  }

  Future<void> _enqueueMediaForPaths({
    required String entityType,
    required String entityId,
    required List<String> paths,
  }) async {
    final now = DateTime.now();
    for (int i = 0; i < paths.length; i++) {
      final path = paths[i];
      if (!path.contains('/') && !path.contains('\\')) continue;
      final id = V3RemoteSyncService.computeClientMutationId(
        entityType: 'media_$entityType',
        entityId: '$entityId:$i',
        timestampMs: now.millisecondsSinceEpoch,
        salt: path,
      );
      await _localStore.enqueueMediaUpload(
        V3MediaUploadTask(
          id: id,
          localPath: path,
          entityType: entityType,
          entityId: entityId,
          createdAt: now,
        ),
      );
    }
  }

  /// Flushes `v3_mutation_outbox` and `v3_media_upload_queue` to backend & Supabase.
  Future<int> syncPendingChanges() {
    final existing = _inFlightSync;
    if (existing != null) return existing;
    final future = _performSyncPendingChanges().whenComplete(() {
      _inFlightSync = null;
    });
    _inFlightSync = future;
    return future;
  }

  Future<int> _performSyncPendingChanges() async {
    final syncedCount = await _syncService.flushOutbox();
    final mediaMap = await _syncService.flushMediaUploads();

    if (mediaMap.isNotEmpty) {
      for (int i = 0; i < _posts.length; i++) {
        final p = _posts[i];
        final updatedPhotos = [
          for (final ph in p.photoPaths) mediaMap[ph] ?? ph,
        ];
        if (!listEquals(updatedPhotos, p.photoPaths)) {
          _posts[i] = p.copyWith(photoPaths: updatedPhotos);
          await _localStore.savePosts([_posts[i]]);
        }
      }
      for (int i = 0; i < _diaryEntries.length; i++) {
        final d = _diaryEntries[i];
        final updatedPhotos = [
          for (final ph in d.photoPaths) mediaMap[ph] ?? ph,
        ];
        if (!listEquals(updatedPhotos, d.photoPaths)) {
          _diaryEntries[i] = d.copyWith(
            photoPaths: updatedPhotos,
            isQueuedOffline: false,
          );
          await _localStore.saveDiaryEntries([_diaryEntries[i]]);
        }
      }
      for (final entry in _tripExpenses.entries) {
        for (int i = 0; i < entry.value.length; i++) {
          final e = entry.value[i];
          if (e.receiptUrl != null && mediaMap.containsKey(e.receiptUrl)) {
            entry.value[i] = e.copyWith(receiptUrl: mediaMap[e.receiptUrl]);
            await _localStore.saveExpenses([entry.value[i]]);
          }
        }
      }
      for (int i = 0; i < _moments.length; i++) {
        final m = _moments[i];
        final remoteUrl = mediaMap[m.photoPath];
        if (remoteUrl != null && remoteUrl != m.photoPath) {
          _moments[i] = m.copyWith(photoPath: remoteUrl);
          await _localStore.saveMoments([_moments[i]]);
        }
      }
    }

    final delta = await _syncService.pullRemoteDeltas(since: _lastDeltaSyncAt);
    if (delta != null) {
      await _mergeRemoteDelta(delta);
      _lastDeltaSyncAt = delta.serverTime;
    }

    _pendingOutboxCount = (await _localStore.loadPendingOutboxMutations()).length;
    _lastSyncAt = DateTime.now();
    notifyListeners();
    return syncedCount;
  }

  Future<void> _mergeRemoteDelta(V3SyncDelta delta) async {
    final newTrips = <Trip>[];
    for (final t in delta.trips) {
      if (!_trips.any((existing) => existing.id == t.id)) {
        _trips.insert(0, t);
        newTrips.add(t);
      }
    }
    if (newTrips.isNotEmpty) {
      await _localStore.saveTrips(newTrips);
    }

    final newStays = <TripStayPlan>[];
    for (final s in delta.stays) {
      final list = _tripStays.putIfAbsent(s.tripId, () => []);
      if (!list.any((existing) => existing.id == s.id)) {
        list.add(s);
        newStays.add(s);
      }
    }
    if (newStays.isNotEmpty) {
      await _localStore.saveStays(newStays);
    }

    final newPlaces = <TripPlaceItem>[];
    for (final p in delta.places) {
      final list = _tripPlaces.putIfAbsent(p.tripId, () => []);
      final idx = list.indexWhere((existing) => existing.id == p.id);
      if (idx == -1) {
        list.add(p);
        newPlaces.add(p);
      } else if (list[idx].isVisited != p.isVisited) {
        list[idx] = p;
        newPlaces.add(p);
      }
    }
    if (newPlaces.isNotEmpty) {
      await _localStore.savePlaces(newPlaces);
    }

    final newExpenses = <Expense>[];
    for (final e in delta.expenses) {
      final list = _tripExpenses.putIfAbsent(e.tripId, () => []);
      if (!list.any((existing) => existing.id == e.id)) {
        list.insert(0, e);
        newExpenses.add(e);
      }
    }
    if (newExpenses.isNotEmpty) {
      await _localStore.saveExpenses(newExpenses);
    }

    for (final s in delta.settlements) {
      final tripId = s['tripId'] as String? ?? s['trip_id'] as String? ?? '';
      final stlId = s['id'] as String? ?? '';
      if (tripId.isEmpty || stlId.isEmpty) continue;
      final list = _tripSettlements.putIfAbsent(tripId, () => []);
      if (!list.any((existing) => existing['id'] == stlId)) {
        list.add(s);
        await _localStore.saveSettlement(tripId, s);
      }
    }

    final newMoments = <TripMoment>[];
    for (final m in delta.moments) {
      if (!_moments.any((existing) => existing.id == m.id)) {
        _moments.insert(0, m);
        newMoments.add(m);
      }
    }
    if (newMoments.isNotEmpty) {
      await _localStore.saveMoments(newMoments);
    }
  }

  /// Joins a shared trip by 6-character invite code (backend/Supabase or local).
  Future<Trip?> joinTripByInviteCode(String rawCode) async {
    final cleanCode = rawCode.trim().toUpperCase();
    if (cleanCode.isEmpty) return null;

    final localExisting = _trips
        .where((t) => t.inviteCode.toUpperCase() == cleanCode)
        .firstOrNull;
    if (localExisting != null) return localExisting;

    final bundle = await _syncService.joinTripByInviteCode(
      inviteCode: cleanCode,
      userId: profile.userId,
      displayName: profile.displayName.split(' ').first,
    );
    if (bundle == null) return null;

    if (!_trips.any((t) => t.id == bundle.trip.id)) {
      _trips.insert(0, bundle.trip);
      await _localStore.saveTrips([bundle.trip]);
    }
    if (bundle.stays.isNotEmpty) {
      _tripStays[bundle.trip.id] = [...bundle.stays];
      await _localStore.saveStays(bundle.stays);
    }
    if (bundle.places.isNotEmpty) {
      _tripPlaces[bundle.trip.id] = [...bundle.places];
      await _localStore.savePlaces(bundle.places);
    }
    if (bundle.expenses.isNotEmpty) {
      _tripExpenses[bundle.trip.id] = [...bundle.expenses];
      await _localStore.saveExpenses(bundle.expenses);
    }
    if (bundle.settlements.isNotEmpty) {
      _tripSettlements[bundle.trip.id] = [...bundle.settlements];
      for (final s in bundle.settlements) {
        await _localStore.saveSettlement(bundle.trip.id, s);
      }
    }
    if (bundle.diaryEntries.isNotEmpty) {
      for (final d in bundle.diaryEntries) {
        if (!_diaryEntries.any((e) => e.id == d.id)) {
          _diaryEntries.add(d);
        }
      }
      await _localStore.saveDiaryEntries(bundle.diaryEntries);
    }
    notifyListeners();
    return bundle.trip;
  }

  Trip? get activeUpcomingTrip {
    if (!_hasActiveTripEnabled) return null;
    final currentTrips = trips;
    if (currentTrips.isEmpty) return null;
    return currentTrips.firstWhere(
      (t) => t.lifecycleState == TripLifecycle.active,
      orElse: () => currentTrips.first,
    );
  }

  String? get activeDestinationKeyword {
    final trip = activeUpcomingTrip;
    if (trip == null) return null;
    for (final c in _communities) {
      if (trip.name.toLowerCase().contains(c.name.toLowerCase())) {
        return c.name;
      }
    }
    return trip.name.split(' ').first;
  }

  List<TravelPost> get exploreFeed {
    final keyword = activeDestinationKeyword;
    if (activeUpcomingTrip != null &&
        _feedMode == V3FeedMode.forActiveTrip &&
        keyword != null) {
      final matched = _posts
          .where((p) =>
              p.destinationName.toLowerCase().contains(keyword.toLowerCase()))
          .toList();
      return CommunityRankingEngine.sortPosts(matched, V3CommunitySort.hot);
    }

    return CommunityRankingEngine.sortPosts(_posts, V3CommunitySort.hot);
  }

  List<TravelPost> get myPublicPosts => _posts
      .where((p) => p.authorId == profile.userId)
      .toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  List<TripMoment> get livePostcards {
    final activeTrip = activeUpcomingTrip;
    final activeKeyword = activeDestinationKeyword?.toLowerCase();
    final activeSlug = activeKeyword?.replaceAll(RegExp(r'[^a-z0-9]+'), '-');

    final list = [..._moments];
    list.sort((a, b) {
      if (activeTrip != null) {
        final aMatch = a.tripId == activeTrip.id ||
            (activeSlug != null && a.destinationSlug == activeSlug);
        final bMatch = b.tripId == activeTrip.id ||
            (activeSlug != null && b.destinationSlug == activeSlug);
        if (aMatch != bMatch) return aMatch ? -1 : 1;
      }
      return b.createdAt.compareTo(a.createdAt);
    });
    return List.unmodifiable(list);
  }

  TripMoment dropMoment({
    required String locationSpot,
    required String caption,
    required String photoPath,
    MomentVisibility visibility = MomentVisibility.publicCommunity,
    String? destinationSlug,
  }) {
    final now = DateTime.now();
    final activeTrip = activeUpcomingTrip;
    final resolvedSlug = destinationSlug ??
        (activeDestinationKeyword
                ?.toLowerCase()
                .replaceAll(RegExp(r'[^a-z0-9]+'), '-') ??
            'goa');

    final moment = TripMoment(
      id: 'mom_${now.microsecondsSinceEpoch}',
      authorId: profile.userId,
      authorName: profile.displayName.split(' ').first,
      tripId: activeTrip?.id,
      destinationSlug: resolvedSlug,
      locationSpot: locationSpot.trim(),
      caption: caption.trim(),
      photoPath: photoPath.trim().isEmpty ? 'gradient:0' : photoPath.trim(),
      visibility: visibility,
      isViewed: false,
      createdAt: now,
    );

    _moments.insert(0, moment);
    unawaited(_localStore.saveMoments([moment]));
    unawaited(_enqueueMediaForPaths(
      entityType: 'moment',
      entityId: moment.id,
      paths: [moment.photoPath],
    ));
    unawaited(
      _enqueueOutbox(
        entityType: 'moment',
        entityId: moment.id,
        payload: {
          'tripId': moment.tripId,
          'destinationSlug': moment.destinationSlug,
          'locationSpot': moment.locationSpot,
          'caption': moment.caption,
          'photoPath': moment.photoPath,
          'visibility': moment.visibility.name,
        },
      ),
    );

    // Auto-archive trip moments into the active trip's Timeline & Diary
    if (activeTrip != null) {
      addDiaryEntry(
        tripId: activeTrip.id,
        title: moment.locationSpot,
        bodyNote: moment.caption,
        locationName: moment.locationSpot,
        photoPaths: [moment.photoPath],
        visibility: visibility == MomentVisibility.tripOnly
            ? DiaryVisibility.tripMembers
            : DiaryVisibility.publicCommunity,
      );
    }

    notifyListeners();
    return moment;
  }

  void markMomentViewed(String momentId) {
    final idx = _moments.indexWhere((m) => m.id == momentId);
    if (idx == -1 || _moments[idx].isViewed) return;
    _moments[idx] = _moments[idx].copyWith(isViewed: true);
    unawaited(_localStore.saveMoments([_moments[idx]]));
    notifyListeners();
  }

  bool saveSpotFromMomentToActiveTrip(TripMoment moment) {
    final trip = activeUpcomingTrip;
    if (trip == null) return false;
    addPlaceToTrip(
      tripId: trip.id,
      name: moment.locationSpot,
      shortTip: moment.caption,
      sourceCommunitySlug: moment.destinationSlug,
    );
    return true;
  }

  List<DiaryEntry> get privateDiaryVault => _diaryEntries
      .where((e) => e.visibility == DiaryVisibility.privateOnly)
      .toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  List<DiaryEntry> diaryForTrip(String tripId) =>
      _diaryEntries.where((e) => e.tripId == tripId).toList()
        ..sort((a, b) {
          final dayCmp = a.dayNumber.compareTo(b.dayNumber);
          return dayCmp != 0 ? dayCmp : a.createdAt.compareTo(b.createdAt);
        });

  SmartGalleryScanResult? galleryScanForTrip(String tripId) =>
      _tripGalleryScans[tripId];

  List<TripPersonCluster> faceClustersForTrip(String tripId) =>
      List.unmodifiable(_tripFaceClusters[tripId] ?? const []);

  String? activePersonFilterForTrip(String tripId) =>
      _activePersonFilterByTrip[tripId];

  void setPersonFilterForTrip(String tripId, String? clusterId) {
    _activePersonFilterByTrip[tripId] = clusterId;
    notifyListeners();
  }

  List<DiaryEntry> filteredDiaryForTrip(String tripId) {
    final entries = diaryForTrip(tripId);
    final activeClusterId = _activePersonFilterByTrip[tripId];
    if (activeClusterId == null) return entries;
    final clusters = _tripFaceClusters[tripId] ?? const [];
    final cluster = clusters.where((c) => c.clusterId == activeClusterId).firstOrNull;
    if (cluster == null) return entries;
    final mediaSet = cluster.mediaIds.toSet();
    return entries.where((e) {
      if (mediaSet.contains(e.id)) return true;
      return e.photoPaths.any(mediaSet.contains);
    }).toList();
  }

  Future<SmartGalleryScanResult> scanDeviceGalleryForTrip(Trip trip) async {
    final resolved = DestinationGeoLookup.resolve(trip.name);
    final pin = TripGeoPin(
      tripId: trip.id,
      tripName: trip.name,
      destinationSlug: resolved.label.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-'),
      destinationName: resolved.label,
      lat: resolved.lat,
      lng: resolved.lng,
      dateLabel: '',
    );
    final result = await _galleryScanner.scanForTrip(
      trip: trip,
      destinationPin: pin,
    );
    _tripGalleryScans[trip.id] = result;
    notifyListeners();
    return result;
  }

  Future<List<TripPersonCluster>> runFaceClusteringForTrip(String tripId) async {
    final entries = diaryForTrip(tripId);
    final mediaItems = <({String mediaId, String mediaPath})>[];
    for (final entry in entries) {
      for (final path in entry.photoPaths) {
        mediaItems.add((mediaId: path, mediaPath: path));
      }
    }
    if (mediaItems.isEmpty) {
      _tripFaceClusters[tripId] = const [];
      notifyListeners();
      return const [];
    }
    final existing = _tripFaceClusters[tripId] ?? const [];
    final clusters = await _faceClusterer.clusterTripMedia(
      mediaItems,
      existingClusters: existing,
    );
    _tripFaceClusters[tripId] = clusters;
    notifyListeners();
    return clusters;
  }

  void assignFaceClusterMember({
    required String tripId,
    required String clusterId,
    required String memberName,
  }) {
    final current = _tripFaceClusters[tripId];
    if (current == null) return;
    _tripFaceClusters[tripId] = _faceClusterer.assignMemberName(
      clusters: current,
      clusterId: clusterId,
      memberName: memberName,
    );
    notifyListeners();
  }

  Future<List<DiaryEntry>> importDiscoveredMediaToTrip({
    required Trip trip,
    required List<DiscoveredTripMedia> selectedMedia,
    required DiaryVisibility visibility,
  }) async {
    if (selectedMedia.isEmpty) return const [];
    final resolvedDest = DestinationGeoLookup.resolve(trip.name).label;
    final byDay = <int, List<DiscoveredTripMedia>>{};
    for (final item in selectedMedia) {
      byDay.putIfAbsent(item.tripDay, () => []).add(item);
    }

    final created = <DiaryEntry>[];
    final sortedDays = byDay.keys.toList()..sort();
    for (final day in sortedDays) {
      final dayItems = byDay[day]!;
      final photos = dayItems.where((i) => !i.isVideo).length;
      final videos = dayItems.where((i) => i.isVideo).length;
      final summaryParts = <String>[
        if (photos > 0) '$photos ${photos == 1 ? 'photo' : 'photos'}',
        if (videos > 0) '$videos ${videos == 1 ? 'video' : 'videos'}',
      ];
      final hasGpsMatch = dayItems.any((i) => i.matchReason == GalleryMatchReason.gpsAndDate);
      final entry = addDiaryEntry(
        tripId: trip.id,
        dayNumber: day,
        title: 'Day $day • ${summaryParts.join(' & ')} in $resolvedDest',
        bodyNote: hasGpsMatch
            ? 'Auto-discovered on device by date & GPS in $resolvedDest.'
            : 'Auto-discovered on device by trip dates.',
        locationName: resolvedDest,
        photoPaths: [for (final item in dayItems) item.localPath],
        visibility: visibility,
      );
      created.add(entry);
    }

    // Clear banner after import & run on-device face clustering asynchronously
    _tripGalleryScans.remove(trip.id);
    unawaited(runFaceClusteringForTrip(trip.id));
    notifyListeners();
    return created;
  }

  List<Expense> expensesForTrip(String tripId) =>
      List.unmodifiable(_tripExpenses[tripId] ?? const []);

  List<TripStayPlan> staysForTrip(String tripId) =>
      List.unmodifiable(_tripStays[tripId] ?? const []);

  List<TripPlaceItem> placesForTrip(String tripId) =>
      List.unmodifiable(_tripPlaces[tripId] ?? const []);

  List<TripGeoPin> get footprintPins {
    final pins = <TripGeoPin>[];
    final seenDestinations = <String>{};

    for (final t in trips) {
      final resolved = DestinationGeoLookup.resolve(t.name);
      final slug = resolved.label.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
      seenDestinations.add(resolved.label.toLowerCase());
      final tripDiary = diaryForTrip(t.id);
      final photos = [
        for (final d in tripDiary) ...d.photoPaths,
      ];
      pins.add(
        TripGeoPin(
          tripId: t.id,
          tripName: t.name,
          destinationSlug: slug,
          destinationName: resolved.label,
          lat: resolved.lat,
          lng: resolved.lng,
          dateLabel: t.lifecycleState == TripLifecycle.completed ? 'Past Trip' : 'Active Trip',
          photoPaths: photos,
          memoryCount: tripDiary.length,
          isCompleted: t.lifecycleState == TripLifecycle.completed,
        ),
      );
    }

    for (final place in profile.visitedPlaces) {
      final resolved = DestinationGeoLookup.resolve(place);
      if (seenDestinations.contains(resolved.label.toLowerCase())) continue;
      seenDestinations.add(resolved.label.toLowerCase());
      final slug = resolved.label.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
      final commPosts = postsForCommunity(slug);
      final photos = [
        for (final p in commPosts) ...p.photoPaths,
      ];
      pins.add(
        TripGeoPin(
          tripId: 'visited_$slug',
          tripName: '${resolved.label} Memories',
          destinationSlug: slug,
          destinationName: resolved.label,
          lat: resolved.lat,
          lng: resolved.lng,
          dateLabel: 'Visited',
          photoPaths: photos,
          memoryCount: commPosts.length,
          isCompleted: true,
        ),
      );
    }

    return List.unmodifiable(pins);
  }

  void addOrUpdateStay(TripStayPlan stay) {
    final list = _tripStays.putIfAbsent(stay.tripId, () => []);
    final idx = list.indexWhere((s) => s.id == stay.id);
    if (idx != -1) {
      list[idx] = stay;
    } else {
      list.insert(0, stay);
    }
    unawaited(_localStore.saveStays([stay]));
    unawaited(
      _enqueueOutbox(
        entityType: 'stay',
        entityId: stay.id,
        payload: {
          'tripId': stay.tripId,
          'stayName': stay.stayName,
          'area': stay.area,
          'checkInLabel': stay.checkInLabel,
          'checkOutLabel': stay.checkOutLabel,
          'bookingNote': stay.bookingNote,
        },
      ),
    );
    notifyListeners();
  }

  void addPlaceToTrip({
    required String tripId,
    required String name,
    String shortTip = '',
    String? sourceCommunitySlug,
  }) {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final list = _tripPlaces.putIfAbsent(tripId, () => []);
    if (list.any((p) => p.name.toLowerCase() == clean.toLowerCase())) return;
    final item = TripPlaceItem(
      id: 'plc_${DateTime.now().microsecondsSinceEpoch}',
      tripId: tripId,
      name: clean,
      shortTip: shortTip.trim(),
      sourceCommunitySlug: sourceCommunitySlug,
    );
    list.add(item);
    unawaited(_localStore.savePlaces([item]));
    unawaited(
      _enqueueOutbox(
        entityType: 'place',
        entityId: item.id,
        payload: {
          'tripId': tripId,
          'name': item.name,
          'shortTip': item.shortTip,
          'isVisited': item.isVisited,
          'sourceCommunitySlug': item.sourceCommunitySlug,
        },
      ),
    );
    notifyListeners();
  }

  void addPopularCommunityPlaceToTrip({
    required String tripId,
    required PlaceRecommendation rec,
    required String communitySlug,
  }) {
    addPlaceToTrip(
      tripId: tripId,
      name: rec.name,
      shortTip: rec.shortTip,
      sourceCommunitySlug: communitySlug,
    );
  }

  TripPlaceItem? togglePlaceVisited(String tripId, String placeId) {
    final list = _tripPlaces[tripId];
    if (list == null) return null;
    final idx = list.indexWhere((p) => p.id == placeId);
    if (idx == -1) return null;
    final updated = list[idx].copyWith(isVisited: !list[idx].isVisited);
    list[idx] = updated;
    unawaited(_localStore.savePlaces([updated]));
    unawaited(
      _enqueueOutbox(
        entityType: 'place_toggle',
        entityId: updated.id,
        payload: {
          'tripId': tripId,
          'name': updated.name,
          'isVisited': updated.isVisited,
        },
      ),
    );
    notifyListeners();
    return updated;
  }

  TripNetBalanceResult balanceForTrip(Trip trip) {
    return SettlementEngine.computeTripNetBalances(
      members: trip.members,
      expenses: expensesForTrip(trip.id),
      settlements: _tripSettlements[trip.id] ?? const [],
    );
  }

  int currentUserNetPaiseForTrip(Trip trip) {
    final res = balanceForTrip(trip);
    final member = trip.members
        .where((m) => m.userId == profile.userId || m.id == 'mbr_darpan')
        .firstOrNull;
    if (member == null) return 0;
    return res.netBalances[member.id] ?? 0;
  }

  List<SettlementTransaction> settlementsForTrip(Trip trip) {
    final res = balanceForTrip(trip);
    return SettlementEngine.simplifyDebts(res.netBalances);
  }

  DestinationCommunity? communityById(String communityId) =>
      _communities.where((c) => c.id == communityId).firstOrNull;

  DestinationCommunity? communityBySlug(String slug) =>
      _communities.where((c) => c.slug == slug).firstOrNull;

  List<TravelPost> postsForCommunity(
    String slugOrId, {
    V3CommunitySort sort = V3CommunitySort.hot,
  }) {
    final comm = communityById(slugOrId) ?? communityBySlug(slugOrId);
    final targetSlug = comm?.slug ?? slugOrId.toLowerCase();
    final list = _posts.where((p) => p.destinationSlug == targetSlug).toList();
    return CommunityRankingEngine.sortPosts(list, sort);
  }

  CommunityGuideSummary guideSummaryForCommunity(String slugOrId) {
    final posts = postsForCommunity(slugOrId, sort: V3CommunitySort.top);
    return CommunitySummaryBuilder.build(posts);
  }

  List<HighlightCategoryBucket> highlightBucketsForDestination(String slugOrId) {
    final comm = communityById(slugOrId) ?? communityBySlug(slugOrId);
    final slug = comm?.slug ?? slugOrId.trim().toLowerCase();
    return [
      for (final cat in HighlightCategory.values)
        HighlightCategoryBucket(
          category: cat,
          stories: loadMoreHighlightStories(slug, cat, offset: 0, limit: 20),
        ),
    ];
  }

  List<HighlightStoryItem> loadMoreHighlightStories(
    String destinationSlug,
    HighlightCategory category, {
    int offset = 0,
    int limit = 6,
  }) {
    final comm = communityById(destinationSlug) ?? communityBySlug(destinationSlug);
    final slug = comm?.slug ?? destinationSlug.trim().toLowerCase();

    final matchingPosts = _posts
        .where((p) => p.destinationSlug == slug && p.categoryTag == category.tag)
        .toList()
      ..sort((a, b) => b.netScore.compareTo(a.netScore));

    final items = <HighlightStoryItem>[
      for (int i = 0; i < matchingPosts.length; i++)
        HighlightStoryItem(
          id: 'hs_post_${matchingPosts[i].id}',
          destinationSlug: slug,
          category: category,
          title: matchingPosts[i].title,
          tipText: matchingPosts[i].caption,
          spotName: matchingPosts[i].title,
          authorName: matchingPosts[i].authorName,
          upvotes: matchingPosts[i].upvotes,
          photoPath: matchingPosts[i].photoPaths.firstOrNull ?? 'gradient:${i % 4}',
          createdAt: matchingPosts[i].createdAt,
        ),
    ];

    if (category == HighlightCategory.mustVisit ||
        category == HighlightCategory.hiddenGems) {
      final matchingMoments = _moments
          .where((m) => m.destinationSlug == slug)
          .toList();
      for (final m in matchingMoments) {
        if (items.any((it) => it.spotName.toLowerCase() == m.locationSpot.toLowerCase())) {
          continue;
        }
        items.add(
          HighlightStoryItem(
            id: 'hs_mom_${m.id}',
            destinationSlug: slug,
            category: category,
            title: m.locationSpot,
            tipText: m.caption,
            spotName: m.locationSpot,
            authorName: m.authorName,
            upvotes: 18,
            photoPath: m.photoPath,
            createdAt: m.createdAt,
          ),
        );
      }
    }

    if (offset >= items.length) return const [];
    final end = (offset + limit).clamp(0, items.length);
    return items.sublist(offset, end);
  }

  bool saveHighlightSpotToActiveTrip(HighlightStoryItem story) {
    final trip = activeUpcomingTrip;
    if (trip == null) return false;
    addPlaceToTrip(
      tripId: trip.id,
      name: story.spotName,
      shortTip: story.tipText,
      sourceCommunitySlug: story.destinationSlug,
    );
    return true;
  }

  void setFeedMode(V3FeedMode mode) {
    if (_feedMode == mode) return;
    _feedMode = mode;
    notifyListeners();
  }

  void setHasActiveTripForTesting(bool enabled) {
    _hasActiveTripEnabled = enabled;
    notifyListeners();
  }

  void toggleVaultLock() {
    _vaultLockEnabled = !_vaultLockEnabled;
    notifyListeners();
  }

  void updateUpiId(String nextUpi) {
    if (nextUpi.trim().isEmpty) return;
    _upiId = nextUpi.trim();
    notifyListeners();
  }

  void toggleJoinCommunity(String communityId) {
    final idx = _communities.indexWhere((c) => c.id == communityId);
    if (idx == -1) return;
    final c = _communities[idx];
    final nextJoined = !c.isJoined;
    _communities[idx] = c.copyWith(
      isJoined: nextJoined,
      memberCount: nextJoined ? c.memberCount + 1 : (c.memberCount - 1).clamp(0, 999999),
    );
    unawaited(_localStore.saveCommunities(_communities));
    notifyListeners();
  }

  void votePost(String postId, int delta) {
    final idx = _posts.indexWhere((p) => p.id == postId);
    if (idx == -1) return;
    final p = _posts[idx];
    final nextVote = p.userVote == delta ? 0 : delta;

    int up = p.upvotes;
    int down = p.downvotes;
    if (p.userVote == 1) up--;
    if (p.userVote == -1) down--;
    if (nextVote == 1) up++;
    if (nextVote == -1) down++;

    _posts[idx] = p.copyWith(
      upvotes: up < 0 ? 0 : up,
      downvotes: down < 0 ? 0 : down,
      userVote: nextVote,
    );
    _recomputeCommunityMeta();
    unawaited(_localStore.saveVote(postId, nextVote));
    unawaited(_localStore.savePosts([_posts[idx]]));
    unawaited(
      _enqueueOutbox(
        entityType: 'vote',
        entityId: postId,
        payload: {'userId': profile.userId, 'vote': nextVote},
      ),
    );
    notifyListeners();
  }

  void toggleSavePost(String postId) {
    final idx = _posts.indexWhere((p) => p.id == postId);
    if (idx == -1) return;
    _posts[idx] = _posts[idx].copyWith(isSaved: !_posts[idx].isSaved);
    unawaited(_localStore.savePosts([_posts[idx]]));
    notifyListeners();
  }

  DestinationCommunity _resolveOrCreateCommunity(String destinationName) {
    final normalized = destinationName.trim();
    final slug = normalized.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final existing = _communities.where(
      (c) => c.slug == slug || c.name.toLowerCase() == normalized.toLowerCase(),
    );
    if (existing.isNotEmpty) return existing.first;

    final created = DestinationCommunity(
      id: 'comm_$slug',
      slug: slug,
      name: normalized,
      region: 'India',
      tagline: 'Traveler tips, stays & hidden spots in $normalized',
      coverGradientIndex: _communities.length % 4,
      memberCount: 1,
      isJoined: true,
    );
    _communities.add(created);
    return created;
  }

  TravelPost publishTravelPost({
    required String destinationName,
    required V3PostTag tag,
    required String title,
    required String caption,
    int? estimatedBudgetPaise,
    List<String> photoPaths = const [],
  }) {
    final community = _resolveOrCreateCommunity(destinationName);
    final newPost = TravelPost(
      id: 'post_${DateTime.now().microsecondsSinceEpoch}',
      authorId: profile.userId,
      authorName: profile.displayName,
      authorKithId: profile.kithId,
      destinationSlug: community.slug,
      destinationName: community.name,
      title: title.trim(),
      caption: caption.trim(),
      photoPaths: photoPaths,
      categoryTag: tag,
      upvotes: 1,
      downvotes: 0,
      userVote: 1,
      estimatedBudgetPaise: estimatedBudgetPaise,
      createdAt: DateTime.now(),
    );
    _posts.insert(0, newPost);
    _recomputeCommunityMeta();
    unawaited(_localStore.saveCommunities(_communities));
    unawaited(_localStore.savePosts([newPost]));
    unawaited(_enqueueMediaForPaths(
      entityType: 'post',
      entityId: newPost.id,
      paths: newPost.photoPaths,
    ));
    unawaited(
      _enqueueOutbox(
        entityType: 'post',
        entityId: newPost.id,
        payload: {
          'authorId': newPost.authorId,
          'authorName': newPost.authorName,
          'authorKithId': newPost.authorKithId,
          'communityId': community.id,
          'destinationName': newPost.destinationName,
          'categoryTag': newPost.categoryTag.name,
          'title': newPost.title,
          'caption': newPost.caption,
          'photoPaths': newPost.photoPaths,
          'estimatedBudgetPaise': newPost.estimatedBudgetPaise,
        },
      ),
    );
    notifyListeners();
    return newPost;
  }

  DiaryEntry addDiaryEntry({
    required String tripId,
    int? dayNumber,
    required String title,
    required String bodyNote,
    String? locationName,
    List<String> photoPaths = const [],
    required DiaryVisibility visibility,
    V3PostTag publicTag = V3PostTag.hiddenGem,
  }) {
    final now = DateTime.now();
    final trip = trips.where((t) => t.id == tripId).firstOrNull;
    final computedDay = dayNumber ??
        (trip != null
            ? (now.difference(trip.startedAt).inDays + 1).clamp(1, 365)
            : 1);

    String? linkedPostId;
    if (visibility == DiaryVisibility.publicCommunity) {
      final dest = trip != null
          ? (activeDestinationKeyword ?? trip.name.split(' ').first)
          : 'Goa';
      final createdPost = publishTravelPost(
        destinationName: dest,
        tag: publicTag,
        title: title,
        caption: bodyNote.isNotEmpty ? bodyNote : title,
        photoPaths: photoPaths,
      );
      linkedPostId = createdPost.id;
    }

    final entry = DiaryEntry(
      id: 'diary_${now.microsecondsSinceEpoch}',
      tripId: tripId,
      authorId: profile.userId,
      authorName: profile.displayName,
      dayNumber: computedDay,
      entryDate: now,
      title: title.trim(),
      bodyNote: bodyNote.trim(),
      locationName:
          locationName?.trim().isEmpty == true ? null : locationName?.trim(),
      photoPaths: photoPaths,
      visibility: visibility,
      linkedPostId: linkedPostId,
      isQueuedOffline: true,
      createdAt: now,
    );
    _diaryEntries.add(entry);
    unawaited(_localStore.saveDiaryEntries([entry]));
    unawaited(_enqueueMediaForPaths(
      entityType: 'diary',
      entityId: entry.id,
      paths: entry.photoPaths,
    ));
    unawaited(
      _enqueueOutbox(
        entityType: 'diary',
        entityId: entry.id,
        payload: {
          'tripId': entry.tripId,
          'authorId': entry.authorId,
          'dayNumber': entry.dayNumber,
          'title': entry.title,
          'bodyNote': entry.bodyNote,
          'locationName': entry.locationName,
          'photoPaths': entry.photoPaths,
          'visibility': entry.visibility.name,
          'linkedPostId': entry.linkedPostId,
        },
      ),
    );
    notifyListeners();
    return entry;
  }

  void addFriendByKithId(String kithId, {String? displayName}) {
    final cleanId = kithId.trim().toUpperCase();
    if (cleanId.isEmpty) return;
    if (_friends.any((f) => f.kithId.toUpperCase() == cleanId)) return;

    final friend = TravelerFriend(
      userId: 'usr_${cleanId.toLowerCase()}',
      kithId: cleanId,
      displayName: (displayName?.trim().isNotEmpty == true)
          ? displayName!.trim()
          : cleanId.replaceFirst('KITH-', '').split('-').first,
      status: TravelerFriendStatus.friend,
      sharedTripsCount: 0,
    );
    _friends.insert(0, friend);
    unawaited(_localStore.saveFriends([friend]));
    notifyListeners();
  }

  void addMemberToTrip(Trip trip, String displayName) {
    final clean = displayName.trim();
    if (clean.isEmpty) return;
    final idx = _trips.indexWhere((t) => t.id == trip.id);
    if (idx == -1) return;
    if (trip.members.any((m) => m.displayName.toLowerCase() == clean.toLowerCase())) {
      return;
    }
    final newMember = TripMember(
      id: 'mbr_${DateTime.now().microsecondsSinceEpoch}',
      userId: '',
      displayName: clean,
      isClaimed: false,
      isVirtualMember: true,
      joinedAt: DateTime.now(),
    );
    _trips[idx] = Trip(
      id: trip.id,
      name: trip.name,
      description: trip.description,
      emoji: trip.emoji,
      coverGradientIndex: trip.coverGradientIndex,
      currencyCode: trip.currencyCode,
      creatorId: trip.creatorId,
      members: [...trip.members, newMember],
      lifecycleState: trip.lifecycleState,
      inviteCode: trip.inviteCode,
      tripMode: trip.tripMode,
      startedAt: trip.startedAt,
      createdAt: trip.createdAt,
      updatedAt: DateTime.now(),
    );
    notifyListeners();
  }

  Trip createTrip({
    required String name,
    required String destinationTag,
    required DateTime startDate,
    DateTime? endDate,
    List<String> friendInputs = const [],
  }) {
    final now = DateTime.now();
    final cleanName = name.trim();
    final cleanDest = destinationTag.trim().isEmpty ? 'Goa' : destinationTag.trim();
    _resolveOrCreateCommunity(cleanDest);

    final members = <TripMember>[
      TripMember(
        id: 'mbr_darpan_${now.microsecondsSinceEpoch}',
        userId: profile.userId,
        displayName: 'Darpan',
        role: 'creator',
        upiId: _upiId,
        joinedAt: now,
      ),
    ];

    int seq = 0;
    for (final raw in friendInputs) {
      final token = raw.trim();
      if (token.isEmpty) continue;
      seq++;
      final matchedFriend = _friends.where(
        (f) =>
            f.kithId.toUpperCase() == token.toUpperCase() ||
            f.displayName.toLowerCase() == token.toLowerCase(),
      ).firstOrNull;

      if (matchedFriend != null) {
        if (!members.any((m) => m.userId == matchedFriend.userId)) {
          members.add(
            TripMember(
              id: 'mbr_${now.microsecondsSinceEpoch}_$seq',
              userId: matchedFriend.userId,
              displayName: matchedFriend.displayName.split(' ').first,
              joinedAt: now,
            ),
          );
        }
      } else {
        final isKithId = token.toUpperCase().startsWith('KITH-');
        final display = isKithId
            ? token.toUpperCase().replaceFirst('KITH-', '').split('-').first
            : token;
        members.add(
          TripMember(
            id: 'mbr_${now.microsecondsSinceEpoch}_$seq',
            userId: isKithId ? 'usr_${token.toLowerCase()}' : '',
            displayName: display,
            isClaimed: isKithId,
            isVirtualMember: !isKithId,
            joinedAt: now,
          ),
        );
      }
    }

    final emoji = switch (cleanDest.toLowerCase()) {
      'goa' => '🌴',
      'manali' => '🏔️',
      'spiti valley' || 'spiti' => '⛰️',
      'jaipur' => '🏰',
      _ => '✈️',
    };

    final codePrefix = cleanDest
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z]'), '')
        .padRight(3, 'X')
        .substring(0, 3);
    final existingCodes = _trips.map((t) => t.inviteCode.toUpperCase()).toSet();
    String inviteCode = '$codePrefix${100 + (now.microsecond % 900)}';
    for (int attempt = 0; attempt < 900; attempt++) {
      final candidate =
          '$codePrefix${100 + ((now.microsecond + attempt) % 900)}';
      if (!existingCodes.contains(candidate)) {
        inviteCode = candidate;
        break;
      }
    }
    final trip = Trip(
      id: 'trip_${now.microsecondsSinceEpoch}',
      name: cleanName,
      description: '$cleanDest • ${members.length} travelers',
      emoji: emoji,
      coverGradientIndex: _trips.length % 4,
      currencyCode: 'INR',
      creatorId: profile.userId,
      members: members,
      lifecycleState: TripLifecycle.active,
      inviteCode: inviteCode,
      tripMode: 'split_and_journey',
      startedAt: startDate,
      completedAt: endDate,
      createdAt: now,
      updatedAt: now,
    );

    _trips.insert(0, trip);
    _tripExpenses[trip.id] = [];
    unawaited(_localStore.saveTrips([trip]));
    unawaited(
      _enqueueOutbox(
        entityType: 'trip',
        entityId: trip.id,
        payload: {
          ...trip.toJson(),
          'destinationSlug': cleanDest.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-'),
        },
      ),
    );
    notifyListeners();
    return trip;
  }

  void addCustomExpense({
    required Trip trip,
    required String title,
    required int totalPaise,
    required String paidByMemberId,
    Map<String, int>? paidByMap,
    required SplitType splitType,
    Map<String, int>? exactSplitsPaise,
    Map<String, double>? percentSplits,
    Map<String, int>? shareSplits,
    ExpenseCategory category = ExpenseCategory.general,
    bool isPartialPaymentEnabled = false,
    int? initialPaidPaise,
    String? note,
    String? receiptPhotoPath,
  }) {
    final activeMembers = trip.members.where((m) => !m.isMerged).toList();
    final memberIds = activeMembers.map((m) => m.id).toList();

    late final List<ExpenseSplit> splits;
    switch (splitType) {
      case SplitType.exact:
        splits = [
          for (final id in memberIds)
            if ((exactSplitsPaise?[id] ?? 0) > 0)
              ExpenseSplit(
                memberId: id,
                amountInPaise: exactSplitsPaise![id]!,
              ),
        ];
        if (!MoneyEngine.validateSplits(totalPaise, splits)) {
          return;
        }
      case SplitType.percentage:
        final map = <String, double>{
          for (final id in memberIds)
            if ((percentSplits?[id] ?? 0) > 0) id: percentSplits![id]!,
        };
        splits = MoneyEngine.calculatePercentageSplits(
          totalPaise: totalPaise,
          percentages: map,
        );
        if (!MoneyEngine.validateSplits(totalPaise, splits)) {
          return;
        }
      case SplitType.shares:
        final sharesMap = <String, int>{
          for (final id in memberIds)
            if ((shareSplits?[id] ?? 1) > 0) id: (shareSplits?[id] ?? 1),
        };
        splits = MoneyEngine.calculateSharesSplits(
          totalPaise: totalPaise,
          shares: sharesMap,
        );
        if (!MoneyEngine.validateSplits(totalPaise, splits)) {
          return;
        }
      case SplitType.equal:
        splits = MoneyEngine.calculateEqualSplits(
          totalPaise: totalPaise,
          participantMemberIds: memberIds,
          priorityMemberId: paidByMemberId,
        );
    }

    final now = DateTime.now();
    final expId = 'exp_${now.microsecondsSinceEpoch}';
    final effectivePaid = isPartialPaymentEnabled
        ? (initialPaidPaise ?? totalPaise).clamp(0, totalPaise)
        : totalPaise;

    final partialList = isPartialPaymentEnabled && effectivePaid > 0
        ? [
            ExpensePartialPayment(
              id: 'pp_${now.microsecondsSinceEpoch}',
              expenseId: expId,
              tripId: trip.id,
              paidByMemberId: paidByMemberId,
              amountInPaise: effectivePaid,
              paidAt: now,
              createdAt: now,
            ),
          ]
        : const <ExpensePartialPayment>[];

    final exp = Expense(
      id: expId,
      tripId: trip.id,
      title: title.trim(),
      amountInPaise: totalPaise,
      category: category,
      paidById: paidByMemberId,
      paidByMap: paidByMap,
      splits: splits,
      splitType: splitType,
      location: note?.trim().isNotEmpty == true ? note!.trim() : null,
      receiptUrl: receiptPhotoPath?.trim().isNotEmpty == true
          ? receiptPhotoPath!.trim()
          : null,
      createdAt: now,
      updatedAt: now,
      isPartialPaymentEnabled: isPartialPaymentEnabled,
      paidAmountInPaise: effectivePaid,
      remainingAmountInPaise: totalPaise - effectivePaid,
      paymentStatus: ExpensePaymentStatus.derive(
        amountInPaise: totalPaise,
        paidAmountInPaise: effectivePaid,
        isPartialPaymentEnabled: isPartialPaymentEnabled,
      ),
      partialPayments: partialList,
    );

    final list = _tripExpenses.putIfAbsent(trip.id, () => []);
    list.insert(0, exp);
    unawaited(_localStore.saveExpenses([exp]));
    if (exp.receiptUrl != null) {
      unawaited(_enqueueMediaForPaths(
        entityType: 'expense_receipt',
        entityId: exp.id,
        paths: [exp.receiptUrl!],
      ));
    }
    unawaited(
      _enqueueOutbox(
        entityType: 'expense',
        entityId: exp.id,
        payload: exp.toJson(),
      ),
    );
    notifyListeners();
  }

  void addPartialInstallment({
    required String tripId,
    required String expenseId,
    required String paidByMemberId,
    required int amountInPaise,
  }) {
    if (amountInPaise <= 0) return;
    final list = _tripExpenses[tripId];
    if (list == null) return;
    final idx = list.indexWhere((e) => e.id == expenseId);
    if (idx == -1) return;
    final exp = list[idx];
    final nextPaid = (exp.paidAmountInPaise + amountInPaise).clamp(0, exp.amountInPaise);
    final now = DateTime.now();
    final updated = exp.copyWith(
      paidAmountInPaise: nextPaid,
      remainingAmountInPaise: exp.amountInPaise - nextPaid,
      paymentStatus: ExpensePaymentStatus.derive(
        amountInPaise: exp.amountInPaise,
        paidAmountInPaise: nextPaid,
        isPartialPaymentEnabled: true,
      ),
      partialPayments: [
        ...exp.partialPayments,
        ExpensePartialPayment(
          id: 'pp_${now.microsecondsSinceEpoch}',
          expenseId: exp.id,
          tripId: tripId,
          paidByMemberId: paidByMemberId,
          amountInPaise: amountInPaise,
          paidAt: now,
          createdAt: now,
        ),
      ],
      updatedAt: now,
    );
    list[idx] = updated;
    unawaited(_localStore.saveExpenses([updated]));
    unawaited(
      _enqueueOutbox(
        entityType: 'installment',
        entityId: updated.id,
        payload: updated.toJson(),
        salt: '$nextPaid',
      ),
    );
    notifyListeners();
  }

  void recordSettlement({
    required Trip trip,
    required String fromMemberId,
    required String toMemberId,
    required int amountInPaise,
    String method = 'cash',
  }) {
    if (amountInPaise <= 0) return;
    final stlId = 'stl_${DateTime.now().microsecondsSinceEpoch}';
    final settlement = <String, dynamic>{
      'id': stlId,
      'tripId': trip.id,
      'fromMemberId': fromMemberId,
      'toMemberId': toMemberId,
      'amountInPaise': amountInPaise,
      'method': method,
      'status': 'manual_settled',
      'isSettled': true,
      'settledAt': DateTime.now().toIso8601String(),
    };
    final list = _tripSettlements.putIfAbsent(trip.id, () => []);
    list.add(settlement);
    unawaited(_localStore.saveSettlement(trip.id, settlement));
    unawaited(
      _enqueueOutbox(
        entityType: 'settlement',
        entityId: stlId,
        payload: settlement,
      ),
    );
    notifyListeners();
  }

  void addEqualExpense({
    required Trip trip,
    required String title,
    required int totalPaise,
    required String paidByMemberId,
    ExpenseCategory category = ExpenseCategory.general,
    bool isPartialPaymentEnabled = false,
    int? initialPaidPaise,
  }) {
    final memberIds = trip.members.where((m) => !m.isMerged).map((m) => m.id).toList();
    final splits = MoneyEngine.calculateEqualSplits(
      totalPaise: totalPaise,
      participantMemberIds: memberIds,
      priorityMemberId: paidByMemberId,
    );
    final now = DateTime.now();
    final effectivePaid = isPartialPaymentEnabled
        ? (initialPaidPaise ?? totalPaise).clamp(0, totalPaise)
        : totalPaise;

    final partialList = isPartialPaymentEnabled && effectivePaid > 0
        ? [
            ExpensePartialPayment(
              id: 'pp_${now.microsecondsSinceEpoch}',
              expenseId: 'exp_${now.microsecondsSinceEpoch}',
              tripId: trip.id,
              paidByMemberId: paidByMemberId,
              amountInPaise: effectivePaid,
              paidAt: now,
              createdAt: now,
            ),
          ]
        : const <ExpensePartialPayment>[];

    final exp = Expense(
      id: 'exp_${now.microsecondsSinceEpoch}',
      tripId: trip.id,
      title: title.trim(),
      amountInPaise: totalPaise,
      category: category,
      paidById: paidByMemberId,
      splits: splits,
      splitType: SplitType.equal,
      createdAt: now,
      updatedAt: now,
      isPartialPaymentEnabled: isPartialPaymentEnabled,
      paidAmountInPaise: effectivePaid,
      remainingAmountInPaise: totalPaise - effectivePaid,
      paymentStatus: ExpensePaymentStatus.derive(
        amountInPaise: totalPaise,
        paidAmountInPaise: effectivePaid,
        isPartialPaymentEnabled: isPartialPaymentEnabled,
      ),
      partialPayments: partialList,
    );

    final list = _tripExpenses.putIfAbsent(trip.id, () => []);
    list.insert(0, exp);
    notifyListeners();
  }

  void _recomputeCommunityMeta() {
    for (int i = 0; i < _communities.length; i++) {
      final c = _communities[i];
      final communityPosts =
          _posts.where((p) => p.destinationSlug == c.slug).toList();
      _communities[i] = c.copyWith(
        postCount: communityPosts.length,
        summary: CommunitySummaryBuilder.build(communityPosts),
      );
    }
  }

  void _seedInitialData() {
    final now = DateTime.now();
    _communities.addAll(const [
      DestinationCommunity(
        id: 'comm_goa',
        slug: 'goa',
        name: 'Goa',
        region: 'Konkan Coast, India',
        tagline: 'Quiet beaches, scooter loops, cafes & villa stays',
        coverGradientIndex: 0,
        memberCount: 1420,
        isJoined: true,
      ),
      DestinationCommunity(
        id: 'comm_manali',
        slug: 'manali',
        name: 'Manali',
        region: 'Himachal Pradesh, India',
        tagline: 'Old Manali trails, mountain stays & snow gear lists',
        coverGradientIndex: 1,
        memberCount: 980,
      ),
      DestinationCommunity(
        id: 'comm_spiti-valley',
        slug: 'spiti-valley',
        name: 'Spiti Valley',
        region: 'Himachal Pradesh, India',
        tagline: 'High-altitude monasteries, homestays & AMS prep',
        coverGradientIndex: 2,
        memberCount: 640,
      ),
    ]);

    _posts.addAll([
      TravelPost(
        id: 'post_goa_1',
        authorId: 'u_tanya',
        authorName: 'Tanya Kapoor',
        authorKithId: 'KITH-TANYA-21',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Kakolem Beach cliff trail before 8 AM',
        caption: 'Skip crowded north beaches at sunrise. Park near Cola ridge and walk 12 mins down for calm turquoise water.',
        photoPaths: ['Cola Cliff Trail', 'Sunrise Lagoon'],
        categoryTag: V3PostTag.hiddenGem,
        estimatedBudgetPaise: 45000,
        upvotes: 64,
        downvotes: 2,
        createdAt: now.subtract(const Duration(hours: 2)),
      ),
      TravelPost(
        id: 'post_goa_2',
        authorId: 'u_rahul',
        authorName: 'Rahul Sharma',
        authorKithId: 'KITH-RAHUL-04',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Must-pack for Goa scooter rides',
        caption: 'Microfiber towel, SPF 50 reef-safe sunscreen, polarized shades, and a light rain poncho for ghat showers.',
        categoryTag: V3PostTag.packing,
        upvotes: 49,
        downvotes: 1,
        createdAt: now.subtract(const Duration(hours: 4)),
      ),
      TravelPost(
        id: 'post_goa_3',
        authorId: 'u_meera',
        authorName: 'Meera Joshi',
        authorKithId: 'KITH-MEERA-88',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Assagao leafy boutique lanes',
        caption: 'Stay around Assagao or Siolim — 10 mins to Anjuna/Vagator without late-night traffic.',
        categoryTag: V3PostTag.stay,
        estimatedBudgetPaise: 320000,
        upvotes: 38,
        downvotes: 2,
        createdAt: now.subtract(const Duration(hours: 8)),
      ),
      TravelPost(
        id: 'post_goa_4',
        authorId: 'u_arjun',
        authorName: 'Arjun Patel',
        authorKithId: 'KITH-ARJUN-12',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Cola Backwater Sunrise Kayaking',
        caption: 'Rent a tandem kayak at 6:45 AM where the freshwater lagoon meets the Arabian Sea.',
        categoryTag: V3PostTag.activity,
        estimatedBudgetPaise: 65000,
        upvotes: 34,
        downvotes: 1,
        createdAt: now.subtract(const Duration(hours: 10)),
      ),
      TravelPost(
        id: 'post_manali_1',
        authorId: 'u_kabir',
        authorName: 'Kabir Nair',
        authorKithId: 'KITH-KABIR-19',
        destinationSlug: 'manali',
        destinationName: 'Manali',
        title: 'Layering checklist for Solang & Rohtang pass',
        caption: 'Thermal base layer, fleece mid, windproof shell, and waterproof gloves — temperatures drop fast after 3 PM.',
        categoryTag: V3PostTag.packing,
        upvotes: 53,
        downvotes: 1,
        createdAt: now.subtract(const Duration(hours: 3)),
      ),
      TravelPost(
        id: 'post_spiti_1',
        authorId: 'u_riya',
        authorName: 'Riya Verma',
        authorKithId: 'KITH-RIYA-07',
        destinationSlug: 'spiti-valley',
        destinationName: 'Spiti Valley',
        title: 'Key Monastery sunrise + Kaza mud homestays',
        caption: 'Acclimatize 24 hrs in Kalpa before driving to Kaza; carry Diamox, lip balm, and offline maps.',
        photoPaths: ['Key Monastery', 'Kaza Star Trail'],
        categoryTag: V3PostTag.hiddenGem,
        estimatedBudgetPaise: 180000,
        upvotes: 45,
        downvotes: 0,
        createdAt: now.subtract(const Duration(hours: 5)),
      ),
      // Additional Goa & Manali stories across all 6 Highlight Categories
      TravelPost(
        id: 'post_goa_story_1',
        authorId: 'u_tanya',
        authorName: 'Tanya Kapoor',
        authorKithId: 'KITH-TANYA-21',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Chapora Fort Golden Hour',
        caption: 'Climb up at 5:30 PM for sweeping views over Vagator and Morjim.',
        categoryTag: V3PostTag.story,
        upvotes: 52,
        createdAt: now.subtract(const Duration(hours: 6)),
      ),
      TravelPost(
        id: 'post_goa_story_2',
        authorId: 'u_rahul',
        authorName: 'Rahul Sharma',
        authorKithId: 'KITH-RAHUL-04',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Fontainhas Latin Quarter Walk',
        caption: 'Stroll past ochre Portuguese lanes and bakeries before 9 AM.',
        categoryTag: V3PostTag.story,
        upvotes: 47,
        createdAt: now.subtract(const Duration(hours: 7)),
      ),
      TravelPost(
        id: 'post_goa_story_3',
        authorId: 'u_meera',
        authorName: 'Meera Joshi',
        authorKithId: 'KITH-MEERA-88',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Cabo de Rama Cliff Point',
        caption: 'Dramatic sea fort overlooking South Goa coastline.',
        categoryTag: V3PostTag.story,
        upvotes: 41,
        createdAt: now.subtract(const Duration(hours: 9)),
      ),
      TravelPost(
        id: 'post_goa_food_1',
        authorId: 'u_arjun',
        authorName: 'Arjun Patel',
        authorKithId: 'KITH-ARJUN-12',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Artjuna Garden Cafe, Anjuna',
        caption: 'Iced Vietnamese coffee, shakshuka & shaded courtyard seating.',
        categoryTag: V3PostTag.food,
        upvotes: 58,
        createdAt: now.subtract(const Duration(hours: 5)),
      ),
      TravelPost(
        id: 'post_goa_food_2',
        authorId: 'u_tanya',
        authorName: 'Tanya Kapoor',
        authorKithId: 'KITH-TANYA-21',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Ritz Classic Fish Thali, Panjim',
        caption: 'Arrive by 12:45 PM for fresh kingfish rava fry & sol kadhi.',
        categoryTag: V3PostTag.food,
        upvotes: 55,
        createdAt: now.subtract(const Duration(hours: 11)),
      ),
      TravelPost(
        id: 'post_goa_food_3',
        authorId: 'u_rahul',
        authorName: 'Rahul Sharma',
        authorKithId: 'KITH-RAHUL-04',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Baba Au Rhum, Anjuna',
        caption: 'Fresh sourdough croissants & wood-fired pizzas in bamboo shade.',
        categoryTag: V3PostTag.food,
        upvotes: 44,
        createdAt: now.subtract(const Duration(hours: 12)),
      ),
      TravelPost(
        id: 'post_goa_gem_2',
        authorId: 'u_meera',
        authorName: 'Meera Joshi',
        authorKithId: 'KITH-MEERA-88',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Butterfly Beach Secret Cove',
        caption: 'Take a 7:30 AM fisherman boat from Palolem to beat the crowd.',
        categoryTag: V3PostTag.hiddenGem,
        upvotes: 51,
        createdAt: now.subtract(const Duration(hours: 13)),
      ),
      TravelPost(
        id: 'post_goa_gem_3',
        authorId: 'u_arjun',
        authorName: 'Arjun Patel',
        authorKithId: 'KITH-ARJUN-12',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Divar Island Ferry Loop',
        caption: 'Free 10-min car/scooter ferry from Old Goa into quiet emerald paddy fields.',
        categoryTag: V3PostTag.hiddenGem,
        upvotes: 42,
        createdAt: now.subtract(const Duration(hours: 14)),
      ),
      TravelPost(
        id: 'post_goa_act_2',
        authorId: 'u_rahul',
        authorName: 'Rahul Sharma',
        authorKithId: 'KITH-RAHUL-04',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Netravali Spice Farm & Waterfall',
        caption: 'Day trip into South Goa interior with fresh spice lunch.',
        categoryTag: V3PostTag.activity,
        upvotes: 31,
        createdAt: now.subtract(const Duration(hours: 15)),
      ),
      TravelPost(
        id: 'post_goa_act_3',
        authorId: 'u_tanya',
        authorName: 'Tanya Kapoor',
        authorKithId: 'KITH-TANYA-21',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Mandrem Surf Lesson at Dawn',
        caption: 'Gentle beginner waves and board rentals right on the sand.',
        categoryTag: V3PostTag.activity,
        upvotes: 29,
        createdAt: now.subtract(const Duration(hours: 16)),
      ),
      TravelPost(
        id: 'post_goa_stay_2',
        authorId: 'u_meera',
        authorName: 'Meera Joshi',
        authorKithId: 'KITH-MEERA-88',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Palolem Beachfront Bamboo Huts',
        caption: 'Wake up 20 steps from calm crescent bay water in South Goa.',
        categoryTag: V3PostTag.stay,
        upvotes: 35,
        createdAt: now.subtract(const Duration(hours: 17)),
      ),
      TravelPost(
        id: 'post_goa_stay_3',
        authorId: 'u_arjun',
        authorName: 'Arjun Patel',
        authorKithId: 'KITH-ARJUN-12',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Siolim Riverside Heritage Villas',
        caption: 'Great for groups of 4–6 splitting a private pool house.',
        categoryTag: V3PostTag.stay,
        upvotes: 30,
        createdAt: now.subtract(const Duration(hours: 18)),
      ),
      TravelPost(
        id: 'post_goa_pack_2',
        authorId: 'u_tanya',
        authorName: 'Tanya Kapoor',
        authorKithId: 'KITH-TANYA-21',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Offline Maps & UPI Cash Backup',
        caption: 'Download North/South Goa offline maps & carry ₹1,500 cash for beach parking.',
        categoryTag: V3PostTag.packing,
        upvotes: 39,
        createdAt: now.subtract(const Duration(hours: 19)),
      ),
      TravelPost(
        id: 'post_goa_pack_3',
        authorId: 'u_rahul',
        authorName: 'Rahul Sharma',
        authorKithId: 'KITH-RAHUL-04',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Breathable Linen & Dry Bag',
        caption: 'Keep a 10L dry bag for ferry crossings and kayaking mornings.',
        categoryTag: V3PostTag.packing,
        upvotes: 33,
        createdAt: now.subtract(const Duration(hours: 20)),
      ),
      // Manali multi-category seeds
      TravelPost(
        id: 'post_manali_story_1',
        authorId: 'u_kabir',
        authorName: 'Kabir Nair',
        authorKithId: 'KITH-KABIR-19',
        destinationSlug: 'manali',
        destinationName: 'Manali',
        title: 'Hadimba Cedar Forest Trail',
        caption: 'Walk behind the wooden temple at 7 AM under towering deodars.',
        categoryTag: V3PostTag.story,
        upvotes: 48,
        createdAt: now.subtract(const Duration(hours: 6)),
      ),
      TravelPost(
        id: 'post_manali_food_1',
        authorId: 'u_riya',
        authorName: 'Riya Verma',
        authorKithId: 'KITH-RIYA-07',
        destinationSlug: 'manali',
        destinationName: 'Manali',
        title: 'Cafe 1947, Old Manali',
        caption: 'Riverside stone tables with wood-fired pizza and hot chocolate.',
        categoryTag: V3PostTag.food,
        upvotes: 46,
        createdAt: now.subtract(const Duration(hours: 7)),
      ),
      TravelPost(
        id: 'post_manali_gem_1',
        authorId: 'u_kabir',
        authorName: 'Kabir Nair',
        authorKithId: 'KITH-KABIR-19',
        destinationSlug: 'manali',
        destinationName: 'Manali',
        title: 'Sethon & Hamta Valley Overlook',
        caption: 'Quiet snow-lined hamlet 35 mins above Manali.',
        categoryTag: V3PostTag.hiddenGem,
        upvotes: 43,
        createdAt: now.subtract(const Duration(hours: 8)),
      ),
      TravelPost(
        id: 'post_manali_act_1',
        authorId: 'u_riya',
        authorName: 'Riya Verma',
        authorKithId: 'KITH-RIYA-07',
        destinationSlug: 'manali',
        destinationName: 'Manali',
        title: 'Jogini Waterfall Morning Hike',
        caption: 'Scenic 2-hour trail starting from Vashisht village.',
        categoryTag: V3PostTag.activity,
        upvotes: 39,
        createdAt: now.subtract(const Duration(hours: 9)),
      ),
      TravelPost(
        id: 'post_manali_stay_1',
        authorId: 'u_kabir',
        authorName: 'Kabir Nair',
        authorKithId: 'KITH-KABIR-19',
        destinationSlug: 'manali',
        destinationName: 'Manali',
        title: 'Old Manali Apple Orchard Cabins',
        caption: 'Timber rooms with mountain balconies and fireplace lounges.',
        categoryTag: V3PostTag.stay,
        upvotes: 37,
        createdAt: now.subtract(const Duration(hours: 10)),
      ),
    ]);

    _recomputeCommunityMeta();

    _friends.addAll(const [
      TravelerFriend(
        userId: 'u_rahul',
        kithId: 'KITH-RAHUL-04',
        displayName: 'Rahul Sharma',
        status: TravelerFriendStatus.friend,
        sharedTripsCount: 3,
      ),
      TravelerFriend(
        userId: 'u_tanya',
        kithId: 'KITH-TANYA-21',
        displayName: 'Tanya Kapoor',
        status: TravelerFriendStatus.friend,
        sharedTripsCount: 2,
      ),
    ]);

    final goaTrip = Trip(
      id: 'trip_v3_goa',
      name: 'Goa Trip',
      description: 'Assagao villa & coastal scooter loop',
      emoji: '🌴',
      creatorId: profile.userId,
      currencyCode: 'INR',
      inviteCode: 'GOA309',
      tripMode: 'split_and_journey',
      lifecycleState: TripLifecycle.active,
      members: [
        TripMember(
          id: 'mbr_darpan',
          userId: profile.userId,
          displayName: 'Darpan',
          role: 'creator',
          upiId: 'darpan@okicici',
          joinedAt: now,
        ),
        TripMember(
          id: 'mbr_rahul',
          userId: 'u_rahul',
          displayName: 'Rahul',
          upiId: 'rahul@okaxis',
          joinedAt: now,
        ),
        TripMember(
          id: 'mbr_tanya',
          userId: 'u_tanya',
          displayName: 'Tanya',
          upiId: 'tanya@oksbi',
          joinedAt: now,
        ),
      ],
      createdAt: now.subtract(const Duration(days: 1)),
      updatedAt: now,
    );

    final spitiTrip = Trip(
      id: 'trip_v3_spiti',
      name: 'Spiti Valley Roadtrip',
      description: 'Kaza mud homestays & Key Monastery',
      emoji: '⛰️',
      coverGradientIndex: 2,
      currencyCode: 'INR',
      creatorId: profile.userId,
      inviteCode: 'SPI412',
      tripMode: 'split_and_journey',
      lifecycleState: TripLifecycle.completed,
      startedAt: now.subtract(const Duration(days: 45)),
      completedAt: now.subtract(const Duration(days: 39)),
      members: [
        TripMember(
          id: 'mbr_darpan',
          userId: profile.userId,
          displayName: 'Darpan',
          role: 'creator',
          upiId: 'darpan@okicici',
          joinedAt: now.subtract(const Duration(days: 45)),
        ),
        TripMember(
          id: 'mbr_rahul',
          userId: 'u_rahul',
          displayName: 'Rahul',
          upiId: 'rahul@okaxis',
          joinedAt: now.subtract(const Duration(days: 45)),
        ),
      ],
      createdAt: now.subtract(const Duration(days: 45)),
      updatedAt: now.subtract(const Duration(days: 39)),
    );

    _trips.addAll([goaTrip, spitiTrip]);

    _tripStays[goaTrip.id] = [
      const TripStayPlan(
        id: 'stay_goa_1',
        tripId: 'trip_v3_goa',
        stayName: 'Assagao Boutique Villa',
        area: 'Assagao, North Goa',
        checkInLabel: 'Day 1 • 2:00 PM',
        checkOutLabel: 'Day 4 • 11:00 AM',
        bookingNote: '50% advance paid • Host: Rohan',
      ),
    ];

    _tripPlaces[goaTrip.id] = [
      const TripPlaceItem(
        id: 'plc_goa_1',
        tripId: 'trip_v3_goa',
        name: 'Kakolem Beach Cliff Trail',
        shortTip: 'Go before 8 AM for calm turquoise water.',
        isVisited: false,
        sourceCommunitySlug: 'goa',
      ),
      const TripPlaceItem(
        id: 'plc_goa_2',
        tripId: 'trip_v3_goa',
        name: 'Cola Backwater Sunrise Kayaking',
        shortTip: 'Rent tandem kayak at 6:45 AM.',
        isVisited: true,
        sourceCommunitySlug: 'goa',
      ),
    ];

    final villaSplits = MoneyEngine.calculateEqualSplits(
      totalPaise: 900000,
      participantMemberIds: const ['mbr_darpan', 'mbr_rahul', 'mbr_tanya'],
      priorityMemberId: 'mbr_darpan',
    );
    final scooterSplits = MoneyEngine.calculateEqualSplits(
      totalPaise: 180000,
      participantMemberIds: const ['mbr_darpan', 'mbr_rahul', 'mbr_tanya'],
      priorityMemberId: 'mbr_rahul',
    );

    _tripExpenses[goaTrip.id] = [
      Expense(
        id: 'exp_v3_villa',
        tripId: goaTrip.id,
        title: 'Assagao Boutique Villa (Advance)',
        amountInPaise: 900000,
        category: ExpenseCategory.stay,
        paidById: 'mbr_darpan',
        splits: villaSplits,
        createdAt: now.subtract(const Duration(hours: 10)),
        updatedAt: now.subtract(const Duration(hours: 10)),
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 450000,
        remainingAmountInPaise: 450000,
        paymentStatus: ExpensePaymentStatus.partiallyPaid,
      ),
      Expense(
        id: 'exp_v3_scooter',
        tripId: goaTrip.id,
        title: '3x Scooters + Fuel',
        amountInPaise: 180000,
        category: ExpenseCategory.transport,
        paidById: 'mbr_rahul',
        splits: scooterSplits,
        createdAt: now.subtract(const Duration(hours: 4)),
        updatedAt: now.subtract(const Duration(hours: 4)),
      ),
    ];

    _diaryEntries.addAll([
      DiaryEntry(
        id: 'diary_1',
        tripId: goaTrip.id,
        authorId: profile.userId,
        authorName: profile.displayName,
        dayNumber: 1,
        entryDate: now.subtract(const Duration(hours: 8)),
        title: 'Landed at Mopa & picked up scooters',
        bodyNote: 'Smooth coastal ride into Assagao. Grabbed iced coffee at Artjuna before check-in.',
        locationName: 'Assagao, North Goa',
        photoPaths: ['Palm Lane Check-in'],
        visibility: DiaryVisibility.tripMembers,
        createdAt: now.subtract(const Duration(hours: 8)),
      ),
      DiaryEntry(
        id: 'diary_2',
        tripId: goaTrip.id,
        authorId: profile.userId,
        authorName: profile.displayName,
        dayNumber: 1,
        entryDate: now.subtract(const Duration(hours: 2)),
        title: 'Late night journal reflection',
        bodyNote: 'Finally disconnected from work notifications for 3 days. Sound of rain on the terracotta roof.',
        locationName: 'Villa Courtyard',
        visibility: DiaryVisibility.privateOnly,
        createdAt: now.subtract(const Duration(hours: 2)),
      ),
    ]);

    _moments.addAll([
      TripMoment(
        id: 'mom_goa_1',
        authorId: 'u_tanya',
        authorName: 'Tanya',
        tripId: goaTrip.id,
        destinationSlug: 'goa',
        locationSpot: 'Anjuna Cliff',
        caption: 'Golden hour breeze & quiet waves',
        photoPath: 'gradient:1',
        visibility: MomentVisibility.tripOnly,
        createdAt: now.subtract(const Duration(minutes: 25)),
      ),
      TripMoment(
        id: 'mom_goa_2',
        authorId: 'u_rahul',
        authorName: 'Rahul',
        tripId: goaTrip.id,
        destinationSlug: 'goa',
        locationSpot: 'Artjuna Garden',
        caption: 'Iced cold brew before scooter loop',
        photoPath: 'gradient:0',
        visibility: MomentVisibility.tripOnly,
        createdAt: now.subtract(const Duration(hours: 1)),
      ),
      TripMoment(
        id: 'mom_goa_3',
        authorId: 'u_meera',
        authorName: 'Meera',
        destinationSlug: 'goa',
        locationSpot: 'Chapora Fort Ridge',
        caption: 'Best 5:45 PM panoramic sea view',
        photoPath: 'gradient:2',
        visibility: MomentVisibility.publicCommunity,
        createdAt: now.subtract(const Duration(hours: 3)),
      ),
      TripMoment(
        id: 'mom_manali_1',
        authorId: 'u_kabir',
        authorName: 'Kabir',
        destinationSlug: 'manali',
        locationSpot: 'Manali Mall Road',
        caption: 'Hot siddu & ginger tea in mist',
        photoPath: 'gradient:3',
        visibility: MomentVisibility.publicCommunity,
        createdAt: now.subtract(const Duration(hours: 4)),
      ),
      TripMoment(
        id: 'mom_manali_2',
        authorId: 'u_riya',
        authorName: 'Riya',
        destinationSlug: 'manali',
        locationSpot: 'Old Manali Bridge',
        caption: 'River sound & cedar trails',
        photoPath: 'gradient:1',
        visibility: MomentVisibility.publicCommunity,
        createdAt: now.subtract(const Duration(hours: 6)),
      ),
    ]);
  }
}

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/config/feature_flags.dart';
import '../../core/events/app_event_bus.dart';
import '../../core/events/app_events.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_exceptions.dart';
import '../../core/network/realtime_client.dart';
import '../../core/services/connectivity_service.dart';
import '../../domain/enums/trip_lifecycle.dart';
import '../../domain/models/activity_log.dart';
import '../../domain/models/guest_user.dart';
import '../../domain/models/journey_moment.dart';
import '../../domain/models/journey_stop.dart';
import '../../domain/models/trip.dart';
import '../../domain/models/trip_member.dart';
import '../../domain/models/trip_memory.dart';
import '../../domain/models/trip_preview.dart';
import '../../domain/models/trip_sync_status.dart';
import '../../domain/models/trip_completion_models.dart';
import '../services/auth_service.dart';
import '../services/local_storage_service.dart';
import '../services/sync_service.dart';

/// Thrown when the trip creator attempts to leave their own trip.
class CreatorCannotLeaveException implements Exception {
  final String message;

  const CreatorCannotLeaveException([
    this.message = "Uff! You can't leave as you are the creator",
  ]);

  @override
  String toString() => message;
}

class TripRepository {
  final LocalStorageService storage;
  final SyncService syncService;
  final ApiClient apiClient;
  final RealtimeClient? realtimeClient;
  final AppEventBus? eventBus;
  final FeatureFlags? featureFlags;
  final ConnectivityService? connectivityService;
  final AuthService? authService;
  final Future<GuestUser?> Function()? sessionEnsurer;
  final Uuid _uuid = const Uuid();

  TripRepository({
    required this.storage,
    required this.syncService,
    required this.apiClient,
    this.realtimeClient,
    this.eventBus,
    this.featureFlags,
    this.connectivityService,
    this.authService,
    this.sessionEnsurer,
  }) {
    storage.addOnClearDataListener(clearLocalCache);
  }

  List<Trip>? _cachedTripsInMemory;

  /// Invalidates the synchronous in-memory cache to guarantee fresh re-parsing from disk.
  void invalidateCache() {
    _cachedTripsInMemory = null;
  }

  /// Explicitly purges all cached trips in memory across account switches or deletion.
  void clearLocalCache() {
    _cachedTripsInMemory = [];
  }

  Future<void> _saveTripsAndCache(List<Map<String, dynamic>> tripsJson, [List<Trip>? trips]) async {
    await storage.saveTrips(tripsJson);
    if (trips != null) {
      _cachedTripsInMemory = List<Trip>.from(trips);
    } else {
      _cachedTripsInMemory = tripsJson.map((j) => Trip.fromJson(j)).toList();
    }
  }

  /// Synchronously returns cached trips from local storage without network latency.
  List<Trip> getCachedTrips() {
    if (_cachedTripsInMemory != null) {
      return _cachedTripsInMemory!;
    }
    final raw = storage.getSavedTrips();
    final leftTripIds = storage.getLeftTripIds();
    final trips = raw
        .map((json) => Trip.fromJson(json))
        .where((t) => !leftTripIds.contains(t.id))
        .toList();
    bool anyDeduplicated = false;
    for (int i = 0; i < trips.length; i++) {
      final dedupResult = trips[i].deduplicateMembers();
      if (dedupResult.memberIdMap.isNotEmpty) {
        trips[i] = dedupResult.mergedTrip;
        anyDeduplicated = true;
        storage.translateMemberIds(
          tripId: trips[i].id,
          translationMap: dedupResult.memberIdMap,
        );
      }
    }
    if (anyDeduplicated) {
      storage.saveTrips(trips.map((t) => t.toJson()).toList());
    }
    _cachedTripsInMemory = trips;
    return trips;
  }

  /// Synchronously returns a cached trip by ID from local storage.
  Trip? getCachedTripById(String tripId) {
    return getCachedTrips().where((t) => t.id == tripId).firstOrNull;
  }

  /// Returns all trips, querying the backend when online and falling back to offline cache.
  Future<List<Trip>> getTrips() async {
    final currentUser = storage.getSavedUser();
    final currentUserId = currentUser?['id'] as String?;

    try {
      final res = await apiClient.get('/trips');
      if (res is List) {
        // Non-destructive merge: preserve local virtual members and offline additions
        final leftTripIds = storage.getLeftTripIds();
        final serverTrips = res
            .map((j) => Trip.fromJson(j as Map<String, dynamic>))
            .where((t) => !leftTripIds.contains(t.id))
            .toList();
        final cached = getCachedTrips();
        final cachedMap = {for (final t in cached) t.id: t};

        final mergedTrips = <Trip>[];
        for (final serverTrip in serverTrips) {
          if (cachedMap.containsKey(serverTrip.id)) {
            final localTrip = cachedMap[serverTrip.id]!;
            final mergeResult = localTrip.mergeWithDetailed(serverTrip);
            mergedTrips.add(mergeResult.mergedTrip);
            if (mergeResult.memberIdMap.isNotEmpty) {
              await storage.translateMemberIds(
                tripId: serverTrip.id,
                translationMap: mergeResult.memberIdMap,
              );
            }
            cachedMap.remove(serverTrip.id);
          } else {
            mergedTrips.add(serverTrip);
          }
        }

        // Only retain local cached trips that actually belong to the current authenticated user
        // (prevents data leakage across account switches/deletion when server returns empty)
        if (currentUserId != null && currentUserId.isNotEmpty) {
          for (final localTrip in cachedMap.values) {
            final belongsToUser = localTrip.creatorId == currentUserId ||
                localTrip.members.any((m) => m.userId == currentUserId);
            if (belongsToUser) {
              mergedTrips.add(localTrip);
            }
          }
        }

        await _saveTripsAndCache(mergedTrips.map((t) => t.toJson()).toList(), mergedTrips);
        return mergedTrips;
      }
    } catch (_) {
      // Offline fallback: load from persistent local cache filtered by current user
    }

    final localCached = getCachedTrips();
    if (currentUserId != null && currentUserId.isNotEmpty) {
      return localCached.where((t) =>
          t.creatorId == currentUserId ||
          t.members.any((m) => m.userId == currentUserId)
      ).toList();
    }
    return localCached;
  }

  /// Returns a specific trip by its ID.
  Future<Trip?> getTripById(String tripId) async {
    try {
      final res = await apiClient.get('/trips/$tripId');
      if (res is Map<String, dynamic>) {
        final serverTrip = Trip.fromJson(res);
        final currentTrips = getCachedTrips();
        final idx = currentTrips.indexWhere((t) => t.id == serverTrip.id);
        Trip finalTrip = serverTrip;
        if (idx != -1) {
          final localTrip = currentTrips[idx];
          final mergeResult = localTrip.mergeWithDetailed(serverTrip);
          finalTrip = mergeResult.mergedTrip;
          currentTrips[idx] = finalTrip;
          if (mergeResult.memberIdMap.isNotEmpty) {
            await storage.translateMemberIds(
              tripId: finalTrip.id,
              translationMap: mergeResult.memberIdMap,
            );
          }
        } else {
          currentTrips.insert(0, serverTrip);
        }
        await _saveTripsAndCache(currentTrips.map((t) => t.toJson()).toList());
        return finalTrip;
      }
    } on NotFoundException {
      final cachedLocal = getCachedTripById(tripId);
      if (cachedLocal != null) {
        await ensureTripPublished(cachedLocal);
      }
    } catch (_) {
      // Offline fallback
    }

    return getCachedTripById(tripId);
  }

  /// Ensures a locally created / legacy trip is registered on the backend with its inviteCode.
  Future<void> ensureTripPublished(Trip trip) async {
    try {
      await apiClient.post(
        '/trips',
        body: {
          'id': trip.id,
          'inviteCode': trip.inviteCode,
          'name': trip.name,
          'description': trip.description,
          'emoji': trip.emoji,
          'coverGradientIndex': trip.coverGradientIndex,
          'currencyCode': trip.currencyCode,
          'members': trip.members.map((m) => m.toJson()).toList(),
        },
      );
      final accountId =
          storage.getSavedUser()?['id']?.toString() ?? trip.creatorId;
      syncService.cloudSync.syncTrip(trip.toJson(), accountId: accountId);
    } catch (_) {
      // Non-fatal: keep local trip intact for offline use
    }
  }

  /// Fetches a non-sensitive preview of a trip by invite code before joining.
  Future<TripPreview?> getTripPreview(String inviteCode) async {
    final cleanCode = inviteCode.trim().toUpperCase().replaceAll(
      RegExp(r'[\s\-]'),
      '',
    );
    if (cleanCode.isEmpty) return null;

    // Check if trip is already cached locally
    final cached = getCachedTrips()
        .where(
          (t) =>
              t.inviteCode.toUpperCase() == cleanCode ||
              t.id.toUpperCase() == cleanCode,
        )
        .firstOrNull;

    if (cached != null) {
      final unclaimed = cached.members
          .where((m) => m.isUnclaimed)
          .map(
            (m) => UnclaimedMemberPreview(
              id: m.id,
              displayName: m.displayName,
              avatarUrl: m.avatarUrl,
              claimToken: m.claimToken,
            ),
          )
          .toList();

      return TripPreview(
        tripId: cached.id,
        name: cached.name,
        emoji: cached.emoji,
        coverGradientIndex: cached.coverGradientIndex,
        currencyCode: cached.currencyCode,
        creatorName:
            cached.members
                .where((m) => m.role == 'creator')
                .firstOrNull
                ?.displayName ??
            'A Kith user',
        memberCount: cached.members.length,
        lifecycleState: cached.lifecycleState.name,
        inviteCode: cached.inviteCode,
        unclaimedMembers: unclaimed,
      );
    }

    try {
      final res = await apiClient.get(
        '/trips/preview',
        queryParams: {'code': cleanCode},
      );
      if (res is Map<String, dynamic>) {
        return TripPreview.fromJson(res);
      }
    } on NotFoundException {
      return null;
    } on NetworkException {
      rethrow;
    } on SocketException {
      rethrow;
    } catch (e) {
      if (e is ApiException) {
        if (e is NotFoundException || e.code == 'NOT_FOUND' || e.statusCode == 404) {
          return null;
        }
        rethrow;
      }
      final s = e.toString().toLowerCase();
      if (s.contains('network') ||
          s.contains('socket') ||
          s.contains('connection') ||
          s.contains('timeout') ||
          s.contains('offline')) {
        rethrow;
      }
      return null;
    }
    return null;
  }

  /// Creates a new trip on the backend with the current user as creator.
  Future<Trip> createTrip({
    required String name,
    String? description,
    String emoji = '✈️',
    int coverGradientIndex = 0,
    String currencyCode = 'INR',
    required GuestUser creator,
    List<String> initialFriendNames = const [],
    String tripMode = 'split_only',
    DateTime? startedAt,
    DateTime? endDate,
  }) async {
    final tripId = 'trip_${_uuid.v4().replaceAll('-', '').substring(0, 12)}';
    final inviteCode = _generateInviteCode();
    final secureRandom = Random.secure();
    final secretBytes = List<int>.generate(
      16,
      (_) => secureRandom.nextInt(256),
    );
    final p2pTripSecret = secretBytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();

    final members = <TripMember>[
      TripMember(
        id: 'mbr_${const Uuid().v4().replaceAll('-', '').substring(0, 10)}',
        userId: creator.id,
        displayName: creator.displayName,
        avatarUrl: creator.avatarUrl,
        role: 'creator',
        status: 'claimed',
        isClaimed: true,
        joinedAt: DateTime.now(),
        upiId: creator.upiId,
      ),
    ];

    final seenFriendNames = <String>{};
    for (final friendName in initialFriendNames) {
      final trimmed = friendName.trim();
      if (trimmed.isNotEmpty && !seenFriendNames.contains(trimmed.toLowerCase())) {
        seenFriendNames.add(trimmed.toLowerCase());
        members.add(
          TripMember(
            id: 'mbr_${const Uuid().v4().replaceAll('-', '').substring(0, 10)}',
            userId:
                'unclaimed_${_uuid.v4().replaceAll('-', '').substring(0, 8)}',
            displayName: trimmed,
            role: 'member',
            isClaimed: false,
            isVirtualMember: true,
            claimToken:
                'clm_${_uuid.v4().replaceAll('-', '').substring(0, 10)}',
            joinedAt: DateTime.now(),
          ),
        );
      }
    }

    final payload = {
      'id': tripId,
      'inviteCode': inviteCode,
      'p2pTripSecret': p2pTripSecret,
      'p2p_trip_secret': p2pTripSecret,
      'name': name.trim(),
      'description': description?.trim(),
      'emoji': emoji,
      'coverGradientIndex': coverGradientIndex,
      'currencyCode': currencyCode,
      'initialFriendNames': initialFriendNames,
      'tripMode': tripMode,
      if (startedAt != null) 'startedAt': startedAt.toIso8601String(),
      if (endDate != null) 'endDate': endDate.toIso8601String(),
      'members': members.map((m) => m.toJson()).toList(),
    };

    final newTrip = Trip(
      id: tripId,
      name: name.trim(),
      description: description?.trim(),
      emoji: emoji,
      coverGradientIndex: coverGradientIndex,
      currencyCode: currencyCode,
      creatorId: creator.id,
      inviteCode: inviteCode,
      p2pTripSecret: p2pTripSecret,
      members: members,
      lifecycleState: TripLifecycle.active,
      tripMode: tripMode,
      startedAt: startedAt ?? DateTime.now(),
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    // 1. FAST LOCAL HYDRATION: Save to persistent local cache (< 5ms)
    final currentTrips = getCachedTrips();
    currentTrips.removeWhere((t) => t.id == newTrip.id);
    currentTrips.insert(0, newTrip);
    await _saveTripsAndCache(currentTrips.map((t) => t.toJson()).toList());
    eventBus?.emit(TripCreatedEvent(trip: newTrip));

    // 2. Ensure auth credentials are active on API client
    if (creator.anonymousToken.isNotEmpty) {
      apiClient.setAuthToken(creator.anonymousToken);
      realtimeClient?.setAuthToken(creator.anonymousToken);
    }

    // 3. Attempt direct synchronous creation on server when online
    try {
      final res = await apiClient.post('/trips', body: payload);
      if (res is Map<String, dynamic>) {
        final serverTrip = Trip.fromJson(res);
        final trips = getCachedTrips();
        final idx = trips.indexWhere((t) => t.id == serverTrip.id);
        Trip finalTrip = serverTrip;
        if (idx != -1) {
          final localTrip = trips[idx];
          final mergeResult = localTrip.mergeWithDetailed(serverTrip);
          finalTrip = mergeResult.mergedTrip;
          trips[idx] = finalTrip;
          if (mergeResult.memberIdMap.isNotEmpty) {
            await storage.translateMemberIds(
              tripId: finalTrip.id,
              translationMap: mergeResult.memberIdMap,
            );
          }
        } else {
          final mergeResult = newTrip.mergeWithDetailed(serverTrip);
          finalTrip = mergeResult.mergedTrip;
          trips.insert(0, finalTrip);
          if (mergeResult.memberIdMap.isNotEmpty) {
            await storage.translateMemberIds(
              tripId: finalTrip.id,
              translationMap: mergeResult.memberIdMap,
            );
          }
        }
        await _saveTripsAndCache(trips.map((t) => t.toJson()).toList());
        eventBus?.emit(TripCreatedEvent(trip: finalTrip));
        return finalTrip;
      }
    } catch (_) {
      // 4. Offline / network failure: enqueue mutation with non-blocking background flush
      await syncService.enqueueMutation(
        MutationType.createTrip,
        payload,
        idempotencyKey: tripId,
        backgroundApiClient: apiClient,
      );
    }

    return newTrip;
  }

  /// Joins a trip via 6-digit alphanumeric invite code, with optional explicit participant claiming.
  Future<Trip> joinTrip({
    required String inviteCodeOrId,
    required GuestUser user,
    String? claimMemberId,
    String? claimToken,
    String? p2pTripSecret,
    bool autoClaimByName = false,
    bool joinAsNewMember = false,
  }) async {
    final cleanCode = inviteCodeOrId.trim().toUpperCase().replaceAll(
      RegExp(r'[\s\-]'),
      '',
    );
    if (cleanCode.isEmpty) {
      throw const ValidationException(
        message: 'Please enter a valid 6-digit invite code.',
      );
    }

    // Ensure authorization header is set with current session token
    if (user.anonymousToken.isNotEmpty) {
      apiClient.setAuthToken(user.anonymousToken);
      realtimeClient?.setAuthToken(user.anonymousToken);
    }

    final payload = <String, dynamic>{
      'inviteCode': cleanCode,
      if (p2pTripSecret != null && p2pTripSecret.isNotEmpty)
        'p2pTripSecret': p2pTripSecret,
      if (claimMemberId != null && claimMemberId.isNotEmpty)
        'claimMemberId': claimMemberId,
      if (claimToken != null && claimToken.isNotEmpty) 'claimToken': claimToken,
      if (joinAsNewMember || ((claimMemberId == null || claimMemberId.isEmpty) && !autoClaimByName))
        'joinAsNewMember': true,
    };

    try {
      dynamic res;
      try {
        res = await apiClient.post('/trips/join', body: payload);
      } on ApiException catch (e) {
        final msgLower = e.message.toLowerCase();
        final isAuthFailure =
            (e is UnauthorizedException || e.statusCode == 401) &&
            !msgLower.contains('claim token');
        final ensurer = sessionEnsurer ?? authService?.ensureValidSession;
        if (isAuthFailure && ensurer != null) {
          final refreshedUser = await ensurer();
          if (refreshedUser != null) {
            if (refreshedUser.anonymousToken.isNotEmpty) {
              apiClient.setAuthToken(refreshedUser.anonymousToken);
              realtimeClient?.setAuthToken(refreshedUser.anonymousToken);
            }
            res = await apiClient.post('/trips/join', body: payload);
          } else {
            rethrow;
          }
        } else {
          rethrow;
        }
      }
      if (res is Map<String, dynamic>) {
        final serverTrip = Trip.fromJson(res);
        final currentTrips = getCachedTrips();
        final idx = currentTrips.indexWhere((t) => t.id == serverTrip.id);
        Trip finalTrip = serverTrip;
        if (idx != -1) {
          final localTrip = currentTrips[idx];
          final mergeResult = localTrip.mergeWithDetailed(serverTrip);
          finalTrip = mergeResult.mergedTrip;
          currentTrips[idx] = finalTrip;
          if (mergeResult.memberIdMap.isNotEmpty) {
            await storage.translateMemberIds(
              tripId: finalTrip.id,
              translationMap: mergeResult.memberIdMap,
            );
          }
        } else {
          currentTrips.insert(0, serverTrip);
        }
        await storage.removeLeftTripId(finalTrip.id, userId: user.id);
        await _saveTripsAndCache(currentTrips.map((t) => t.toJson()).toList());
        try {
          final accountId =
              storage.getSavedUser()?['id']?.toString() ?? finalTrip.creatorId;
          syncService.cloudSync.syncTrip(
            finalTrip.toJson(),
            accountId: accountId,
          );
        } catch (_) {}
        eventBus?.emit(TripJoinedEvent(trip: finalTrip));
        return finalTrip;
      }
    } on NotFoundException {
      // Check if trip is in local cache (e.g. newly created on this device / offline)
      final trips = getCachedTrips();
      final match = trips
          .where(
            (t) =>
                t.inviteCode.toUpperCase() == cleanCode ||
                t.id.toUpperCase() == cleanCode,
          )
          .firstOrNull;
      if (match != null) {
        final updatedTrip = _processLocalJoin(
          match,
          user,
          claimMemberId: claimMemberId,
          claimToken: claimToken,
          autoClaimByName: autoClaimByName,
        );
        final idx = trips.indexWhere((t) => t.id == match.id);
        if (idx != -1) {
          trips[idx] = updatedTrip;
        } else {
          trips.insert(0, updatedTrip);
        }
        await _saveTripsAndCache(trips.map((t) => t.toJson()).toList());
        final joinMutationPayload = {
          ...payload,
          'tripId': updatedTrip.id,
          'user': user.toJson(),
          'member': updatedTrip.members.where((m) => m.userId == user.id).firstOrNull?.toJson(),
        };
        await syncService.enqueueMutation(MutationType.joinTrip, joinMutationPayload);
        eventBus?.emit(TripJoinedEvent(trip: updatedTrip));
        return updatedTrip;
      }
      throw NotFoundException(
        message:
            'Trip code "$cleanCode" not found or not synced by host yet — ask the host to open the trip while online.',
      );
    } on NetworkException {
      // Check if trip was previously cached on this device
      final trips = getCachedTrips();
      final match = trips
          .where(
            (t) =>
                t.inviteCode.toUpperCase() == cleanCode ||
                t.id.toUpperCase() == cleanCode,
          )
          .firstOrNull;
      if (match != null) {
        final updatedTrip = _processLocalJoin(
          match,
          user,
          claimMemberId: claimMemberId,
          claimToken: claimToken,
          autoClaimByName: autoClaimByName,
        );
        final idx = trips.indexWhere((t) => t.id == match.id);
        if (idx != -1) {
          trips[idx] = updatedTrip;
        } else {
          trips.add(updatedTrip);
        }
        await _saveTripsAndCache(trips.map((t) => t.toJson()).toList());
        final joinMutationPayload = {
          ...payload,
          'tripId': updatedTrip.id,
          'user': user.toJson(),
          'member': updatedTrip.members.where((m) => m.userId == user.id).firstOrNull?.toJson(),
        };
        await syncService.enqueueMutation(MutationType.joinTrip, joinMutationPayload);
        eventBus?.emit(TripJoinedEvent(trip: updatedTrip));
        return updatedTrip;
      }
      throw const NetworkException(
        message: "You're offline. Reconnect to join this trip.",
      );
    } on ApiException catch (e) {
      // If server returned a trip in conflict/already-joined scenario
      if (e.details is Map<String, dynamic> && e.details.containsKey('trip')) {
        final trip = Trip.fromJson(e.details['trip'] as Map<String, dynamic>);
        return trip;
      }
      // If local cache has the trip (e.g. offline or local test session), update local cache
      final trips = getCachedTrips();
      final match = trips
          .where(
            (t) =>
                t.inviteCode.toUpperCase() == cleanCode ||
                t.id.toUpperCase() == cleanCode,
          )
          .firstOrNull;
      if (match != null) {
        final updatedTrip = _processLocalJoin(
          match,
          user,
          claimMemberId: claimMemberId,
          claimToken: claimToken,
          autoClaimByName: autoClaimByName,
        );
        final idx = trips.indexWhere((t) => t.id == match.id);
        if (idx != -1) {
          trips[idx] = updatedTrip;
        } else {
          trips.add(updatedTrip);
        }
        await _saveTripsAndCache(trips.map((t) => t.toJson()).toList());
        final joinMutationPayload = {
          ...payload,
          'tripId': updatedTrip.id,
          'user': user.toJson(),
          'member': updatedTrip.members.where((m) => m.userId == user.id).firstOrNull?.toJson(),
        };
        await syncService.enqueueMutation(MutationType.joinTrip, joinMutationPayload);
        eventBus?.emit(TripJoinedEvent(trip: updatedTrip));
        return updatedTrip;
      }
      rethrow;
    } catch (e) {
      // Offline fallback: check local cache
      final trips = getCachedTrips();
      final match = trips
          .where(
            (t) =>
                t.inviteCode.toUpperCase() == cleanCode ||
                t.id.toUpperCase() == cleanCode,
          )
          .firstOrNull;
      if (match != null) {
        final updatedTrip = _processLocalJoin(
          match,
          user,
          claimMemberId: claimMemberId,
          claimToken: claimToken,
          autoClaimByName: autoClaimByName,
        );
        final idx = trips.indexWhere((t) => t.id == match.id);
        if (idx != -1) {
          trips[idx] = updatedTrip;
        } else {
          trips.add(updatedTrip);
        }
        await _saveTripsAndCache(trips.map((t) => t.toJson()).toList());
        final joinMutationPayload = {
          ...payload,
          'tripId': updatedTrip.id,
          'user': user.toJson(),
          'member': updatedTrip.members.where((m) => m.userId == user.id).firstOrNull?.toJson(),
        };
        await syncService.enqueueMutation(MutationType.joinTrip, joinMutationPayload);
        eventBus?.emit(TripJoinedEvent(trip: updatedTrip));
        return updatedTrip;
      }
      throw NetworkException(message: "Could not join trip: $e");
    }

    throw const NotFoundException(
      message: 'Could not resolve trip for this invite code.',
    );
  }

  Trip _processLocalJoin(
    Trip match,
    GuestUser user, {
    String? claimMemberId,
    String? claimToken,
    bool autoClaimByName = false,
  }) {
    return processLocalParticipantClaim(
      match,
      user,
      claimMemberId: claimMemberId,
      claimToken: claimToken,
      autoClaimByName: autoClaimByName,
    );
  }

  static Trip processLocalParticipantClaim(
    Trip match,
    GuestUser user, {
    String? claimMemberId,
    String? claimToken,
    bool autoClaimByName = false,
  }) {
    // 1. Idempotency Check: if this user is already a member of this trip
    final existingUserMember = match.members.where((m) => m.userId == user.id).firstOrNull;
    if (existingUserMember != null) {
      // If the caller requested to claim a DIFFERENT member while already in trip, prevent duplicate linking
      if (claimMemberId != null && claimMemberId.isNotEmpty && claimMemberId != existingUserMember.id) {
        throw const ConflictException(
          message: 'User is already a member of this trip under another participant profile.',
        );
      }
      return match;
    }

    final updatedMembers = List<TripMember>.from(match.members);

    // 2. Explicit participant claiming
    if (claimMemberId != null && claimMemberId.isNotEmpty) {
      final existingIndex = updatedMembers.indexWhere((m) => m.id == claimMemberId);
      if (existingIndex == -1) {
        throw const ValidationException(
          message: 'Participant does not belong to this trip.',
        );
      }

      final targetMember = updatedMembers[existingIndex];

      // Prevent claiming an already claimed participant
      if (!targetMember.isUnclaimed || (targetMember.isClaimed && !targetMember.isVirtual)) {
        throw const ConflictException(
          message: 'This participant has already been claimed.',
        );
      }

      // Secure claimToken validation: If a claimToken was provided, verify it matches
      if (claimToken != null && claimToken.trim().isNotEmpty) {
        if (targetMember.claimToken != null &&
            targetMember.claimToken!.trim().isNotEmpty &&
            claimToken.trim() != targetMember.claimToken!.trim()) {
          throw const UnauthorizedException(
            message: 'Invalid claim token for this participant.',
          );
        }
      }
      // If no claimToken was provided, possession of the valid trip invite code authorizes
      // claiming an unclaimed participant in this trip.

      // Legitimate claim: update participant profile preserving ID and expense splits
      updatedMembers[existingIndex] = targetMember.copyWith(
        userId: user.id,
        displayName: user.displayName.trim().isNotEmpty
            ? user.displayName.trim()
            : targetMember.displayName,
        avatarUrl: user.avatarUrl ?? targetMember.avatarUrl,
        isVirtualMember: false,
        isClaimed: true,
        status: 'claimed',
        role: 'member',
        joinedAt: DateTime.now(),
        upiId: user.upiId ?? targetMember.upiId,
      );

      return match.copyWith(
        members: updatedMembers,
        updatedAt: DateTime.now(),
      );
    }

    // 3. Auto-claim matching unclaimed virtual placeholder by display name (optional, disabled by default)
    // When autoClaimByName is enabled and no claimMemberId is specified, check if there is an
    // unclaimed virtual placeholder matching user.displayName (case-insensitive).
    if (autoClaimByName) {
      final userTrimmedName = user.displayName.trim().toLowerCase();
      if (userTrimmedName.isNotEmpty) {
        final candidateVirtualIndex = updatedMembers.indexWhere((m) =>
            m.isUnclaimed &&
            m.displayName.trim().isNotEmpty &&
            m.displayName.trim().toLowerCase() == userTrimmedName);

        if (candidateVirtualIndex != -1) {
          final targetMember = updatedMembers[candidateVirtualIndex];
          updatedMembers[candidateVirtualIndex] = targetMember.copyWith(
            userId: user.id,
            displayName: user.displayName.trim().isNotEmpty
                ? user.displayName.trim()
                : targetMember.displayName,
            avatarUrl: user.avatarUrl ?? targetMember.avatarUrl,
            isVirtualMember: false,
            isClaimed: true,
            status: 'claimed',
            role: 'member',
            joinedAt: DateTime.now(),
            upiId: user.upiId ?? targetMember.upiId,
          );

          return match.copyWith(
            members: updatedMembers,
            updatedAt: DateTime.now(),
          );
        }
      }
    }

    // 4. New member join (when no claimMemberId specified and no matching placeholder found)
    final newMember = TripMember(
      id: 'mbr_${const Uuid().v4().replaceAll('-', '').substring(0, 10)}',
      userId: user.id,
      displayName: user.displayName,
      avatarUrl: user.avatarUrl,
      role: 'member',
      status: 'claimed',
      isClaimed: true,
      isVirtualMember: false,
      joinedAt: DateTime.now(),
      upiId: user.upiId,
    );
    updatedMembers.add(newMember);

    return match.copyWith(members: updatedMembers, updatedAt: DateTime.now());
  }

  /// Rotates the 128-bit P2P trip secret, increments trip revision,
  /// and propagates the rotation via cloud sync to all authorized members.
  Future<Trip> rotateP2PTripSecret(String tripId) async {
    final tripsJson = storage.getSavedTrips();
    final index = tripsJson.indexWhere((t) => t['id'] == tripId);
    if (index == -1) {
      throw const NotFoundException(
        message: 'Trip not found for secret rotation',
      );
    }

    final secureRandom = Random.secure();
    final secretBytes = List<int>.generate(
      16,
      (_) => secureRandom.nextInt(256),
    );
    final newSecret = secretBytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();

    final currentTrip = Trip.fromJson(tripsJson[index]);
    final updatedTrip = currentTrip.copyWith(
      p2pTripSecret: newSecret,
      revision: currentTrip.revision + 1,
    );

    tripsJson[index] = updatedTrip.toJson();
    await _saveTripsAndCache(tripsJson);

    final payload = {
      'id': tripId,
      'p2pTripSecret': newSecret,
      'p2p_trip_secret': newSecret,
      'revision': updatedTrip.revision,
    };

    await syncService.enqueueMutation(
      MutationType.updateTripLifecycle,
      payload,
    );

    eventBus?.emit(TripUpdatedEvent(trip: updatedTrip));
    return updatedTrip;
  }

  /// Updates the lifecycle of a trip (e.g. active -> completed).
  Future<Trip> updateLifecycle({
    required String tripId,
    required TripLifecycle newLifecycle,
  }) async {
    final trips = await getTrips();
    final index = trips.indexWhere((t) => t.id == tripId);
    if (index == -1) {
      throw StateError('Trip not found');
    }

    // Only the trip creator can transition a trip to completed or settled
    final currentUser = storage.getSavedUser();
    final currentUserId = currentUser?['id'] as String? ?? currentUser?['accountId'] as String?;
    final targetTrip = trips[index];
    final isCreator = currentUserId != null &&
        (targetTrip.creatorId == currentUserId ||
            targetTrip.members.any((m) => m.userId == currentUserId && m.isCreator));
    if (!isCreator &&
        (newLifecycle == TripLifecycle.completed ||
            newLifecycle == TripLifecycle.settled)) {
      throw StateError('Only the trip creator can complete or settle this trip.');
    }

    // Determine target local lifecycle:
    // If completing a trip and pending un-synced operations exist for this trip,
    // transition locally to `completing` ("Finishing sync") rather than jumping to `completed`.
    final pendingFinancialMutations = syncService
        .getPendingMutationsForTrip(tripId)
        .where(
          (m) =>
              m.type == MutationType.addExpense ||
              m.type == MutationType.updateExpense ||
              m.type == MutationType.deleteExpense ||
              m.type == MutationType.recordTripSettlement ||
              m.type == MutationType.confirmTripSettlement ||
              m.type == MutationType.disputeTripSettlement ||
              m.type == MutationType.submitSettlementProof,
        )
        .toList();
    TripLifecycle targetLocalState = newLifecycle;
    if (newLifecycle == TripLifecycle.completed &&
        pendingFinancialMutations.isNotEmpty) {
      targetLocalState = TripLifecycle.completing;
    }

    final updatedTrip = trips[index].copyWith(
      lifecycleState: targetLocalState,
      updatedAt: DateTime.now(),
    );

    trips[index] = updatedTrip;
    await _saveTripsAndCache(trips.map((t) => t.toJson()).toList());

    // Record local activity
    final log = ActivityLog(
      id: 'act_${_uuid.v4().replaceAll('-', '').substring(0, 10)}',
      tripId: tripId,
      type: 'lifecycle_updated',
      actorId: trips[index].creatorId,
      actorName: 'Creator',
      description: targetLocalState == TripLifecycle.completing
          ? 'Finishing sync for trip completion'
          : 'Changed trip state to ${newLifecycle.displayName.toUpperCase()}',
      createdAt: DateTime.now(),
      metadata: {
        'lifecycleState': targetLocalState.name,
        'targetLifecycle': newLifecycle.name,
      },
    );
    await addLocalActivityLog(tripId, log);

    // Enqueue mutation with dependency list of all pending mutations for this trip
    final dependencyIds = pendingFinancialMutations.map((m) => m.id).toList();
    await syncService.enqueueMutation(
      MutationType.updateTripLifecycle,
      {'tripId': tripId, 'lifecycleState': newLifecycle.name},
      idempotencyKey: 'life_${tripId}_${newLifecycle.name}',
      dependsOn: dependencyIds,
      backgroundApiClient: apiClient,
    );

    eventBus?.emit(TripUpdatedEvent(trip: updatedTrip));
    return updatedTrip;
  }

  /// Fetches authoritative multi-participant synchronization status for a trip.
  Future<TripSyncStatus> getTripSyncStatus(String tripId) async {
    final res = await apiClient.get('/trips/$tripId/sync-status');
    if (res is Map<String, dynamic>) {
      return TripSyncStatus.fromJson(res);
    }
    throw const NetworkException(
      message: 'Invalid response from sync status endpoint',
    );
  }

  /// Fetches detailed smart completion status including member presence, active requests, and reopening status.
  Future<TripCompletionDetail> getTripCompletionStatus(String tripId) async {
    final res = await apiClient.get('/trips/$tripId/completion-status');
    if (res is Map<String, dynamic>) {
      return TripCompletionDetail.fromJson(res);
    }
    throw const NetworkException(
      message: 'Invalid response from completion status endpoint',
    );
  }

  /// Sends a presence heartbeat to the server for [tripId].
  Future<void> sendHeartbeat(String tripId) async {
    try {
      await apiClient.post('/trips/$tripId/heartbeat');
    } catch (_) {
      // Heartbeats are non-blocking / best-effort
    }
  }

  /// Requests completion consent from an individual member.
  Future<TripCompletionRequest> requestCompletionConsent(
    String tripId,
    String memberId,
  ) async {
    final res = await apiClient.post(
      '/trips/$tripId/completion-requests',
      body: {'memberId': memberId},
    );
    if (res is Map<String, dynamic>) {
      return TripCompletionRequest.fromJson(res);
    }
    throw const NetworkException(message: 'Failed to request member consent');
  }

  /// Requests completion consent in batch from all unconfirmed members.
  Future<List<TripCompletionRequest>> batchRequestCompletionConsent(
    String tripId,
  ) async {
    final res = await apiClient.post(
      '/trips/$tripId/completion-requests/batch',
    );
    if (res is List) {
      return res
          .map((e) => TripCompletionRequest.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// Responds to a completion consent request with [response] ('YES' or 'NO') and optional [note].
  Future<TripCompletionRequest> respondCompletionConsent(
    String tripId,
    String requestId,
    String response, {
    String? note,
  }) async {
    final res = await apiClient.post(
      '/trips/$tripId/completion-requests/$requestId/respond',
      body: {'response': response, 'note': note},
    );
    if (res is Map<String, dynamic>) {
      return TripCompletionRequest.fromJson(res);
    }
    throw const NetworkException(message: 'Failed to submit completion response');
  }

  /// Fetches all completion consent requests for [tripId].
  Future<List<TripCompletionRequest>> getCompletionRequests(String tripId) async {
    final res = await apiClient.get('/trips/$tripId/completion-requests');
    if (res is List) {
      return res
          .map((e) => TripCompletionRequest.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// Requests reopening of a completed or settled trip.
  Future<TripReopeningRequest> requestTripReopening(
    String tripId, {
    required String reasonCategory,
    String? note,
  }) async {
    final res = await apiClient.post(
      '/trips/$tripId/reopening-requests',
      body: {'reasonCategory': reasonCategory, 'note': note},
    );
    if (res is Map<String, dynamic>) {
      return TripReopeningRequest.fromJson(res);
    }
    throw const NetworkException(message: 'Failed to submit reopening request');
  }

  /// Reviews a trip reopening request (owner only) with [action] ('APPROVE' or 'REJECT').
  Future<Map<String, dynamic>> reviewTripReopening(
    String tripId,
    String requestId, {
    required String action,
    String? reviewNote,
  }) async {
    final res = await apiClient.post(
      '/trips/$tripId/reopening-requests/$requestId/review',
      body: {'action': action, 'reviewNote': reviewNote},
    );
    if (res is Map<String, dynamic>) {
      return res;
    }
    throw const NetworkException(message: 'Failed to review reopening request');
  }

  /// Fetches all reopening requests for [tripId].
  Future<List<TripReopeningRequest>> getReopeningRequests(String tripId) async {
    final res = await apiClient.get('/trips/$tripId/reopening-requests');
    if (res is List) {
      return res
          .map((e) => TripReopeningRequest.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// Fetches lifecycle transition audit history for [tripId].
  Future<List<TripLifecycleHistoryEntry>> getLifecycleHistory(String tripId) async {
    final res = await apiClient.get('/trips/$tripId/lifecycle-history');
    if (res is List) {
      return res
          .map((e) => TripLifecycleHistoryEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// Broadcasts a real-time sync request to all online participants in the trip.
  Future<void> requestTripSync(String tripId) async {
    try {
      await apiClient.post('/trips/$tripId/request-sync');
    } catch (_) {
      // Best-effort realtime trigger
    }
  }

  /// Reports current device synchronization acknowledgment up to [revision].
  Future<void> acknowledgeSync(
    String tripId, {
    required int revision,
    int pendingCount = 0,
  }) async {
    try {
      await apiClient.post(
        '/trips/$tripId/ack-sync',
        body: {'revision': revision, 'pendingCount': pendingCount},
      );
    } catch (_) {
      // Best-effort acknowledgment
    }
  }

  /// Requests all un-synced members to flush their offline expenses via push + WebSocket
  /// (`TRIP_COMPLETION_REQUESTED`) so the host can close the trip.
  Future<Map<String, dynamic>> requestCompletionSync({
    required String tripId,
    List<String> unSyncedMemberIds = const [],
    List<String> skippedMemberIds = const [],
  }) async {
    final res = await apiClient.post(
      '/trips/$tripId/request-completion-sync',
      body: {
        'unSyncedMemberIds': unSyncedMemberIds,
        'skippedMemberIds': skippedMemberIds,
      },
    );
    if (res is Map<String, dynamic>) {
      return res;
    }
    throw const NetworkException(message: 'Failed to send completion sync request');
  }

  /// Atomically completes a trip with server-side sync verification, member consent, and concurrency protection.
  /// Rule: The trip owner MUST be online. If offline, completion is blocked without local queue bypass.
  Future<Trip> completeTrip({
    required String tripId,
    required String completionMode, // 'NORMAL' or 'FORCED_WITH_PENDING_SYNC'
    int? expectedRevision,
    bool isOwnerOnline = true,
    List<String> skippedMemberIds = const [],
    bool forceComplete = false,
  }) async {
    debugPrint(
      '[TripRepository] TRIP COMPLETION REQUEST: tripId=$tripId, mode=$completionMode, isOwnerOnline=$isOwnerOnline, skipped=${skippedMemberIds.length}, force=$forceComplete',
    );


    if (!isOwnerOnline) {
      throw const NetworkException(
        message: "You're currently offline. Connect to the internet before completing this trip.",
      );
    }

    final normalizedMode = forceComplete ? 'FORCED_WITH_PENDING_SYNC' : completionMode.toUpperCase();
    if (normalizedMode == 'NORMAL') {
      try {
        await syncService.flushQueue(apiClient, force: true);
      } catch (_) {
        // The pending-queue check below decides whether completion may proceed.
      }
      if (syncService.hasPendingMutationsForTrip(tripId)) {
        throw const NetworkException(
          message: 'Some expenses are still waiting to sync. Please synchronize them before completing this trip.',
        );
      }
    }

    try {
      final res = await apiClient.post(
        '/trips/$tripId/complete',
        body: {
          'completionMode': normalizedMode,
          'expectedRevision': expectedRevision,
          'isOwnerOnline': isOwnerOnline,
          if (skippedMemberIds.isNotEmpty) 'skippedMemberIds': skippedMemberIds,
          if (forceComplete) 'forceComplete': true,
        },
      );

      if (res is Map<String, dynamic>) {
        final completedTrip = Trip.fromJson(res);
        debugPrint(
          '[TripRepository] SERVER COMPLETION RESULT: tripId=${completedTrip.id}, status=${completedTrip.lifecycleState.name}',
        );

        // 1. Immediately update local storage cache with completed trip
        final cached = getCachedTrips();
        final idx = cached.indexWhere((t) => t.id == tripId);
        if (idx != -1) {
          cached[idx] = completedTrip;
        } else {
          cached.insert(0, completedTrip);
        }
        await _saveTripsAndCache(cached.map((t) => t.toJson()).toList());

        // 2. Fetch authoritative full remote list in background without dropping completed trip
        try {
          final remoteTrips = await getTrips();
          final rIdx = remoteTrips.indexWhere((t) => t.id == tripId);
          if (rIdx != -1) {
            remoteTrips[rIdx] = completedTrip;
            await _saveTripsAndCache(remoteTrips.map((t) => t.toJson()).toList());
          }
        } catch (_) {}

        eventBus?.emit(TripUpdatedEvent(trip: completedTrip));
        return completedTrip;
      }
    } on NetworkException {
      // Re-throw authoritative network exception: Rule 2 strictly prohibits silent local offline completion bypass
      rethrow;
    } catch (e) {
      rethrow;
    }

    throw const NetworkException(message: 'Failed to complete trip on server');
  }

  /// Adds an additional member to a trip (virtual or unclaimed participant).
  /// Leaves [tripId] without deleting expenses, splits, or settlements.
  /// Converts [currentUserId]'s `TripMember` record in-place into an unclaimed
  /// `VIRTUAL_CONVERTED` member (`isVirtualMember: true`, `userId: ''`) and
  /// removes the trip from the leaving user's active local trips list.
  Future<Trip> leaveTrip({
    required String tripId,
    required String currentUserId,
  }) async {
    final trips = getCachedTrips();
    final index = trips.indexWhere((t) => t.id == tripId);
    if (index == -1) throw StateError('Trip not found');

    final trip = trips[index];
    final currentUserKithId = storage.getSavedUser()?['kithId']?.toString();
    final activeMember = trip.members
        .where(
          (m) =>
              !m.isMerged &&
              (m.userId == currentUserId ||
                  m.id == currentUserId ||
                  (currentUserKithId != null &&
                      currentUserKithId.isNotEmpty &&
                      m.userId == currentUserKithId)),
        )
        .firstOrNull;

    final isCreatorLeaving =
        trip.creatorId == currentUserId || activeMember?.role == 'creator';
    if (isCreatorLeaving) {
      throw const CreatorCannotLeaveException();
    }

    if (activeMember == null) {
      throw StateError('You are not an active member of this trip');
    }

    final now = DateTime.now();
    final updatedMembers = trip.members.map((m) {
      if (m.id == activeMember.id) {
        return m.copyWith(
          displayName: TripMember.sanitizeDisplayName(m.displayName),
          userId: '',
          role: 'member',
          status: 'VIRTUAL_CONVERTED',
          isClaimed: false,
          isVirtualMember: true,
        );
      }
      return m;
    }).toList();

    final convertedTrip = trip.copyWith(
      members: updatedMembers,
      updatedAt: now,
    );

    final clientMutationId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: activeMember.id,
      operationType: 'leaveTrip',
      logicalTimestampMs: now.millisecondsSinceEpoch,
    );

    final mutationPayload = {
      'tripId': tripId,
      'memberId': activeMember.id,
      'isLeaveTrip': true,
      'clientMutationId': clientMutationId,
      'client_mutation_id': clientMutationId,
    };

    final queue = syncService.getAllMutations();
    final mutation = SyncMutation(
      id: _uuid.v4(),
      clientMutationId: clientMutationId,
      idempotencyKey: clientMutationId,
      userId: currentUserId,
      type: MutationType.convertMemberToVirtual,
      payload: mutationPayload,
      createdAt: now,
      syncState: SyncState.localPending,
      outboxStatus: OutboxStatus.pending,
      originDeviceId: storage.getDeviceId(),
    );
    queue.add(mutation);

    // Record left_trip_ids scoped to leaving user so stale sync responses cannot re-add this trip
    await storage.addLeftTripId(tripId, userId: currentUserId);

    // Remove trip from leaving user's active local trips list
    final remainingTrips = trips.where((t) => t.id != tripId).toList();
    await storage.commitAtomicMutationBatch(
      updatedTrips: remainingTrips.map((t) => t.toJson()).toList(),
      updatedOutbox: queue.map((m) => m.toJson()).toList(),
    );
    _cachedTripsInMemory = remainingTrips;

    try {
      await apiClient.post(
        '/trips/$tripId/leave',
        body: mutationPayload,
      );
      await syncService.markMutationAcked(mutation);
    } on ApiException catch (e) {
      if (e.statusCode == 403 && e.code == 'CREATOR_CANNOT_LEAVE') {
        await storage.removeLeftTripId(tripId, userId: currentUserId);
        await syncService.markMutationAcked(mutation);
        await _saveTripsAndCache(trips.map((t) => t.toJson()).toList(), trips);
        throw CreatorCannotLeaveException(e.message);
      }
      // Other transient failures remain safely queued in outbox
    } catch (_) {
      // Offline / transient network failure remains safely queued in outbox
    }

    return convertedTrip;
  }

  /// Creator-only permanent cascade delete for both active and completed trips.
  Future<void> deleteTrip(String tripId) async {
    final currentUserId = storage.getSavedUser()?['id']?.toString();
    if (currentUserId == null || currentUserId.isEmpty) {
      throw StateError('No active user found');
    }

    final trips = getCachedTrips();
    final idx = trips.indexWhere((t) => t.id == tripId);
    if (idx == -1) {
      throw StateError('Trip not found');
    }
    final trip = trips[idx];
    final activeMember = trip.members.where((m) => m.userId == currentUserId).firstOrNull;
    final isCreator = trip.creatorId == currentUserId || (activeMember?.role == 'creator');
    final isParticipant = activeMember != null || isCreator;
    final isCompleted =
        trip.lifecycleState == TripLifecycle.completed ||
        trip.lifecycleState == TripLifecycle.completedWithPendingChanges ||
        trip.lifecycleState == TripLifecycle.settled;

    if (!isCompleted && !isCreator) {
      throw ApiException(
        statusCode: 403,
        code: 'FORBIDDEN',
        message: 'Only the trip creator can delete an active trip',
      );
    }
    if (isCompleted && !isParticipant) {
      throw ApiException(
        statusCode: 403,
        code: 'FORBIDDEN',
        message: 'You are not a participant of this trip',
      );
    }

    final now = DateTime.now();
    final clientMutationId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: tripId,
      operationType: 'deleteTrip',
      logicalTimestampMs: now.millisecondsSinceEpoch,
    );

    final queue = syncService.getAllMutations();
    final mutation = SyncMutation(
      id: _uuid.v4(),
      clientMutationId: clientMutationId,
      idempotencyKey: clientMutationId,
      userId: currentUserId,
      type: MutationType.deleteTrip,
      payload: {
        'tripId': tripId,
        'clientMutationId': clientMutationId,
        'client_mutation_id': clientMutationId,
      },
      createdAt: now,
      syncState: SyncState.localPending,
      outboxStatus: OutboxStatus.pending,
      originDeviceId: storage.getDeviceId(),
    );
    queue.add(mutation);

    final remainingTrips = trips.where((t) => t.id != tripId).toList();
    if (isCreator) {
      final deletedSnapshot = trip.copyWith(
        lifecycleState: TripLifecycle.completed,
        isDeletedByCreator: true,
        deletedAt: now,
        completedAt: trip.completedAt ?? now,
        completedBy: trip.completedBy ?? currentUserId,
        updatedAt: now,
      );
      await storage.addDeletedTrip(deletedSnapshot.toJson());
    }
    await storage.commitAtomicMutationBatch(
      updatedTrips: remainingTrips.map((t) => t.toJson()).toList(),
      updatedOutbox: queue.map((m) => m.toJson()).toList(),
    );
    if (!isCreator) {
      await storage.deleteTripCascade(tripId);
    }
    _cachedTripsInMemory = remainingTrips;
    eventBus?.emit(TripDeletedEvent(tripId: tripId, deletedBy: currentUserId));

    try {
      await apiClient.deleteWithOptions(
        '/trips/$tripId',
        body: {
          'clientMutationId': clientMutationId,
          'client_mutation_id': clientMutationId,
        },
      );
      await syncService.markMutationAcked(mutation);
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        await syncService.markMutationAcked(mutation);
      } else if (e.statusCode == 403) {
        await syncService.markMutationAcked(mutation);
        rethrow;
      }
      // Transient errors remain queued in outbox
    } catch (_) {
      // Offline / transient network failure remains safely queued in outbox
    }
  }

  /// Returns creator-deleted trips stored in the creator's Deleted Trips bin.
  Future<List<Trip>> getDeletedTrips({bool syncRemote = true}) async {
    final currentUserId = storage.getSavedUser()?['id']?.toString();
    final localById = <String, Trip>{};
    for (final raw in storage.getSavedDeletedTrips()) {
      final t = Trip.fromJson(raw);
      if (currentUserId == null || t.isCreator(currentUserId)) {
        localById[t.id] = t;
      }
    }

    if (syncRemote && currentUserId != null && currentUserId.isNotEmpty) {
      try {
        final res = await apiClient.get('/trips/deleted');
        if (res is List) {
          final remoteList = <Map<String, dynamic>>[];
          for (final item in res) {
            if (item is Map) {
              final map = Map<String, dynamic>.from(item);
              final t = Trip.fromJson(map);
              localById[t.id] = t;
              remoteList.add(t.toJson());
            }
          }
          if (remoteList.isNotEmpty) {
            await storage.saveDeletedTrips(
              localById.values.map((t) => t.toJson()).toList(),
            );
          }
        }
      } catch (_) {
        // Offline / transient errors fall back to local bin cache.
      }
    }

    final result = localById.values.toList()
      ..sort((a, b) => (b.deletedAt ?? b.updatedAt).compareTo(a.deletedAt ?? a.updatedAt));
    return result;
  }

  /// Creator-only: Reopens a deleted (or completed) trip back to `active`,
  /// restoring it from the Deleted Trips bin into the main active trips list.
  Future<Trip> reopenTrip(String tripId, {String? requestId}) async {
    final currentUserId = storage.getSavedUser()?['id']?.toString();
    if (currentUserId == null || currentUserId.isEmpty) {
      throw StateError('No active user found');
    }

    Trip? restored;
    try {
      final res = await apiClient.post(
        '/trips/$tripId/reopen',
        body: requestId != null ? {'requestId': requestId} : {},
      );
      if (res is Map<String, dynamic>) {
        restored = Trip.fromJson(res);
      } else if (res is Map) {
        restored = Trip.fromJson(Map<String, dynamic>.from(res));
      }
    } on ApiException catch (e) {
      if (e.statusCode == 403) rethrow;
      // Offline / transient network errors fall back to local reopen.
    } catch (_) {
      // Offline fallback below
    }

    final now = DateTime.now();
    if (restored == null) {
      final binTrip = storage
          .getSavedDeletedTrips()
          .where((t) => t['id']?.toString() == tripId)
          .firstOrNull;
      final cachedTrip = getCachedTrips().where((t) => t.id == tripId).firstOrNull;
      final base = binTrip != null ? Trip.fromJson(binTrip) : cachedTrip;
      if (base == null) {
        throw StateError('Trip not found in Deleted Trips bin');
      }
      if (!base.isCreator(currentUserId)) {
        throw ApiException(
          statusCode: 403,
          code: 'FORBIDDEN',
          message: 'Only the trip creator can reopen this trip',
        );
      }
      restored = base.copyWith(
        lifecycleState: TripLifecycle.active,
        isDeletedByCreator: false,
        updatedAt: now,
      );
    }

    // Remove from bin & clear deletedAt in raw JSON
    await storage.removeDeletedTrip(tripId);
    await storage.clearReopenRequestSent(tripId);

    final restoredJson = restored.toJson()
      ..['deletedAt'] = null
      ..['isDeletedByCreator'] = false
      ..['lifecycleState'] = TripLifecycle.active.name;
    final cleanRestored = Trip.fromJson(restoredJson);

    final trips = getCachedTrips()..removeWhere((t) => t.id == tripId);
    trips.insert(0, cleanRestored);
    await storage.saveTrips(trips.map((t) => t.toJson()).toList());
    _cachedTripsInMemory = trips;
    eventBus?.emit(TripUpdatedEvent(trip: cleanRestored));
    return cleanRestored;
  }

  /// Creator-only: Permanently purges a trip from the Deleted Trips bin and backend.
  Future<void> deleteTripForever(String tripId) async {
    final currentUserId = storage.getSavedUser()?['id']?.toString();
    if (currentUserId == null || currentUserId.isEmpty) {
      throw StateError('No active user found');
    }

    try {
      await apiClient.deleteWithOptions('/trips/$tripId?permanent=true');
    } on ApiException catch (e) {
      if (e.statusCode == 403) rethrow;
      // 404 or transient errors still purge locally.
    } catch (_) {}

    await storage.removeDeletedTrip(tripId);
    await storage.clearReopenRequestSent(tripId);
    await storage.deleteTripCascade(tripId);
    final remaining = getCachedTrips()..removeWhere((t) => t.id == tripId);
    await storage.saveTrips(remaining.map((t) => t.toJson()).toList());
    _cachedTripsInMemory = remaining;
    eventBus?.emit(TripDeletedEvent(tripId: tripId, deletedBy: currentUserId));
  }

  /// Joined member: Sends a reopen request for a creator-deleted trip (`POST /api/trips/:tripId/reopen-request`).
  /// Falls back cleanly to marking the request sent locally in pure-offline mode.
  Future<bool> requestReopenFromDeletedTrip(String tripId, {String? note}) async {
    if (storage.hasSentReopenRequest(tripId)) {
      return true;
    }
    try {
      await apiClient.post(
        '/trips/$tripId/reopen-request',
        body: {
          'reasonCategory': 'OTHER',
          if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
        },
      );
    } on ApiException catch (e) {
      if (e.statusCode == 403 || e.statusCode == 404) rethrow;
      // Transient/offline: still mark locally so UX prevents spam.
    } catch (_) {
      // Pure-offline fallback.
    }
    await storage.markReopenRequestSent(tripId);
    return true;
  }

  /// Cleans up local trip state when a remote `TRIP_DELETED` event is received.
  Future<void> handleRemoteTripDeleted(String tripId) async {
    await storage.deleteTripCascade(tripId);
    final cached = _cachedTripsInMemory;
    if (cached != null) {
      _cachedTripsInMemory = cached.where((t) => t.id != tripId).toList();
    }
    eventBus?.emit(TripDeletedEvent(tripId: tripId));
  }

  /// Transitions a joined member's active trip to a read-only `completed` archive
  /// (`isDeletedByCreator = true`) when the creator deletes the active trip.
  Future<void> handleCreatorDeletedTrip(
    String tripId, {
    Map<String, dynamic>? tripJson,
    DateTime? completedAt,
  }) async {
    final currentUserId = storage.getSavedUser()?['id']?.toString();
    final trips = getCachedTrips();
    final idx = trips.indexWhere((t) => t.id == tripId);
    if (idx == -1) return;

    final existing = trips[idx];
    if (currentUserId != null && existing.creatorId == currentUserId) {
      await handleRemoteTripDeleted(tripId);
      return;
    }

    final now = completedAt ?? DateTime.now().toUtc();
    Trip updated = existing.copyWith(
      lifecycleState: TripLifecycle.completed,
      isDeletedByCreator: true,
      completedAt: existing.completedAt ?? now,
      updatedAt: now,
    );
    if (tripJson != null) {
      final remote = Trip.fromJson(tripJson);
      updated = existing.mergeWithDetailed(remote).mergedTrip.copyWith(
        lifecycleState: TripLifecycle.completed,
        isDeletedByCreator: true,
        completedAt: remote.completedAt ?? existing.completedAt ?? now,
      );
    }

    final nextTrips = List<Trip>.from(trips)..[idx] = updated;
    await _saveTripsAndCache(
      nextTrips.map((t) => t.toJson()).toList(),
      nextTrips,
    );
    eventBus?.emit(TripUpdatedEvent(trip: updated));
  }

  Future<Trip> addMember({
    required String tripId,
    required String displayName,
  }) async {
    final cleanName = displayName.trim();
    if (cleanName.isEmpty) throw ArgumentError('Member name cannot be empty');

    // 0. Pre-check: if a member with this name already exists locally, do not duplicate!
    final trips = getCachedTrips();
    final index = trips.indexWhere((t) => t.id == tripId);
    if (index == -1) throw StateError('Trip not found');

    final existingMember = trips[index].members.where(
      (m) => m.displayName.trim().toLowerCase() == cleanName.toLowerCase(),
    ).firstOrNull;

    if (existingMember != null) {
      // Member already exists locally. Return the current trip without creating duplicate.
      return trips[index];
    }

    // Generate canonical UUID v4 + deterministic SHA-256 client_mutation_id BEFORE inserting into SQLite
    final memberId = _uuid.v4();
    final claimToken = _uuid.v4();
    final userId =
        'unclaimed_${_uuid.v4().replaceAll('-', '').substring(0, 8)}';
    final now = DateTime.now();
    final clientMutationId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: memberId,
      operationType: MutationType.addMember.name,
      logicalTimestampMs: now.millisecondsSinceEpoch,
    );

    final newMember = TripMember(
      id: memberId,
      userId: userId,
      displayName: cleanName,
      role: 'member',
      status: 'unclaimed',
      isClaimed: false,
      isVirtualMember: true,
      claimToken: claimToken,
      joinedAt: now,
    );

    final updatedMembers = List<TripMember>.from(trips[index].members)
      ..add(newMember);
    final localTrip = trips[index].copyWith(
      members: updatedMembers,
      updatedAt: now,
    );
    trips[index] = localTrip;
    final serializedTrips = trips.map((t) {
      final tJson = t.toJson();
      if (t.id == tripId && tJson['members'] is List) {
        tJson['members'] = (tJson['members'] as List).map((m) {
          if (m is Map && m['id']?.toString() == memberId) {
            return {
              ...m,
              'clientMutationId': clientMutationId,
              'client_mutation_id': clientMutationId,
            };
          }
          return m;
        }).toList();
      }
      return tJson;
    }).toList();

    final mutationPayload = {
      'tripId': tripId,
      'id': memberId,
      'userId': userId,
      'displayName': cleanName,
      'claimToken': claimToken,
      'isVirtual': true,
      'clientMutationId': clientMutationId,
      'client_mutation_id': clientMutationId,
    };
    final queue = syncService.getAllMutations();
    final effectiveUserId = storage.getSavedUser()?['id'] as String? ??
        storage.getSavedUser()?['accountId'] as String?;
    final mutation = SyncMutation(
      id: _uuid.v4(),
      clientMutationId: clientMutationId,
      idempotencyKey: clientMutationId,
      userId: effectiveUserId,
      type: MutationType.addMember,
      payload: mutationPayload,
      createdAt: now,
      syncState: SyncState.localPending,
      outboxStatus: OutboxStatus.pending,
      originDeviceId: storage.getDeviceId(),
    );
    queue.add(mutation);

    await storage.commitAtomicMutationBatch(
      updatedTrips: serializedTrips,
      updatedOutbox: queue.map((m) => m.toJson()).toList(),
    );
    _cachedTripsInMemory = List<Trip>.from(trips);

    // 3. Sync to Supabase directly
    try {
      final accountId =
          storage.getSavedUser()?['id']?.toString() ?? localTrip.creatorId;
      await syncService.cloudSync.syncTrip(
        localTrip.toJson(),
        accountId: accountId,
      );
    } catch (_) {}

    // 4. Attempt online post to API backend
    try {
      final res = await apiClient.post(
        '/trips/$tripId/members',
        body: mutationPayload,
      );
      if (res is Map<String, dynamic>) {
        // Online success: mark mutation ACKED so background sync never double-posts
        await syncService.markMutationAcked(mutation);

        final serverTrip = Trip.fromJson(res);
        final mergeResult = localTrip.mergeWithDetailed(serverTrip);
        final finalTrip = mergeResult.mergedTrip;
        final currentTrips = getCachedTrips();
        final idx = currentTrips.indexWhere((t) => t.id == tripId);
        if (idx != -1) {
          currentTrips[idx] = finalTrip;
          await _saveTripsAndCache(currentTrips.map((t) => t.toJson()).toList());
        }
        if (mergeResult.memberIdMap.isNotEmpty) {
          await storage.translateMemberIds(
            tripId: tripId,
            translationMap: mergeResult.memberIdMap,
          );
        }
        eventBus?.emit(TripUpdatedEvent(trip: finalTrip));
        return finalTrip;
      }
    } catch (_) {
      // Offline fallback: already saved atomically and Trigger 1 background flush handles retry
    }

    unawaited(syncService.flushQueue(apiClient));
    eventBus?.emit(TripUpdatedEvent(trip: localTrip));
    return localTrip;
  }

  Future<Trip> renameMember({
    required String tripId,
    required String memberId,
    required String newDisplayName,
  }) async {
    final trips = getCachedTrips();
    final index = trips.indexWhere((t) => t.id == tripId);
    if (index == -1) throw StateError('Trip not found');

    final now = DateTime.now();
    final clientMutationId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: memberId,
      operationType: MutationType.renameMember.name,
      logicalTimestampMs: now.millisecondsSinceEpoch,
    );

    final updatedMembers = trips[index].members.map((m) {
      if (m.id == memberId) {
        return m.copyWith(displayName: newDisplayName.trim());
      }
      return m;
    }).toList();

    final updatedTrip = trips[index].copyWith(
      members: updatedMembers,
      updatedAt: now,
    );

    trips[index] = updatedTrip;
    final serializedTrips = trips.map((t) {
      final tJson = t.toJson();
      if (t.id == tripId && tJson['members'] is List) {
        tJson['members'] = (tJson['members'] as List).map((m) {
          if (m is Map && m['id']?.toString() == memberId) {
            return {
              ...m,
              'clientMutationId': clientMutationId,
              'client_mutation_id': clientMutationId,
            };
          }
          return m;
        }).toList();
      }
      return tJson;
    }).toList();

    final mutationPayload = {
      'tripId': tripId,
      'memberId': memberId,
      'displayName': newDisplayName.trim(),
      'clientMutationId': clientMutationId,
      'client_mutation_id': clientMutationId,
    };
    final queue = syncService.getAllMutations();
    final effectiveUserId = storage.getSavedUser()?['id'] as String? ??
        storage.getSavedUser()?['accountId'] as String?;
    final mutation = SyncMutation(
      id: _uuid.v4(),
      clientMutationId: clientMutationId,
      idempotencyKey: clientMutationId,
      userId: effectiveUserId,
      type: MutationType.renameMember,
      payload: mutationPayload,
      createdAt: now,
      syncState: SyncState.localPending,
      outboxStatus: OutboxStatus.pending,
      originDeviceId: storage.getDeviceId(),
    );
    queue.add(mutation);

    await storage.commitAtomicMutationBatch(
      updatedTrips: serializedTrips,
      updatedOutbox: queue.map((m) => m.toJson()).toList(),
    );
    _cachedTripsInMemory = List<Trip>.from(trips);

    try {
      final accountId =
          storage.getSavedUser()?['id']?.toString() ?? updatedTrip.creatorId;
      await syncService.cloudSync.syncTrip(
        updatedTrip.toJson(),
        accountId: accountId,
      );
    } catch (_) {}

    try {
      final res = await apiClient.patch(
        '/trips/$tripId/members/$memberId',
        body: {
          'displayName': newDisplayName.trim(),
          'clientMutationId': clientMutationId,
          'client_mutation_id': clientMutationId,
        },
      );
      if (res is Map<String, dynamic>) {
        await syncService.markMutationAcked(mutation);
        final serverTrip = Trip.fromJson(res);
        final mergeResult = updatedTrip.mergeWithDetailed(serverTrip);
        final finalTrip = mergeResult.mergedTrip;
        final currentTrips = getCachedTrips();
        final idx = currentTrips.indexWhere((t) => t.id == tripId);
        if (idx != -1) {
          currentTrips[idx] = finalTrip;
          await _saveTripsAndCache(currentTrips.map((t) => t.toJson()).toList());
        }
        if (mergeResult.memberIdMap.isNotEmpty) {
          await storage.translateMemberIds(
            tripId: tripId,
            translationMap: mergeResult.memberIdMap,
          );
        }
        eventBus?.emit(TripUpdatedEvent(trip: finalTrip));
        return finalTrip;
      }
    } catch (_) {
      // Offline fallback
    }

    unawaited(syncService.flushQueue(apiClient));
    eventBus?.emit(TripUpdatedEvent(trip: updatedTrip));
    return updatedTrip;
  }

  /// Removes an eligible member from a trip (blocked if financial activity exists or unauthorized).
  Future<Trip> removeMember({
    required String tripId,
    required String memberId,
  }) async {
    final trips = await getTrips();
    final index = trips.indexWhere((t) => t.id == tripId);
    if (index == -1) throw StateError('Trip not found');

    final targetTrip = trips[index];
    final targetMember = targetTrip.members.cast<TripMember?>().firstWhere(
      (m) => m?.id == memberId,
      orElse: () => null,
    );
    if (targetMember == null) {
      throw StateError('Member not found in trip');
    }

    // 1. Invariant: Trip creator cannot be removed
    if (targetMember.isCreator || targetMember.id == targetTrip.creatorId) {
      throw StateError('The trip creator cannot be removed from the trip.');
    }

    // 2. Authorization: Only the trip creator or the member themselves can perform removal
    final currentUser = storage.getSavedUser();
    final currentUserId = currentUser?['id'] as String? ?? currentUser?['accountId'] as String?;
    final isTripCreator = currentUserId != null &&
        (targetTrip.creatorId == currentUserId ||
            targetTrip.members.any((m) => m.userId == currentUserId && m.isCreator));
    final isSelf = currentUserId != null &&
        (targetMember.userId == currentUserId || targetMember.id == currentUserId);

    if (!isTripCreator && !isSelf) {
      throw StateError('Only the trip creator or the member themselves can remove this member.');
    }

    // 3. Relational & Financial Invariant: Block removal if member has recorded financial activity
    final cachedExpenses = storage.getSavedExpenses(tripId);
    final hasExpenseActivity = cachedExpenses.any((expJson) {
      final paidById = expJson['paidById'] ?? expJson['paidByMemberId'] ?? expJson['paid_by_id'];
      if (paidById == memberId) return true;
      final splits = expJson['splits'] as List<dynamic>?;
      if (splits != null && splits.isNotEmpty) {
        final inSplits = splits.any((s) {
          if (s is Map<String, dynamic>) {
            final splitMemberId = s['memberId'] ?? s['member_id'];
            return splitMemberId == memberId;
          }
          return false;
        });
        if (inSplits) return true;
      }
      final partialPayments = expJson['partialPayments'] as List<dynamic>?;
      if (partialPayments != null &&
          partialPayments.any(
            (p) => p is Map && p['paidByMemberId']?.toString() == memberId,
          )) {
        return true;
      }
      final payerAmounts = expJson['payerAmounts'];
      if (payerAmounts is Map && payerAmounts.containsKey(memberId)) {
        return true;
      }
      return false;
    });

    final cachedSettlements = storage.getSavedTripSettlements(tripId);
    final hasSettlementActivity = cachedSettlements.any((setJson) {
      final fromId = setJson['fromMemberId'] ?? setJson['from_member_id'];
      final toId = setJson['toMemberId'] ?? setJson['to_member_id'];
      return fromId == memberId || toId == memberId;
    });

    if (hasExpenseActivity || hasSettlementActivity) {
      throw StateError('Cannot remove a member who has recorded financial activity in this trip. Settle their balances or merge them first.');
    }

    // 4. Optimistically update local trip state
    final updatedMembers = targetTrip.members
        .where((m) => m.id != memberId)
        .toList();
    final updatedTrip = targetTrip.copyWith(
      members: updatedMembers,
      updatedAt: DateTime.now(),
    );

    trips[index] = updatedTrip;
    await _saveTripsAndCache(trips.map((t) => t.toJson()).toList());

    // 5. Enqueue offline mutation for reliable outbox synchronization
    final mutationPayload = {
      'tripId': tripId,
      'memberId': memberId,
    };
    final mutation = await syncService.enqueueMutation(
      MutationType.removeMember,
      mutationPayload,
    );

    // 6. Best-effort Supabase cloud mirror
    try {
      final accountId =
          storage.getSavedUser()?['id']?.toString() ?? updatedTrip.creatorId;
      await syncService.cloudSync.syncTrip(
        updatedTrip.toJson(),
        accountId: accountId,
      );
    } catch (e) {
      debugPrint('[TripRepository] removeMember cloudSync fallback: $e');
    }

    // 7. Remote API call with graceful offline fallback
    try {
      final res = await apiClient.delete('/trips/$tripId/members/$memberId');
      if (res is Map<String, dynamic>) {
        await syncService.removeMutation(mutation.id);
        final serverTrip = Trip.fromJson(res);
        final currentTrips = getCachedTrips();
        final idx = currentTrips.indexWhere((t) => t.id == tripId);
        if (idx != -1) {
          currentTrips[idx] = serverTrip;
          await _saveTripsAndCache(currentTrips.map((t) => t.toJson()).toList());
        }
        eventBus?.emit(TripUpdatedEvent(trip: serverTrip));
        return serverTrip;
      }
    } catch (e) {
      debugPrint('[TripRepository] removeMember offline fallback: $e');
    }

    eventBus?.emit(TripUpdatedEvent(trip: updatedTrip));
    return updatedTrip;
  }

  /// Converts an inactive or uninstalled member into a Virtual Member in-place,
  /// preserving all historical expenses, splits, partial payments, and balances.
  Future<Trip> convertMemberToVirtual({
    required String tripId,
    required String memberId,
  }) async {
    final trips = await getTrips();
    final index = trips.indexWhere((t) => t.id == tripId);
    if (index == -1) throw StateError('Trip not found');

    final existingTrip = trips[index];
    final updatedMembers = existingTrip.members.map((m) {
      if (m.id == memberId) {
        return TripMember(
          id: m.id,
          userId: '',
          displayName: m.displayName,
          avatarUrl: null,
          role: 'member',
          joinedAt: m.joinedAt,
          lastSeenAt: m.lastSeenAt,
          lastSyncedRevision: m.lastSyncedRevision,
          pendingMutationsCount: m.pendingMutationsCount,
          upiId: null,
          isClaimed: false,
          claimToken: m.claimToken,
          status: 'VIRTUAL_CONVERTED',
          mergedIntoMemberId: m.mergedIntoMemberId,
          isVirtualMember: true,
        );
      }
      return m;
    }).toList();

    final localUpdated = existingTrip.copyWith(
      members: updatedMembers,
      revision: existingTrip.revision + 1,
      updatedAt: DateTime.now(),
    );
    trips[index] = localUpdated;
    await _saveTripsAndCache(trips.map((t) => t.toJson()).toList());

    try {
      final res = await apiClient.post(
        '/trips/$tripId/members/$memberId/convert-virtual',
      );
      if (res is Map<String, dynamic> && res['data'] is Map<String, dynamic>) {
        final serverTrip = Trip.fromJson(res['data'] as Map<String, dynamic>);
        final latestTrips = await getTrips();
        final sIdx = latestTrips.indexWhere((t) => t.id == tripId);
        if (sIdx != -1) {
          latestTrips[sIdx] = serverTrip;
          await storage.saveTrips(latestTrips.map((t) => t.toJson()).toList());
        }
        return serverTrip;
      }
    } catch (_) {
      await syncService.enqueueMutation(
        MutationType.convertMemberToVirtual,
        {
          'tripId': tripId,
          'memberId': memberId,
        },
      );
    }

    return localUpdated;
  }

  /// Alias for [mergeMembers] with explicit virtual-to-target naming.
  Future<Trip> mergeVirtualMember({
    required String tripId,
    required String sourceVirtualMemberId,
    required String targetMemberId,
    String? operationId,
  }) {
    return mergeMembers(
      tripId: tripId,
      sourceMemberId: sourceVirtualMemberId,
      canonicalMemberId: targetMemberId,
      operationId: operationId,
    );
  }

  /// Merges two duplicate members into a single canonical participant, migrating all expenses, splits, partial payments, and settlements atomically.
  Future<Trip> mergeMembers({
    required String tripId,
    required String sourceMemberId,
    required String canonicalMemberId,
    String? operationId,
  }) async {
    debugPrint(
      '[TripRepository] MERGE REQUEST: tripId=$tripId, source=$sourceMemberId, canonical=$canonicalMemberId',
    );
    final effectiveOperationId = (operationId != null && operationId.isNotEmpty)
        ? operationId
        : 'merge_${tripId}_${sourceMemberId}_$canonicalMemberId';

    // 1. Atomic local SQLite + cache remap & tombstone
    await storage.mergeTripMemberAtomic(
      tripId: tripId,
      sourceMemberId: sourceMemberId,
      canonicalMemberId: canonicalMemberId,
    );
    // Invalidate in-memory cache so subsequent getTrips() / UI reads never serve stale members
    _cachedTripsInMemory = null;

    // 2. Try online API merge first; if offline/unreachable, enqueue idempotent MERGE_VIRTUAL_MEMBER outbox mutation
    try {
      final res = await apiClient.post(
        '/trips/$tripId/members/merge',
        body: {
          'sourceMemberId': sourceMemberId,
          'canonicalMemberId': canonicalMemberId,
          'targetMemberId': canonicalMemberId,
          'operationId': effectiveOperationId,
        },
      );

      if (res is Map<String, dynamic>) {
        final serverTrip = Trip.fromJson(res);
        final trips = getCachedTrips();
        final idx = trips.indexWhere((t) => t.id == tripId);
        final baseTrip = idx != -1
            ? trips[idx].mergeWithDetailed(serverTrip).mergedTrip
            : serverTrip;
        // Authoritative backend excludes merged sourceMemberId; ensure local active list removes it too
        final activeMembers = baseTrip.members
            .where((m) => m.id != sourceMemberId && !m.isMerged)
            .toList();
        final updatedTrip = baseTrip.copyWith(
          members: activeMembers,
          updatedAt: DateTime.now(),
        );
        if (idx != -1) {
          trips[idx] = updatedTrip;
          await _saveTripsAndCache(trips.map((t) => t.toJson()).toList());
        } else {
          final next = [updatedTrip, ...trips];
          await _saveTripsAndCache(next.map((t) => t.toJson()).toList());
        }

        eventBus?.emit(TripUpdatedEvent(trip: updatedTrip));
        return updatedTrip;
      }
    } catch (_) {
      // Offline / network fallback handled below with idempotent outbox enqueue
    }

    // 3. Offline / P2P / QR propagation: enqueue MERGE_VIRTUAL_MEMBER mutation
    await syncService.enqueueMutation(
      MutationType.mergeVirtualMember,
      {
        'tripId': tripId,
        'sourceMemberId': sourceMemberId,
        'targetMemberId': canonicalMemberId,
        'canonicalMemberId': canonicalMemberId,
        'operationId': effectiveOperationId,
        'clientMutationId': effectiveOperationId,
        'client_mutation_id': effectiveOperationId,
      },
    );

    final trips = await getTrips();
    final index = trips.indexWhere((t) => t.id == tripId);
    if (index == -1) throw StateError('Trip not found');

    final updatedMembers = trips[index].members.map((m) {
      if (m.id == sourceMemberId) {
        return TripMember(
          id: m.id,
          userId: m.userId,
          displayName: m.displayName,
          avatarUrl: m.avatarUrl,
          role: m.role,
          joinedAt: m.joinedAt,
          lastSeenAt: m.lastSeenAt,
          lastSyncedRevision: m.lastSyncedRevision,
          pendingMutationsCount: m.pendingMutationsCount,
          upiId: m.upiId,
          isClaimed: m.isClaimed,
          claimToken: null,
          status: 'merged',
          mergedIntoMemberId: canonicalMemberId,
          isVirtualMember: false,
        );
      }
      return m;
    }).toList();
    final updatedTrip = trips[index].copyWith(
      members: updatedMembers,
      updatedAt: DateTime.now(),
    );

    trips[index] = updatedTrip;
    await _saveTripsAndCache(trips.map((t) => t.toJson()).toList());
    eventBus?.emit(TripUpdatedEvent(trip: updatedTrip));
    return updatedTrip;
  }

  /// Reconciles duplicate members sharing the same user ID safely.
  Trip reconcileDuplicateMembers(Trip trip) {
    final translationMap = <String, String>{};
    final deduplicated = <TripMember>[];
    final seenUserIds = <String>{};
    final claimedNames = <String, TripMember>{};

    // First pass: Index claimed non-virtual members by normalized display name
    for (final m in trip.members) {
      if (!m.isVirtual && m.isClaimed && m.userId.isNotEmpty && !m.userId.startsWith('unclaimed_')) {
        final normName = m.displayName.trim().toLowerCase();
        if (normName.isNotEmpty && normName != 'member' && normName != 'traveler') {
          claimedNames[normName] = m;
        }
      }
    }

    // Second pass: Deduplicate by matching claimed name and by userId
    for (final m in trip.members) {
      if (m.isVirtual && !m.isClaimed && (m.userId.isEmpty || m.userId.startsWith('unclaimed_'))) {
        final normName = m.displayName.trim().toLowerCase();
        final matchingClaimed = claimedNames[normName];
        if (matchingClaimed != null) {
          // Collapse duplicate virtual member into claimed real member
          translationMap[m.id] = matchingClaimed.id;
          continue;
        }
        deduplicated.add(m);
      } else if (m.userId.isNotEmpty && !m.userId.startsWith('unclaimed_')) {
        if (!seenUserIds.contains(m.userId)) {
          seenUserIds.add(m.userId);
          deduplicated.add(m);
        } else {
          // Find canonical member already added for this userId
          final canonical = deduplicated.firstWhere((cand) => cand.userId == m.userId);
          translationMap[m.id] = canonical.id;
        }
      } else {
        deduplicated.add(m);
      }
    }

    if (translationMap.isNotEmpty) {
      storage.translateMemberIds(
        tripId: trip.id,
        translationMap: translationMap,
      );
    }

    if (deduplicated.length == trip.members.length && translationMap.isEmpty) {
      return trip;
    }

    return trip.copyWith(members: deduplicated, updatedAt: DateTime.now());
  }

  /// Synchronously returns cached activity logs or synthesizes from trip and expenses if empty.
  List<ActivityLog> getCachedActivityLogs(String tripId) {
    final raw = storage.getSavedActivityLogs(tripId);
    if (raw.isNotEmpty) {
      final logs = raw.map((j) => ActivityLog.fromJson(j)).toList();
      logs.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return logs;
    }

    // Synthesize logs from local trip & expenses so activity feed is never blank
    final trip = getCachedTripById(tripId);
    if (trip == null) return [];

    final synthesized = <ActivityLog>[];

    // Trip creation event
    final creator =
        trip.members.where((m) => m.role == 'creator').firstOrNull ??
        trip.members.firstOrNull;
    synthesized.add(
      ActivityLog(
        id: 'act_init_${trip.id}',
        tripId: trip.id,
        type: 'trip_created',
        actorId: creator?.userId ?? '',
        actorName: creator?.displayName ?? 'Trip Creator',
        description:
            '${creator?.displayName ?? "Creator"} created the trip "${trip.name}"',
        metadata: {'tripId': trip.id, 'emoji': trip.emoji},
        createdAt: trip.createdAt,
      ),
    );

    // Member joins
    for (final member in trip.members) {
      if (member.role != 'creator') {
        synthesized.add(
          ActivityLog(
            id: 'act_mbr_${member.id}',
            tripId: trip.id,
            type: 'member_joined',
            actorId: member.userId,
            actorName: member.displayName,
            description: '${member.displayName} joined the trip',
            metadata: {'memberId': member.id},
            createdAt: member.joinedAt,
          ),
        );
      }
    }

    // Expenses
    final expenses = storage.getSavedExpenses(tripId);
    for (final expJson in expenses) {
      final title = expJson['title'] as String? ?? 'Expense';
      final amountInPaise = expJson['amountInPaise'] as int? ?? 0;
      final paidById = expJson['paidById'] as String? ?? '';
      final payer = trip.members
          .where((m) => m.id == paidById || m.userId == paidById)
          .firstOrNull;
      final expDate = expJson['createdAt'] != null
          ? DateTime.tryParse(expJson['createdAt'] as String) ?? DateTime.now()
          : DateTime.now();

      synthesized.add(
        ActivityLog(
          id: 'act_exp_${expJson['id'] ?? expDate.millisecondsSinceEpoch}',
          tripId: trip.id,
          type: 'expense_added',
          actorId: payer?.userId ?? '',
          actorName: payer?.displayName ?? 'Member',
          description:
              '${payer?.displayName ?? "Member"} added "$title" for ₹${(amountInPaise / 100).toStringAsFixed(2)}',
          metadata: {
            'expenseId': expJson['id'],
            'amountInPaise': amountInPaise,
          },
          createdAt: expDate,
        ),
      );
    }

    synthesized.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    storage.saveActivityLogs(
      tripId,
      synthesized.map((l) => l.toJson()).toList(),
    );
    return synthesized;
  }

  /// Appends a new activity log locally to persistent cache.
  Future<void> addLocalActivityLog(String tripId, ActivityLog log) async {
    final logs = getCachedActivityLogs(tripId);
    logs.removeWhere((l) => l.id == log.id);
    logs.insert(0, log);
    await storage.saveActivityLogs(
      tripId,
      logs.map((l) => l.toJson()).toList(),
    );
  }

  /// Fetches chronological audit activity logs for the trip with local fallback and merge.
  Future<List<ActivityLog>> getActivityLogs(String tripId) async {
    try {
      final res = await apiClient.get('/trips/$tripId/activity');
      List<dynamic>? rawList;
      if (res is List) {
        rawList = res;
      } else if (res is Map<String, dynamic> && res['data'] is List) {
        rawList = res['data'] as List<dynamic>;
      }

      if (rawList != null && rawList.isNotEmpty) {
        final serverLogs = rawList
            .map((item) => ActivityLog.fromJson(item as Map<String, dynamic>))
            .toList();
        await storage.saveActivityLogs(
          tripId,
          serverLogs.map((l) => l.toJson()).toList(),
        );
        return serverLogs;
      }
    } catch (_) {
      // Offline fallback
    }

    return getCachedActivityLogs(tripId);
  }

  /// Synchronously returns cached journey stops for a trip.
  List<JourneyStop> getCachedJourneyStops(String tripId) {
    final raw = storage.getSavedJourneyStops(tripId);
    final stops = raw.map((json) => JourneyStop.fromJson(json)).toList();
    stops.sort((a, b) {
      final dayComp = a.dayNumber.compareTo(b.dayNumber);
      if (dayComp != 0) return dayComp;
      return a.createdAt.compareTo(b.createdAt);
    });
    return stops;
  }

  /// Persists journey stops for a trip locally.
  Future<void> saveJourneyStops(String tripId, List<JourneyStop> stops) async {
    await storage.saveJourneyStops(
      tripId,
      stops.map((s) => s.toJson()).toList(),
    );
  }

  /// Appends or updates a single journey stop.
  Future<void> addOrUpdateJourneyStop(String tripId, JourneyStop stop) async {
    final list = getCachedJourneyStops(tripId);
    list.removeWhere((s) => s.id == stop.id);
    list.add(stop);
    await saveJourneyStops(tripId, list);
  }

  /// Deletes a journey stop.
  Future<void> deleteJourneyStop(String tripId, String stopId) async {
    final list = getCachedJourneyStops(tripId);
    list.removeWhere((s) => s.id == stopId);
    await saveJourneyStops(tripId, list);
  }

  /// Synchronously returns cached memories for a trip.
  List<TripMemory> getCachedTripMemories(String tripId) {
    final raw = storage.getSavedTripMemories(tripId);
    final memories = raw.map((json) => TripMemory.fromJson(json)).toList();
    memories.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return memories;
  }

  /// Persists memories for a trip locally.
  Future<void> saveTripMemories(
    String tripId,
    List<TripMemory> memories,
  ) async {
    await storage.saveTripMemories(
      tripId,
      memories.map((m) => m.toJson()).toList(),
    );
  }

  /// Appends or updates a single memory.
  Future<void> addOrUpdateTripMemory(String tripId, TripMemory memory) async {
    final list = getCachedTripMemories(tripId);
    list.removeWhere((m) => m.id == memory.id);
    list.insert(0, memory);
    await saveTripMemories(tripId, list);
  }

  /// Deletes a memory.
  Future<void> deleteTripMemory(String tripId, String memoryId) async {
    final list = getCachedTripMemories(tripId);
    list.removeWhere((m) => m.id == memoryId);
    await saveTripMemories(tripId, list);
  }

  /// Synchronously returns cached journey moments for a trip.
  List<JourneyMoment> getCachedJourneyMoments(String tripId) {
    final raw = storage.getSavedJourneyMoments(tripId);
    final moments = raw.map((json) => JourneyMoment.fromJson(json)).toList();
    moments.sort((a, b) {
      final dayComp = a.dayIndex.compareTo(b.dayIndex);
      if (dayComp != 0) return dayComp;
      return a.occurredAt.compareTo(b.occurredAt);
    });
    return moments;
  }

  /// Persists journey moments for a trip locally.
  Future<void> saveJourneyMoments(
    String tripId,
    List<JourneyMoment> moments,
  ) async {
    await storage.saveJourneyMoments(
      tripId,
      moments.map((m) => m.toJson()).toList(),
    );
  }

  /// Fetches journey moments from the backend with local fallback.
  Future<List<JourneyMoment>> getJourneyMoments(String tripId) async {
    try {
      final res = await apiClient.get('/trips/$tripId/moments');
      if (res is List) {
        final moments = res
            .map((m) => JourneyMoment.fromJson(m as Map<String, dynamic>))
            .toList();
        await saveJourneyMoments(tripId, moments);
        return moments;
      }
    } catch (_) {
      // Offline fallback
    }
    return getCachedJourneyMoments(tripId);
  }

  /// Appends or updates a single journey moment with offline queueing.
  Future<void> addOrUpdateJourneyMoment(
    String tripId,
    JourneyMoment moment,
  ) async {
    final list = getCachedJourneyMoments(tripId);
    list.removeWhere((m) => m.id == moment.id);
    list.add(moment);
    await saveJourneyMoments(tripId, list);

    await syncService.enqueueMutation(
      MutationType.createJourneyMoment,
      {'tripId': tripId, 'moment': moment.toJson()},
      idempotencyKey: moment.id,
      backgroundApiClient: apiClient,
    );
  }

  /// Deletes a journey moment with offline queueing.
  Future<void> deleteJourneyMoment(String tripId, String momentId) async {
    final list = getCachedJourneyMoments(tripId);
    list.removeWhere((m) => m.id == momentId);
    await saveJourneyMoments(tripId, list);

    await syncService.enqueueMutation(
      MutationType.deleteJourneyMoment,
      {'tripId': tripId, 'momentId': momentId},
      idempotencyKey: 'del_mom_$momentId',
      backgroundApiClient: apiClient,
    );
  }

  static String _generateInviteCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rand = Random.secure();
    return List.generate(6, (_) => chars[rand.nextInt(chars.length)]).join();
  }
}

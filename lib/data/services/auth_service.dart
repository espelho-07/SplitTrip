import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../../core/config/supabase_config.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_exceptions.dart';
import '../../core/network/realtime_client.dart';
import '../../core/services/background_sync_worker.dart';
import '../../core/services/connectivity_service.dart';
import '../../core/services/google_auth_service.dart';
import '../../core/services/recovery_key_service.dart';
import '../../core/services/secure_id_service.dart';
import '../../core/services/supabase_cloud_sync.dart';
import '../../core/services/supabase_guest_sync.dart';
import '../../core/utils/kith_id_generator.dart';
import '../../domain/models/guest_user.dart';
import '../../domain/models/trip.dart';
import 'local_storage_service.dart';

/// Manages Guest Anonymous identities, cryptographic recovery keys, and account linking.
/// Implements a three-layer persistence strategy:
///   Layer 0: SharedPreferences (fast, normal operation)
///   Layer 1: Android Keystore via flutter_secure_storage (survives reinstall)
///   Layer 2: Supabase user_accounts / guest_sessions (authoritative cloud sync & recovery)
class AuthService {
  final LocalStorageService storage;
  final ApiClient apiClient;
  final RealtimeClient? realtimeClient;
  final SecureIdService _secureId;
  final SupabaseGuestSync _supabaseSync;
  final SupabaseCloudSync _cloudSync;
  final Uuid _uuid = const Uuid();
  StreamSubscription? _realtimeSub;
  Completer<bool>? _refreshInFlight;
  Completer<GuestUser?>? _ensureSessionInFlight;
  Completer<bool>? _statusCheckInFlight;
  Completer<GuestUser>? _kithIdEnsureInFlight;
  String? _kithIdEnsureTargetUserId;
  Future<void>? _syncGuestInFlight;
  String? _inFlightSyncKey;
  bool _isRecoveringSession = false;
  DateTime? _lastFailedRefreshAt;
  DateTime? _lastStatusCheckAt;
  DateTime? _lastSyncedGuestAt;
  String? _lastSyncedGuestFingerprint;
  bool _lastRefreshHitRateLimit = false;
  bool _lastRefreshAccountNotFound = false;
  bool _lastRefreshMissingCredentials = false;
  bool _lastStatusCheckResult = true;
  static const Duration _guestSyncCooldown = Duration(seconds: 30);
  static const Duration _statusCheckCooldown = Duration(seconds: 30);
  final StreamController<String> _accountDeletedController = StreamController<String>.broadcast();
  final StreamController<GuestUser> _sessionRestoredController =
      StreamController<GuestUser>.broadcast();

  Stream<String> get accountDeletedEvents => _accountDeletedController.stream;
  Stream<GuestUser> get sessionRestoredStream => _sessionRestoredController.stream;

  bool get lastRefreshAccountNotFound => _lastRefreshAccountNotFound;
  bool get lastRefreshMissingCredentials => _lastRefreshMissingCredentials;
  bool get requiresManualAuthRecovery =>
      _lastRefreshAccountNotFound || _lastRefreshMissingCredentials;

  bool get hasSilentRenewalCredentials {
    if (GoogleAuthService.currentSession != null) return true;
    final saved = storage.getSavedUser();
    if (saved == null) return false;
    final rawKey = saved['recoveryKey']?.toString().trim() ?? '';
    final key = rawKey.isNotEmpty ? RecoveryKeyService.normalizeKey(rawKey) : '';
    return key.isNotEmpty && !storage.isRecoveryKeyDeleted(key);
  }

  void _notifySessionRestored(GuestUser user) {
    _lastFailedRefreshAt = null;
    _lastRefreshHitRateLimit = false;
    _lastRefreshAccountNotFound = false;
    _lastRefreshMissingCredentials = false;
    apiClient.clearRateLimitCooldown();
    if (!_sessionRestoredController.isClosed) {
      _sessionRestoredController.add(user);
    }
  }

  AuthService({
    required this.storage,
    required this.apiClient,
    this.realtimeClient,
    SecureIdService? secureIdService,
    SupabaseGuestSync? supabaseGuestSync,
    SupabaseCloudSync? supabaseCloudSync,
  })  : _secureId = secureIdService ?? SecureIdService(),
        _supabaseSync = supabaseGuestSync ?? SupabaseGuestSync(),
        _cloudSync = supabaseCloudSync ?? SupabaseCloudSync() {
    // 1. Authoritative global account deletion listener from HTTP layer (401/403 ACCOUNT_DELETED)
    apiClient.onAccountDeleted = (reason) {
      unawaited(handleAccountDeletedGlobally(reason: reason));
    };

    // 1b. Single-flight silent session renewal when any non-auth HTTP call encounters 401
    apiClient.onRefreshSession = () async {
      final ok = await refreshSession();
      if (!ok) return null;
      return getCurrentUser()?.anonymousToken;
    };

    // 1c. Fallback session revocation cleanup when silent renewal genuinely fails
    apiClient.onSessionRevoked = () {
      if (_isRecoveringSession ||
          _refreshInFlight != null ||
          _ensureSessionInFlight != null ||
          apiClient.isRateLimited ||
          _lastRefreshHitRateLimit) {
        return;
      }
      final lastFail = _lastFailedRefreshAt;
      if (lastFail != null &&
          DateTime.now().difference(lastFail) < const Duration(seconds: 5)) {
        return;
      }
      unawaited(ensureValidSession());
    };

    // 2. Authoritative global account deletion listener from WebSocket layer
    if (realtimeClient != null) {
      _realtimeSub = realtimeClient!.events.listen((event) {
        if (event.type == 'account_deleted') {
          final reason = event.data['reason']?.toString() ??
              'This account has been deleted on another device.';
          unawaited(handleAccountDeletedGlobally(reason: reason));
        }
      });
    }

    // Re-hydrate session token on startup and sync identity non-blocking
    final user = getCurrentUser();
    if (user != null && user.anonymousToken.isNotEmpty) {
      apiClient.setAuthToken(user.anonymousToken);
      realtimeClient?.setAuthToken(user.anonymousToken);
      if (user.id.trim().isNotEmpty && user.recoveryKey.trim().isNotEmpty) {
        unawaited(_secureId.persistSessionToken(user.id, user.anonymousToken));
        syncLocalGuestSession(user);
      }
    }
  }

  /// Backfills and persists an immutable canonical `KITH-XXXX-XXXX` ID if missing.
  Future<GuestUser?> ensureCanonicalKithId() async {
    final current = getCurrentUser();
    if (current == null) return null;
    final ensured = await _ensureUserHasKithId(current);
    if (!current.hasKithId && ensured.hasKithId) {
      unawaited(syncLocalGuestSession(ensured));
    }
    return ensured;
  }

  Future<GuestUser> _ensureUserHasKithId(GuestUser user) async {
    if (user.hasKithId) {
      try {
        final persisted = await _secureId.getPersistedKithId();
        if (persisted == null || persisted.isEmpty) {
          unawaited(_secureId.persistKithId(user.kithId));
        }
      } catch (_) {}
      return user;
    }

    final existingEnsure = _kithIdEnsureInFlight;
    if (existingEnsure != null && _kithIdEnsureTargetUserId == user.id) {
      return existingEnsure.future;
    }
    if (existingEnsure != null) {
      await existingEnsure.future;
    }
    final completer = Completer<GuestUser>();
    _kithIdEnsureInFlight = completer;
    _kithIdEnsureTargetUserId = user.id;
    try {
      final latestSaved = getCurrentUser();
      String? persisted;
      if (latestSaved != null &&
          latestSaved.id == user.id &&
          latestSaved.hasKithId) {
        persisted = latestSaved.kithId;
      } else {
        try {
          persisted = await _secureId.getPersistedKithId();
        } catch (_) {}
      }

      final backfilled = user.ensureKithId(candidateKithId: persisted);
      await storage.saveUser(backfilled.toJson());
      try {
        await _secureId.persistKithId(backfilled.kithId);
      } catch (_) {}
      if (!completer.isCompleted) completer.complete(backfilled);
      return backfilled;
    } catch (_) {
      if (!completer.isCompleted) completer.complete(user);
      return user;
    } finally {
      if (identical(_kithIdEnsureInFlight, completer)) {
        _kithIdEnsureInFlight = null;
        _kithIdEnsureTargetUserId = null;
      }
    }
  }

  /// Syncs local guest user registration, recovery key, and FCM token to server and Supabase.
  Future<void> syncLocalGuestSession([
    GuestUser? targetUser,
    bool force = false,
  ]) async {
    final rawUser = targetUser ?? getCurrentUser();
    if (rawUser == null ||
        rawUser.id.trim().isEmpty ||
        rawUser.recoveryKey.trim().isEmpty) {
      return;
    }
    final incomingKey =
        '${rawUser.id}|${rawUser.kithId}|${rawUser.displayName}|${rawUser.anonymousToken}';
    if (!force && _syncGuestInFlight != null) {
      if (_inFlightSyncKey == incomingKey || !rawUser.hasKithId) {
        return _syncGuestInFlight!;
      }
      await _syncGuestInFlight!;
    }

    final future = _performSyncLocalGuestSession(rawUser, force: force);
    _syncGuestInFlight = future;
    _inFlightSyncKey = incomingKey;
    try {
      await future;
    } finally {
      if (identical(_syncGuestInFlight, future)) {
        _syncGuestInFlight = null;
        _inFlightSyncKey = null;
      }
    }
  }

  Future<void> _performSyncLocalGuestSession(
    GuestUser rawUser, {
    required bool force,
  }) async {
    final user = await _ensureUserHasKithId(rawUser);
    final fcmToken = storage.getString('kith_fcm_token') ?? '';
    final fingerprint = [
      user.id,
      user.kithId,
      user.displayName,
      user.recoveryKey,
      user.anonymousToken,
      user.avatarUrl ?? '',
      fcmToken,
    ].join('|');

    final lastSyncedAt = _lastSyncedGuestAt;
    if (!force &&
        _lastSyncedGuestFingerprint == fingerprint &&
        lastSyncedAt != null &&
        DateTime.now().difference(lastSyncedAt) < _guestSyncCooldown) {
      return;
    }

    try {
      if (apiClient.isRateLimited) {
        return;
      }
      if (user.anonymousToken.isNotEmpty) {
        apiClient.setAuthToken(user.anonymousToken);
        realtimeClient?.setAuthToken(user.anonymousToken);
      }

      await apiClient.post('/auth/sync-guest', body: {
        'id': user.id,
        'kithId': user.kithId,
        'kith_id': user.kithId,
        'displayName': user.displayName,
        'recoveryKey': user.recoveryKey,
        'token': user.anonymousToken,
        'avatarUrl': user.avatarUrl,
      });
      _lastSyncedGuestFingerprint = fingerprint;
      _lastSyncedGuestAt = DateTime.now();

      if (fcmToken.isNotEmpty) {
        final deviceId = storage.getString('kith_device_id') ?? storage.getDeviceId();
        await apiClient.post('/auth/fcm-token', body: {
          'token': fcmToken,
          'deviceId': deviceId,
          'platform': 'android',
          'userId': user.id,
          'accountId': user.effectiveAccountId,
        });

        if (SupabaseConfig.isConfigured) {
          try {
            await _cloudSync.registerFcmToken(
              userId: user.effectiveAccountId,
              deviceId: deviceId,
              token: fcmToken,
              platform: 'android',
            );
          } catch (_) {}
        }
      }
    } catch (_) {
      // Non-blocking background sync to Kith backend
    }

    // Layer 2: Also sync to Supabase with salted cryptographic hashing
    try {
      final deviceId = storage.getDeviceId();
      await _cloudSync.registerOrUpdateAccount(
        accountId: user.effectiveAccountId,
        recoveryKey: user.recoveryKey,
        displayName: user.displayName,
        avatarUrl: user.avatarUrl,
        deviceId: deviceId,
      );
    } catch (_) {}

    // Layer 1: Anchor identity in Android Keystore
    try {
      await _secureId.persistGuestIdentity(user.id, user.recoveryKey);
      if (user.hasKithId) {
        await _secureId.persistKithId(user.kithId);
      }
    } catch (_) {}
  }

  /// Retrieves the existing cached session if present.
  GuestUser? getCurrentUser() {
    final json = storage.getSavedUser();
    if (json == null) return null;
    return GuestUser.fromJson(json);
  }

  /// Detects reinstall scenario and restores guest session from secure/Supabase storage.
  Future<GuestUser?> restoreGuestIfNeeded() async {
    // Fast path: SharedPreferences has a valid user — ensure canonical Kith ID backfill if missing
    final cached = getCurrentUser();
    if (cached != null) {
      if (!cached.hasKithId) {
        final backfilled = await _ensureUserHasKithId(cached);
        unawaited(syncLocalGuestSession(backfilled));
        return backfilled;
      }
      final persistedKithId = await _secureId.getPersistedKithId();
      if (persistedKithId == null || persistedKithId.isEmpty) {
        unawaited(_secureId.persistKithId(cached.kithId));
      }
      return cached;
    }

    // Slow path: SharedPreferences is empty — check if Keystore has an anchor
    final secureId = await _secureId.getPersistedGuestId();
    if (secureId == null || secureId.isEmpty) {
      // True fresh install — no identity anywhere
      return null;
    }

    // Reinstall detected: Keystore has guest ID but SharedPreferences is empty.
    // Attempt to restore from Supabase by guest ID.
    final supabaseRow = await _supabaseSync.recoverById(secureId);
    if (supabaseRow != null) {
      final persistedKey = await _secureId.getPersistedRecoveryKey() ?? '';
      final userJson = SupabaseGuestSync.rowToUserJson(supabaseRow, persistedKey);
      final user = await _ensureUserHasKithId(GuestUser.fromJson(userJson));
      // Restore to SharedPreferences (and recovery vault)
      await storage.saveUser(user.toJson());
      apiClient.setAuthToken(user.anonymousToken);
      realtimeClient?.setAuthToken(user.anonymousToken);
      // Re-anchor the recovery key & Kith ID in Keystore
      await _secureId.persistGuestIdentity(user.id, user.recoveryKey);
      if (user.hasKithId) {
        await _secureId.persistKithId(user.kithId);
      }

      // Restore full cloud datasets for this account
      unawaited(_restoreAccountDataFromCloud(user.effectiveAccountId));

      return user;
    }

    // Fallback: If Keystore has both ID and Recovery Key, reconstruct local session
    final persistedKey = await _secureId.getPersistedRecoveryKey();
    if (persistedKey != null && persistedKey.isNotEmpty) {
      final vaultUserJson = storage.getUserByRecoveryKey(persistedKey);
      final vaultName = vaultUserJson != null ? (vaultUserJson['displayName'] ?? vaultUserJson['display_name']) as String? : null;
      final persistedKithId = await _secureId.getPersistedKithId();

      final user = GuestUser(
        id: secureId,
        kithId: persistedKithId ?? KithIdGenerator.generate(notEqualTo: persistedKey),
        displayName: (vaultName != null && vaultName.trim().isNotEmpty && vaultName != 'Traveler') ? vaultName.trim() : (vaultName ?? 'Traveler'),
        recoveryKey: persistedKey,
        anonymousToken: 'kith_sess_${secureId.replaceAll('usr_', '')}',
        createdAt: DateTime.now(),
        isLinkedToAccount: false,
      );
      await storage.saveUser(user.toJson());
      await _secureId.persistKithId(user.kithId);
      apiClient.setAuthToken(user.anonymousToken);
      realtimeClient?.setAuthToken(user.anonymousToken);
      syncLocalGuestSession(user);
      unawaited(_restoreAccountDataFromCloud(user.effectiveAccountId));
      return user;
    }

    return null;
  }

  /// Restores all cloud data for an account and writes into LocalStorageService.
  Future<void> _restoreAccountDataFromCloud(String accountId) async {
    try {
      final data = await _cloudSync.fetchFullAccountData(accountId);

      // 1. Trips - Non-destructive merge preserving local virtual members and offline state
      final trips = data['trips'] as List<Map<String, dynamic>>? ?? [];
      if (trips.isNotEmpty) {
        final existingTrips = storage.getSavedTrips();
        final tripMap = <String, Map<String, dynamic>>{};
        for (final t in existingTrips) {
          final id = t['id']?.toString();
          if (id != null) tripMap[id] = t;
        }
        for (final remoteJson in trips) {
          final id = remoteJson['id']?.toString();
          if (id == null) continue;
          if (tripMap.containsKey(id)) {
            try {
              final localTrip = Trip.fromJson(tripMap[id]!);
              final remoteTrip = Trip.fromJson(remoteJson);
              final mergeResult = localTrip.mergeWithDetailed(remoteTrip);
              tripMap[id] = mergeResult.mergedTrip.toJson();
              if (mergeResult.memberIdMap.isNotEmpty) {
                await storage.translateMemberIds(
                  tripId: id,
                  translationMap: mergeResult.memberIdMap,
                );
              }
            } catch (_) {
              tripMap[id] = remoteJson;
            }
          } else {
            tripMap[id] = remoteJson;
          }
        }
        await storage.saveTrips(tripMap.values.toList());
      }

      // 2. Expenses
      final expensesByTrip = data['expenses'] as Map<String, List<Map<String, dynamic>>>? ?? {};
      for (final entry in expensesByTrip.entries) {
        final tripId = entry.key;
        final serverExpenses = entry.value;
        final existingExpenses = storage.getSavedExpenses(tripId);
        final expMap = {for (final e in existingExpenses) e['id']: e};
        for (final e in serverExpenses) {
          expMap[e['id']] = e;
        }
        await storage.saveExpenses(tripId, expMap.values.toList());
      }

      // 3. Settlements
      final settlementsByTrip = data['settlements'] as Map<String, List<Map<String, dynamic>>>? ?? {};
      for (final entry in settlementsByTrip.entries) {
        final tripId = entry.key;
        final serverSettlements = entry.value;
        final existingSettlements = storage.getSavedTripSettlements(tripId);
        final stlMap = {for (final s in existingSettlements) s['id']: s};
        for (final s in serverSettlements) {
          stlMap[s['id']] = s;
        }
        await storage.saveTripSettlements(tripId, stlMap.values.toList());
      }

      // 4. Personal Expenses
      final personalExpenses = data['personal_expenses'] as List<Map<String, dynamic>>? ?? [];
      if (personalExpenses.isNotEmpty) {
        final existingPE = storage.getSavedPersonalExpenses();
        final peMap = {for (final pe in existingPE) pe['id']: pe};
        for (final pe in personalExpenses) {
          peMap[pe['id']] = pe;
        }
        await storage.savePersonalExpenses(peMap.values.toList());
      }

      // 5. Personal Debts
      final personalDebts = data['personal_debts'] as List<Map<String, dynamic>>? ?? [];
      if (personalDebts.isNotEmpty) {
        final existingPD = storage.getSavedPersonalDebts();
        final pdMap = {for (final pd in existingPD) pd['id']: pd};
        for (final pd in personalDebts) {
          pdMap[pd['id']] = pd;
        }
        await storage.savePersonalDebts(pdMap.values.toList());
      }

      debugPrint('[AuthService] Restored ${trips.length} trips and associated data from cloud');
    } catch (e) {
      debugPrint('[AuthService] _restoreAccountDataFromCloud notice: $e');
    }
  }

  /// Creates a new guest session with a cryptographically secure recovery key.
  Future<GuestUser> createGuestUser({
    required String displayName,
    String? avatarUrl,
  }) async {
    final trimmedName = displayName.trim().isEmpty ? 'Traveler' : displayName.trim();
    final deviceId = storage.getDeviceId();

    try {
      final res = await apiClient.post('/auth/guest', body: {
        'displayName': trimmedName,
        'avatarUrl': avatarUrl,
      });

      if (res is Map<String, dynamic>) {
        final data = res.containsKey('data') && res['data'] is Map<String, dynamic>
            ? res['data'] as Map<String, dynamic>
            : res;
        if (data.containsKey('user')) {
          final userData = Map<String, dynamic>.from(data['user'] as Map);
          final token = data['token'] as String? ?? userData['anonymousToken'] as String? ?? '';
          if (token.isNotEmpty && (!userData.containsKey('anonymousToken') || userData['anonymousToken'] == null)) {
            userData['anonymousToken'] = token;
          }

          final user = await _ensureUserHasKithId(GuestUser.fromJson(userData));
          apiClient.setAuthToken(token);
          realtimeClient?.setAuthToken(token);
          await storage.saveUser(user.toJson());
          await _secureId.persistGuestIdentity(user.id, user.recoveryKey);
          await _secureId.persistKithId(user.kithId);
          await syncLocalGuestSession(user);
          _notifySessionRestored(user);
          return user;
        }
      }
    } catch (_) {
      // Offline fallback: generate local session and queue sync
    }

    final id = 'usr_${_uuid.v4().replaceAll('-', '').substring(0, 12)}';
    final recoveryKey = RecoveryKeyService.generateKey();
    final kithId = KithIdGenerator.generate(notEqualTo: recoveryKey);
    final token = 'kith_sess_${_uuid.v4().replaceAll('-', '')}';

    final user = GuestUser(
      id: id,
      accountId: id,
      kithId: kithId,
      displayName: trimmedName,
      avatarUrl: avatarUrl,
      recoveryKey: recoveryKey,
      anonymousToken: token,
      createdAt: DateTime.now(),
      isLinkedToAccount: false,
    );

    apiClient.setAuthToken(token);
    realtimeClient?.setAuthToken(token);
    await storage.saveUser(user.toJson());
    await storage.saveUserToRecoveryVault(user.toJson());

    // Register securely on Supabase
    try {
      await _cloudSync.registerOrUpdateAccount(
        accountId: user.effectiveAccountId,
        recoveryKey: recoveryKey,
        displayName: trimmedName,
        avatarUrl: avatarUrl,
        deviceId: deviceId,
      );
      await _supabaseSync.upsertGuestSession(user);
    } catch (_) {}

    // Anchor in Android Keystore
    unawaited(_secureId.persistGuestIdentity(user.id, recoveryKey));
    unawaited(_secureId.persistKithId(user.kithId));
    await syncLocalGuestSession(user);
    _notifySessionRestored(user);

    return user;
  }

  /// Normalizes a recovery key format regardless of casing, spaces, underscores, or missing KITH- prefix.
  static String normalizeRecoveryKey(String raw) => RecoveryKeyService.normalizeKey(raw);

  /// Recovers a session across devices via recovery key or reviewer email.
  Future<GuestUser?> recoverUser(String recoveryKey) async {
    final rawTrimmed = recoveryKey.trim();
    if (rawTrimmed.toLowerCase().contains('review.nirniq') || rawTrimmed.toUpperCase().contains('PLAY-REVW')) {
      return loginWithReviewerEmail();
    }

    final cleanKey = RecoveryKeyService.normalizeKey(recoveryKey);
    if (cleanKey.isEmpty) return null;

    // 0. Check if locally marked as deleted
    if (storage.isRecoveryKeyDeleted(cleanKey)) {
      debugPrint('[AuthService] Recovery attempt for deleted recovery key rejected: $cleanKey');
      throw const AccountDeletedException(
        message: 'This account has been permanently deleted. Please create a new account.',
      );
    }

    final deviceId = storage.getDeviceId();

    // 1. Check active local match (refresh backend token via /auth/recover when reachable)
    final existing = getCurrentUser();
    if (existing != null && RecoveryKeyService.normalizeKey(existing.recoveryKey) == cleanKey) {
      try {
        final backendRes = await apiClient.post('/auth/recover', body: {'recoveryKey': cleanKey});
        final refreshed = await _applyAuthResponseUser(backendRes, fallbackUser: existing);
        if (refreshed != null) {
          await syncLocalGuestSession(refreshed);
          _notifySessionRestored(refreshed);
          return refreshed;
        }
      } on AccountDeletedException {
        await storage.markRecoveryKeyDeleted(cleanKey);
        await storage.removeUserFromRecoveryVault(cleanKey);
        rethrow;
      } on ApiException catch (e) {
        if (e.code == 'ACCOUNT_DELETED' ||
            e.statusCode == 403 ||
            e.message.toLowerCase().contains('permanently deleted')) {
          await storage.markRecoveryKeyDeleted(cleanKey);
          await storage.removeUserFromRecoveryVault(cleanKey);
          throw AccountDeletedException(
            message: e.message.isNotEmpty ? e.message : 'This account has been permanently deleted.',
          );
        }
        debugPrint('[AuthService] Active user server refresh notice (${e.statusCode}): ${e.message}');
      } catch (e) {
        debugPrint('[AuthService] Offline/fallback active user recovery: $e');
      }
      _notifySessionRestored(existing);
      return existing;
    }

    // 2. Query Supabase using salted cryptographic verification
    Map<String, dynamic>? supabaseRow;
    try {
      supabaseRow = await _cloudSync.recoverAccount(cleanKey, deviceId: deviceId);
    } on AccountDeletedException catch (e) {
      debugPrint('[AuthService] Supabase account permanently deleted: $e');
      await storage.markRecoveryKeyDeleted(cleanKey);
      await storage.removeUserFromRecoveryVault(cleanKey);
      rethrow;
    } catch (e) {
      debugPrint('[AuthService] Supabase cloud recovery notice: $e');
    }

    if (supabaseRow == null) {
      try {
        supabaseRow = await _supabaseSync.recoverByRecoveryKey(cleanKey);
      } catch (e) {
        debugPrint('[AuthService] Supabase guest sync recovery notice: $e');
      }
    }

    if (supabaseRow != null) {
      final accountId = (supabaseRow['id'] ?? supabaseRow['accountId'] ?? supabaseRow['account_id']) as String;
      final rawDisplayName = supabaseRow['displayName'] as String? ??
          supabaseRow['display_name'] as String? ??
          supabaseRow['name'] as String?;
      final displayName = (rawDisplayName != null && rawDisplayName.trim().isNotEmpty)
          ? rawDisplayName.trim()
          : 'Traveler';
      final token = (supabaseRow['anonymous_token'] as String?) ??
          (supabaseRow['token'] as String?) ??
          'kith_sess_${accountId.replaceAll('usr_', '')}';

      final user = GuestUser(
        id: accountId,
        accountId: accountId,
        displayName: displayName,
        recoveryKey: cleanKey,
        anonymousToken: token,
        createdAt: DateTime.tryParse(supabaseRow['created_at'] as String? ?? '') ?? DateTime.now(),
        isLinkedToAccount: false,
      );

      apiClient.setAuthToken(token);
      realtimeClient?.setAuthToken(token);
      await storage.saveUser(user.toJson());
      await _secureId.persistGuestIdentity(user.id, cleanKey);

      // Fetch and merge all account data from Supabase
      try {
        await _restoreAccountDataFromCloud(accountId);
      } catch (e) {
        debugPrint('[AuthService] Restore account data notice: $e');
      }

      _notifySessionRestored(user);
      return user;
    }

    // 3. Query Render backend /auth/recover
    try {
      final backendRes = await apiClient.post('/auth/recover', body: {'recoveryKey': cleanKey});
      final data = (backendRes is Map<String, dynamic> && backendRes.containsKey('data'))
          ? backendRes['data'] as Map<String, dynamic>
          : (backendRes is Map<String, dynamic> ? backendRes : null);
      if (data != null) {
        final userMap = data['user'] as Map<String, dynamic>?;
        if (userMap != null) {
          final user = await _ensureUserHasKithId(GuestUser.fromJson(userMap));
          apiClient.setAuthToken(user.anonymousToken);
          realtimeClient?.setAuthToken(user.anonymousToken);
          await storage.saveUser(user.toJson());
          await storage.saveUserToRecoveryVault(user.toJson());
          await _secureId.persistGuestIdentity(user.id, user.recoveryKey);
          await _secureId.persistKithId(user.kithId);
          await syncLocalGuestSession(user);
          _notifySessionRestored(user);
          return user;
        }
      }
    } on AccountDeletedException catch (e) {
      debugPrint('[AuthService] Backend account permanently deleted: $e');
      await storage.markRecoveryKeyDeleted(cleanKey);
      await storage.removeUserFromRecoveryVault(cleanKey);
      rethrow;
    } on ApiException catch (e) {
      if (e.code == 'ACCOUNT_DELETED' || e.statusCode == 403 || e.message.toLowerCase().contains('permanently deleted')) {
        await storage.markRecoveryKeyDeleted(cleanKey);
        await storage.removeUserFromRecoveryVault(cleanKey);
        throw AccountDeletedException(
          message: e.message.isNotEmpty ? e.message : 'This account has been permanently deleted.',
        );
      }
      debugPrint('[AuthService] Backend server recovery notice: $e');
    } catch (e) {
      debugPrint('[AuthService] Backend server recovery notice: $e');
    }

    // 4. Fallback to local device Recovery Vault (ONLY if not deleted)
    if (!storage.isRecoveryKeyDeleted(cleanKey)) {
      final vaultUserJson = storage.getUserByRecoveryKey(cleanKey);
      if (vaultUserJson != null) {
        final user = await _ensureUserHasKithId(GuestUser.fromJson(vaultUserJson));
        apiClient.setAuthToken(user.anonymousToken);
        realtimeClient?.setAuthToken(user.anonymousToken);
        await storage.saveUser(user.toJson());
        unawaited(_secureId.persistGuestIdentity(user.id, user.recoveryKey));
        unawaited(_secureId.persistKithId(user.kithId));
        syncLocalGuestSession(user);
        _notifySessionRestored(user);
        return user;
      }
    } else {
      throw const AccountDeletedException(
        message: 'This account has been permanently deleted. Please create a new account.',
      );
    }

    return null;
  }

  /// Rotates the Recovery Key for the current authenticated user.
  Future<String> rotateRecoveryKey() async {
    final current = getCurrentUser();
    if (current == null) {
      throw Exception('No active user to rotate recovery key.');
    }

    final newKey = RecoveryKeyService.generateKey();
    final updated = current.copyWith(recoveryKey: newKey);

    await storage.saveUser(updated.toJson());
    await _secureId.persistGuestIdentity(updated.id, newKey);

    try {
      await _cloudSync.rotateRecoveryKey(
        accountId: updated.effectiveAccountId,
        newRecoveryKey: newKey,
        displayName: updated.displayName,
      );
    } catch (_) {}

    return newKey;
  }

  /// Direct sign-in for Google Play store review team (review.nirniq@gmail.com)
  Future<GuestUser> loginWithReviewerEmail({String email = 'review.nirniq@gmail.com'}) async {
    final cleanEmail = email.trim().toLowerCase();
    final user = GuestUser(
      id: 'usr_play_reviewer',
      accountId: 'usr_play_reviewer',
      displayName: 'Play Reviewer',
      recoveryKey: 'KITH-PLAY-REVW',
      anonymousToken: 'kith_sess_play_reviewer_token',
      createdAt: DateTime.now(),
      isLinkedToAccount: true,
      email: cleanEmail,
    );
    await storage.saveUser(user.toJson());
    apiClient.setAuthToken(user.anonymousToken);
    realtimeClient?.setAuthToken(user.anonymousToken);
    _notifySessionRestored(user);
    return user;
  }

  /// Links the current anonymous guest session to a verified email or external auth provider.
  Future<GuestUser> linkToAccount({
    required String email,
    required String provider,
    String? displayName,
  }) async {
    final currentGuest = getCurrentUser();
    final cleanEmail = email.trim().toLowerCase();
    final cleanDisplayName = (displayName != null && displayName.trim().isNotEmpty)
        ? displayName.trim()
        : (currentGuest?.displayName ?? 'Traveler');

    final updatedUser = (currentGuest ?? GuestUser(
      id: 'usr_${_uuid.v4().replaceAll('-', '').substring(0, 12)}',
      displayName: cleanDisplayName,
      recoveryKey: RecoveryKeyService.generateKey(),
      anonymousToken: 'kith_sess_${cleanEmail.hashCode.abs()}',
      createdAt: DateTime.now(),
      isLinkedToAccount: true,
    )).copyWith(
      isLinkedToAccount: true,
      email: cleanEmail,
      displayName: cleanDisplayName,
    );

    await storage.saveUser(updatedUser.toJson());
    apiClient.setAuthToken(updatedUser.anonymousToken);
    realtimeClient?.setAuthToken(updatedUser.anonymousToken);
    syncLocalGuestSession(updatedUser);
    _notifySessionRestored(updatedUser);
    return updatedUser;
  }

  /// Signs in or canonicalizes account via Nirniq Account credentials.
  Future<GuestUser> signInWithNirniq({
    required String email,
    required String displayName,
    String? photoUrl,
    String? nirniqId,
    String? googleId,
    String? supabaseUserId,
  }) async {
    final currentGuest = getCurrentUser();
    final cleanEmail = email.trim().toLowerCase();
    final cleanDisplayName = displayName.trim().isNotEmpty
        ? displayName.trim()
        : (currentGuest?.displayName ?? 'Traveler');
    final cleanNirniqId = nirniqId ?? supabaseUserId ?? 'nrn_${cleanEmail.hashCode.abs()}';

    try {
      final res = await apiClient.post('/auth/google', body: {
        'email': cleanEmail,
        'displayName': cleanDisplayName,
        'photoUrl': photoUrl,
        'googleId': googleId,
        'supabaseUserId': supabaseUserId,
        'nirniqId': cleanNirniqId,
        'currentGuestId': currentGuest?.id,
      });

      final data = (res is Map<String, dynamic> && res.containsKey('data') && res['data'] is Map<String, dynamic>)
          ? res['data'] as Map<String, dynamic>
          : (res is Map<String, dynamic> ? res : <String, dynamic>{});

      if (data.containsKey('user')) {
        final userData = data['user'] as Map<String, dynamic>;
        final token = data['token'] as String? ?? userData['anonymousToken'] as String? ?? '';
        final user = await _ensureUserHasKithId(GuestUser.fromJson(userData));

        await storage.saveUser(user.toJson());
        await _secureId.persistKithId(user.kithId);
        apiClient.setAuthToken(token);
        realtimeClient?.setAuthToken(token);

        if (currentGuest != null && currentGuest.id != user.id) {
          await _reTagLocalGuestData(currentGuest.id, user.id);
        }

        syncLocalGuestSession(user);
        _notifySessionRestored(user);
        return user;
      }
    } catch (_) {
      // Offline fallback: continue
    }

    final deterministicId = supabaseUserId ??
        (googleId != null && googleId.isNotEmpty ? 'usr_g_$googleId' : 'usr_nrn_${cleanEmail.hashCode.abs()}');

    final fallbackRecovery = RecoveryKeyService.generateKey();
    final updatedUser = (currentGuest ?? GuestUser(
      id: deterministicId,
      kithId: KithIdGenerator.generate(notEqualTo: fallbackRecovery),
      displayName: cleanDisplayName,
      avatarUrl: photoUrl,
      recoveryKey: fallbackRecovery,
      anonymousToken: 'kith_sess_${cleanEmail.hashCode.abs()}',
      createdAt: DateTime.now(),
      isLinkedToAccount: true,
    )).ensureKithId().copyWith(
      id: currentGuest != null ? currentGuest.id : deterministicId,
      isLinkedToAccount: true,
      email: cleanEmail,
      nirniqId: cleanNirniqId,
      googleId: googleId,
      displayName: cleanDisplayName,
      avatarUrl: photoUrl ?? currentGuest?.avatarUrl,
    );

    await storage.saveUser(updatedUser.toJson());
    await _secureId.persistKithId(updatedUser.kithId);
    apiClient.setAuthToken(updatedUser.anonymousToken);
    realtimeClient?.setAuthToken(updatedUser.anonymousToken);
    if (currentGuest != null && currentGuest.id != updatedUser.id) {
      await _reTagLocalGuestData(currentGuest.id, updatedUser.id);
    }
    syncLocalGuestSession(updatedUser);
    _notifySessionRestored(updatedUser);
    return updatedUser;
  }

  Future<void> _reTagLocalGuestData(String oldGuestId, String canonicalUserId) async {
    try {
      final personalExpenses = storage.getSavedPersonalExpenses();
      for (final exp in personalExpenses) {
        if (exp['userId'] == oldGuestId) {
          exp['userId'] = canonicalUserId;
        }
      }
      await storage.savePersonalExpenses(personalExpenses);

      final personalDebts = storage.getSavedPersonalDebts();
      for (final debt in personalDebts) {
        if (debt['userId'] == oldGuestId) {
          debt['userId'] = canonicalUserId;
        }
      }
      await storage.savePersonalDebts(personalDebts);

      final trips = storage.getSavedTrips();
      for (final trip in trips) {
        if (trip['creatorId'] == oldGuestId) {
          trip['creatorId'] = canonicalUserId;
        }
        final members = trip['members'] as List<dynamic>?;
        if (members != null) {
          for (final m in members) {
            if (m is Map<String, dynamic> && m['userId'] == oldGuestId) {
              m['userId'] = canonicalUserId;
            }
          }
        }
      }
      await storage.saveTrips(trips);

      final mutations = storage.getMutationQueue();
      for (final m in mutations) {
        if (m['userId'] == oldGuestId || m['userId'] == null) {
          m['userId'] = canonicalUserId;
        }
        final payload = m['payload'] as Map<String, dynamic>?;
        if (payload != null) {
          if (payload['userId'] == oldGuestId || payload['userId'] == null) {
            payload['userId'] = canonicalUserId;
          }
          if (payload['creatorId'] == oldGuestId || payload['creatorId'] == null) {
            payload['creatorId'] = canonicalUserId;
          }
        }
      }
      await storage.saveMutationQueue(mutations);
    } catch (_) {}
  }

  /// Signs in or canonicalizes account via Google credentials.
  Future<GuestUser> signInWithGoogle({
    required String email,
    required String displayName,
    String? photoUrl,
    String? googleId,
    String? supabaseUserId,
  }) {
    return signInWithNirniq(
      email: email,
      displayName: displayName,
      photoUrl: photoUrl,
      googleId: googleId,
      supabaseUserId: supabaseUserId,
    );
  }

  /// Revokes backend session and clears local credentials.

  Future<GuestUser?> restoreNirniqSession() async {
    final session = GoogleAuthService.currentSession;
    if (session == null) return null;

    final supabaseUser = session.user;
    final email = supabaseUser.email;
    if (email == null || email.isEmpty) return null;

    final cached = getCurrentUser();
    if (cached != null && cached.email?.toLowerCase() == email.toLowerCase()) {
      apiClient.setAuthToken(cached.anonymousToken);
      realtimeClient?.setAuthToken(cached.anonymousToken);
      return cached;
    }

    try {
      final displayName = supabaseUser.userMetadata?['full_name'] as String? ??
          supabaseUser.userMetadata?['name'] as String? ??
          email.split('@')[0];
      final photoUrl = supabaseUser.userMetadata?['avatar_url'] as String?;
      final googleId = supabaseUser.userMetadata?['sub'] as String? ?? supabaseUser.id;

      return await signInWithNirniq(
        email: email,
        displayName: displayName,
        photoUrl: photoUrl,
        googleId: googleId,
        supabaseUserId: supabaseUser.id,
      );
    } catch (_) {
      return null;
    }
  }

  Future<GuestUser?> restoreSupabaseSession() => restoreNirniqSession();

  /// Ensures an active, backend-valid [GuestUser] session exists before
  /// sensitive operations (e.g. joining a trip after an app update/reinstall).
  ///
  /// 1. If a cached user exists, attempts a silent backend refresh using the
  ///    active provider session or cryptographic recovery key.
  /// 2. If no cached user exists (e.g. reinstall), restores from Keystore /
  ///    Supabase via [restoreGuestIfNeeded] or [restoreNirniqSession] and refreshes.
  /// Returns the refreshed [GuestUser], or `null` if no credentials can auto-refresh.
  Future<GuestUser?> ensureValidSession() async {
    if (apiClient.isRateLimited) {
      return null;
    }
    if (_ensureSessionInFlight != null) {
      return _ensureSessionInFlight!.future;
    }
    if (_refreshInFlight != null) {
      final ok = await _refreshInFlight!.future;
      return ok ? getCurrentUser() : null;
    }

    final completer = Completer<GuestUser?>();
    _ensureSessionInFlight = completer;
    _isRecoveringSession = true;
    try {
      var user = getCurrentUser();
      if (user == null) {
        user = await restoreGuestIfNeeded();
        user ??= await restoreNirniqSession();
      }

      final refreshed = await refreshSession();
      final result = refreshed ? (getCurrentUser() ?? user) : null;
      if (!completer.isCompleted) {
        completer.complete(result);
      }
      return result;
    } catch (_) {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
      return null;
    } finally {
      _isRecoveringSession = false;
      if (identical(_ensureSessionInFlight, completer)) {
        _ensureSessionInFlight = null;
      }
    }
  }

  /// Silently re-authenticates with the backend using stored `kithId`, `userId`,
  /// and cryptographic `recoveryKey` from local storage or `FlutterSecureStorage`.
  Future<GuestUser?> recoverSessionWithStoredCredentials() async {
    if (apiClient.isRateLimited) {
      return null;
    }
    final current = getCurrentUser();
    final storedKey = (current?.recoveryKey.isNotEmpty == true)
        ? current!.recoveryKey
        : await _secureId.getPersistedRecoveryKey();
    final cleanKey = storedKey != null && storedKey.isNotEmpty
        ? RecoveryKeyService.normalizeKey(storedKey)
        : '';
    if (cleanKey.isEmpty || storage.isRecoveryKeyDeleted(cleanKey)) {
      return null;
    }

    final storedKithId = (current?.hasKithId == true)
        ? current!.kithId
        : await _secureId.getPersistedKithId();
    final storedUserId = (current?.id.isNotEmpty == true)
        ? current!.id
        : await _secureId.getPersistedGuestId();

    try {
      final backendRes = await apiClient.post(
        '/auth/recover',
        body: {
          'recoveryKey': cleanKey,
          if (storedKithId != null && storedKithId.isNotEmpty)
            'kithId': storedKithId,
          if (storedUserId != null && storedUserId.isNotEmpty)
            'userId': storedUserId,
        },
      );
      final fallbackUser = current ??
          GuestUser(
            id: storedUserId ?? '',
            displayName: 'Guest',
            recoveryKey: cleanKey,
            anonymousToken: '',
            kithId: storedKithId ?? '',
            createdAt: DateTime.now(),
          );
      final refreshed = await _applyAuthResponseUser(
        backendRes,
        fallbackUser: fallbackUser,
      );
      if (refreshed != null) {
        _notifySessionRestored(refreshed);
      }
      return refreshed;
    } on AccountDeletedException catch (e) {
      await handleAccountDeletedGlobally(reason: e.message);
      return null;
    } on ApiException catch (e) {
      if (e.code == 'ACCOUNT_DELETED' ||
          e.statusCode == 403 ||
          e.message.toLowerCase().contains('permanently deleted')) {
        await handleAccountDeletedGlobally(reason: e.message);
      }
      debugPrint('[AuthService] Stored credential recovery rejected (${e.statusCode}): ${e.message}');
      return null;
    } catch (e) {
      debugPrint('[AuthService] Stored credential recovery error: $e');
      return null;
    }
  }

  /// Attempts one silent backend session refresh using the active provider session
  /// or local cryptographic recovery key without triggering UI loops.
  Future<bool> refreshSession() async {
    if (_refreshInFlight != null) {
      return _refreshInFlight!.future;
    }
    if (apiClient.isRateLimited) {
      _lastRefreshHitRateLimit = true;
      return false;
    }

    final completer = Completer<bool>();
    _refreshInFlight = completer;
    _lastRefreshHitRateLimit = false;
    _lastRefreshAccountNotFound = false;
    _lastRefreshMissingCredentials = false;

    bool completeRefresh(bool result) {
      _lastFailedRefreshAt = result ? null : DateTime.now();
      if (!completer.isCompleted) {
        completer.complete(result);
      }
      return result;
    }

    try {
      final saved = storage.getSavedUser();
      final current = getCurrentUser();
      final rawSavedKey = saved?['recoveryKey']?.toString().trim() ?? '';
      final storedKey = rawSavedKey.isNotEmpty
          ? rawSavedKey
          : await _secureId.getPersistedRecoveryKey();
      final cleanKey = storedKey != null && storedKey.isNotEmpty
          ? RecoveryKeyService.normalizeKey(storedKey)
          : '';
      if (cleanKey.isNotEmpty && storage.isRecoveryKeyDeleted(cleanKey)) {
        _lastRefreshAccountNotFound = true;
        return completeRefresh(false);
      }

      // 1. Try active Google/Supabase provider re-exchange if available
      final session = GoogleAuthService.currentSession;
      if (session != null && current != null) {
        final supabaseUser = session.user;
        final email = supabaseUser.email?.trim().toLowerCase();
        if (email != null && email.isNotEmpty) {
          try {
            final res = await apiClient.post('/auth/google', body: {
              'email': email,
              'displayName': supabaseUser.userMetadata?['full_name'] ??
                  supabaseUser.userMetadata?['name'] ??
                  current.displayName,
              'photoUrl': supabaseUser.userMetadata?['avatar_url'] ?? current.avatarUrl,
              'googleId': supabaseUser.userMetadata?['sub'] ?? supabaseUser.id,
              'supabaseUserId': supabaseUser.id,
              'nirniqId': current.nirniqId ?? supabaseUser.id,
              'currentGuestId': current.id,
            });
            final refreshed = await _applyAuthResponseUser(res, fallbackUser: current);
            if (refreshed != null) {
              _notifySessionRestored(refreshed);
              return completeRefresh(true);
            }
          } on AccountDeletedException catch (e) {
            _lastRefreshAccountNotFound = true;
            await handleAccountDeletedGlobally(reason: e.message);
            return completeRefresh(false);
          } on ApiException catch (e) {
            if (e.statusCode == 429) {
              _lastRefreshHitRateLimit = true;
              return completeRefresh(false);
            }
            debugPrint('[AuthService] Google provider refresh notice: $e');
          } catch (e) {
            debugPrint('[AuthService] Google provider refresh notice: $e');
          }
        }
      }

      // 2. Single silent renewal attempt (/auth/refresh using kithId + recovery credentials)
      final storedKithId = (current?.hasKithId == true)
          ? current!.kithId
          : await _secureId.getPersistedKithId();
      final storedUserId = (current?.id.isNotEmpty == true)
          ? current!.id
          : await _secureId.getPersistedGuestId();

      if (cleanKey.isEmpty) {
        _lastRefreshMissingCredentials = true;
        return completeRefresh(false);
      }

      if (cleanKey.isNotEmpty) {
        final fallbackUser = current ??
            GuestUser(
              id: storedUserId ?? '',
              displayName: 'Guest',
              recoveryKey: cleanKey,
              anonymousToken: '',
              kithId: storedKithId ?? '',
              createdAt: DateTime.now(),
            );
        bool shouldTryLegacyRecover = false;
        try {
          final backendRes = await apiClient.post(
            '/auth/refresh',
            body: {
              if (cleanKey.isNotEmpty) 'recoveryKey': cleanKey,
              if (storedKithId != null && storedKithId.isNotEmpty)
                'kithId': storedKithId,
              if (storedUserId != null && storedUserId.isNotEmpty)
                'userId': storedUserId,
              if (current?.displayName.trim().isNotEmpty == true)
                'displayName': current!.displayName.trim(),
            },
          );
          final refreshed = await _applyAuthResponseUser(
            backendRes,
            fallbackUser: fallbackUser,
          );
          if (refreshed != null) {
            _notifySessionRestored(refreshed);
            return completeRefresh(true);
          }
          // Server returned 200 without token (e.g., legacy endpoint / minimal stub)
          shouldTryLegacyRecover = cleanKey.isNotEmpty && !apiClient.isRateLimited;
        } on AccountDeletedException catch (e) {
          _lastRefreshAccountNotFound = true;
          await handleAccountDeletedGlobally(reason: e.message);
          return completeRefresh(false);
        } on NotFoundException {
          if (cleanKey.isNotEmpty && !apiClient.isRateLimited) {
            shouldTryLegacyRecover = true;
          } else {
            _lastRefreshAccountNotFound = true;
            return completeRefresh(false);
          }
        } on ApiException catch (e) {
          if (e.statusCode == 429) {
            _lastRefreshHitRateLimit = true;
            debugPrint('[AuthService] Silent session refresh rate-limited (429): ${e.message}');
            return completeRefresh(false);
          }
          if (e.code == 'ACCOUNT_DELETED' ||
              e.statusCode == 403 ||
              e.message.toLowerCase().contains('permanently deleted')) {
            _lastRefreshAccountNotFound = true;
            await handleAccountDeletedGlobally(reason: e.message);
            return completeRefresh(false);
          }
          if (e.statusCode == 401) {
            debugPrint('[AuthService] Silent session refresh rejected (401): ${e.message}');
            return completeRefresh(false);
          }
          if (e.statusCode == 404) {
            if (cleanKey.isNotEmpty && !apiClient.isRateLimited) {
              shouldTryLegacyRecover = true;
            } else {
              _lastRefreshAccountNotFound = true;
              return completeRefresh(false);
            }
          } else {
            debugPrint('[AuthService] Silent session refresh rejected (${e.statusCode}): ${e.message}');
            return completeRefresh(false);
          }
        } catch (e) {
          debugPrint('[AuthService] Silent session refresh error: $e');
          return completeRefresh(false);
        }

        // Single fallback to /auth/recover only when /auth/refresh was unsupported/empty (never on 401/429)
        if (shouldTryLegacyRecover) {
          try {
            final recoverRes = await apiClient.post(
              '/auth/recover',
              body: {
                'recoveryKey': cleanKey,
                if (storedKithId != null && storedKithId.isNotEmpty)
                  'kithId': storedKithId,
                if (storedUserId != null && storedUserId.isNotEmpty)
                  'userId': storedUserId,
              },
            );
            final recovered = await _applyAuthResponseUser(
              recoverRes,
              fallbackUser: fallbackUser,
            );
            if (recovered != null) {
              _notifySessionRestored(recovered);
              return completeRefresh(true);
            }
          } on AccountDeletedException catch (e) {
            _lastRefreshAccountNotFound = true;
            await handleAccountDeletedGlobally(reason: e.message);
            return completeRefresh(false);
          } on NotFoundException {
            _lastRefreshAccountNotFound = true;
            apiClient.setAuthToken(null);
            realtimeClient?.setAuthToken(null);
            if (storage.getMutationQueue().isEmpty) {
              await logout();
            }
            return completeRefresh(false);
          } on ApiException catch (e) {
            if (e.statusCode == 429) {
              _lastRefreshHitRateLimit = true;
              return completeRefresh(false);
            }
            if (e.code == 'ACCOUNT_DELETED' ||
                e.statusCode == 403 ||
                e.message.toLowerCase().contains('permanently deleted')) {
              _lastRefreshAccountNotFound = true;
              await handleAccountDeletedGlobally(reason: e.message);
            } else if (e.statusCode == 404) {
              _lastRefreshAccountNotFound = true;
              apiClient.setAuthToken(null);
              realtimeClient?.setAuthToken(null);
              if (storage.getMutationQueue().isEmpty) {
                await logout();
              }
            }
            debugPrint('[AuthService] Silent recover fallback rejected (${e.statusCode}): ${e.message}');
            return completeRefresh(false);
          } catch (e) {
            debugPrint('[AuthService] Silent recover fallback error: $e');
          }
        }
      }

      return completeRefresh(false);
    } finally {
      if (identical(_refreshInFlight, completer)) {
        _refreshInFlight = null;
      }
    }
  }

  Future<GuestUser?> _applyAuthResponseUser(
    dynamic res, {
    required GuestUser fallbackUser,
  }) async {
    if (res is! Map<String, dynamic>) return null;
    final data = res.containsKey('data') && res['data'] is Map<String, dynamic>
        ? res['data'] as Map<String, dynamic>
        : res;
    final userMap = data['user'] is Map
        ? Map<String, dynamic>.from(data['user'] as Map)
        : null;
    final token = (data['token'] as String? ??
            userMap?['anonymousToken'] as String? ??
            '')
        .trim();
    if (token.isEmpty) return null;

    final updated = userMap != null
        ? await _ensureUserHasKithId(
            GuestUser.fromJson({...userMap, 'anonymousToken': token}),
          )
        : fallbackUser.copyWith(anonymousToken: token);

    apiClient.setAuthToken(token);
    realtimeClient?.setAuthToken(token);
    await storage.saveUser(updated.toJson());
    await storage.saveUserToRecoveryVault(updated.toJson());
    unawaited(_secureId.persistSessionToken(updated.id, token));
    if (updated.recoveryKey.isNotEmpty) {
      unawaited(_secureId.persistGuestIdentity(updated.id, updated.recoveryKey));
    }
    if (updated.hasKithId) {
      unawaited(_secureId.persistKithId(updated.kithId));
    }
    return updated;
  }

  Future<void> logout({bool isAccountDeletion = false, String? purgeUserId}) async {
    final current = getCurrentUser();
    final targetPurgeId = purgeUserId ?? current?.id;
    try {
      final fcmToken = storage.getString('kith_fcm_token');
      if (fcmToken != null && fcmToken.isNotEmpty) {
        await apiClient.post('/auth/fcm-token/delete', body: {'token': fcmToken});
        if (SupabaseConfig.isConfigured) {
          try {
            await _cloudSync.unregisterFcmToken(fcmToken);
          } catch (_) {}
        }
      } else {
        await apiClient.post('/auth/fcm-token/delete', body: {});
      }
    } catch (_) {}

    try {
      await GoogleAuthService.signOut();
    } catch (_) {}

    apiClient.setAuthToken(null);
    realtimeClient?.setAuthToken(null);
    realtimeClient?.disconnect();
    _lastSyncedGuestFingerprint = null;
    _lastSyncedGuestAt = null;
    _lastStatusCheckAt = null;
    await storage.clearAllUserData(
      isAccountDeletion: isAccountDeletion,
      purgeUserId: targetPurgeId,
    );
    await _secureId.clearSecureIdentity();
    if (isAccountDeletion) {
      try {
        await BackgroundSyncWorker.cancelAll();
      } catch (_) {}
    }
  }

  Future<void> deleteAccount() async {
    final current = getCurrentUser();
    final hasConnectivity = ConnectivityService.hasConfiguredInstance;

    if (hasConnectivity) {
      final isOnline = await ConnectivityService.current.ensureOnline(
        forceProbe: true,
      );
      if (!isOnline) {
        throw StateError(
          'Connect to the internet so we can permanently erase your account and data from the cloud as well as this device.',
        );
      }
    }

    if (current != null) {
      // 1. Delete on Render PostgreSQL backend (DELETE /api/account, fallback to /auth/account on 404).
      // ApiClient automatically attempts 1 single-flight silent session renewal on 401.
      // If the account is already deleted or missing on the server (401/404/AccountDeletedException),
      // proceed with wiping local SQLite, FlutterSecureStorage, and cached trip state so the user is never stranded.
      try {
        await apiClient.delete('/account');
      } on AccountDeletedException catch (e) {
        debugPrint('[AuthService] Account already deleted on server: $e');
      } on ApiException catch (e) {
        if (e.statusCode == 404) {
          try {
            await apiClient.delete('/auth/account');
          } on AccountDeletedException catch (fallbackDeleted) {
            debugPrint('[AuthService] Fallback account already deleted: $fallbackDeleted');
          } on ApiException catch (fallbackErr) {
            if (fallbackErr.statusCode != 404 &&
                fallbackErr.statusCode != 401 &&
                hasConnectivity) {
              rethrow;
            }
            debugPrint('[AuthService] Fallback deleteAccount notice: $fallbackErr');
          } catch (fallbackErr) {
            if (hasConnectivity) rethrow;
            debugPrint('[AuthService] Fallback deleteAccount notice: $fallbackErr');
          }
        } else if (e.statusCode == 401) {
          debugPrint('[AuthService] Session invalid/missing on server during deleteAccount; proceeding with local wipe: $e');
        } else {
          if (hasConnectivity) {
            rethrow;
          }
          debugPrint('[AuthService] Backend deleteAccount notice (unconfigured connectivity): $e');
        }
      } catch (e) {
        if (hasConnectivity) {
          rethrow;
        }
        debugPrint('[AuthService] Backend deleteAccount notice (unconfigured connectivity): $e');
      }

      // 2. Purge all records from Supabase Cloud
      try {
        await _cloudSync.deleteAccount(
          accountId: current.effectiveAccountId,
          recoveryKey: current.recoveryKey,
        );
      } catch (e) {
        debugPrint('[AuthService] Supabase deleteAccount notice: $e');
      }

      // 3. Mark recovery key permanently deleted on local device & purge vault
      if (current.recoveryKey.isNotEmpty) {
        await storage.markRecoveryKeyDeleted(current.recoveryKey);
        await storage.removeUserFromRecoveryVault(current.recoveryKey);
      }
    }

    // 4. Wipe local SQLite, SharedPreferences, Keystore anchor, and disconnect
    await logout(isAccountDeletion: true, purgeUserId: current?.id);
  }

  /// Authoritative global account deletion handler triggered by WebSocket or 401/403 HTTP response.
  Future<void> handleAccountDeletedGlobally({String reason = 'This account has been permanently deleted.'}) async {
    debugPrint('[AuthService] Authoritative global account deletion triggered: $reason');
    final current = getCurrentUser();
    if (current != null && current.recoveryKey.isNotEmpty) {
      await storage.markRecoveryKeyDeleted(current.recoveryKey);
      await storage.removeUserFromRecoveryVault(current.recoveryKey);
    }
    await logout(isAccountDeletion: true, purgeUserId: current?.id);
    if (!_accountDeletedController.isClosed) {
      _accountDeletedController.add(reason);
    }
  }

  /// Actively validates that the active session has not been deleted on another device.
  Future<bool> validateActiveAccountStatus() async {
    final current = getCurrentUser();
    if (current == null) return false;
    if (apiClient.isRateLimited) return true;
    if (_statusCheckInFlight != null) {
      return _statusCheckInFlight!.future;
    }
    final lastAt = _lastStatusCheckAt;
    if (lastAt != null &&
        DateTime.now().difference(lastAt) < _statusCheckCooldown) {
      return _lastStatusCheckResult;
    }

    final completer = Completer<bool>();
    _statusCheckInFlight = completer;

    Future<bool> finish(bool valid) async {
      _lastStatusCheckAt = DateTime.now();
      _lastStatusCheckResult = valid;
      if (!completer.isCompleted) {
        completer.complete(valid);
      }
      return valid;
    }

    try {
      // 1. Check Supabase
      try {
        final supaStatus = await _cloudSync.checkAccountStatus(
          accountId: current.effectiveAccountId,
          recoveryKey: current.recoveryKey,
        );
        if (supaStatus != null &&
            (supaStatus['is_deleted'] == true ||
                supaStatus['status'] == 'DELETED' ||
                supaStatus['error'] == 'ACCOUNT_DELETED')) {
          await handleAccountDeletedGlobally(reason: 'This account was deleted on another device.');
          return await finish(false);
        }
      } catch (_) {}

      // 2. Check Render Backend
      try {
        final res = await apiClient.post('/auth/status', body: {
          'userId': current.id,
          'recoveryKey': current.recoveryKey,
        });
        if (res is Map<String, dynamic>) {
          final data = res['data'] is Map<String, dynamic> ? res['data'] as Map<String, dynamic> : res;
          if (data['isDeleted'] == true || data['status'] == 'DELETED') {
            await handleAccountDeletedGlobally(reason: 'This account was deleted on another device.');
            return await finish(false);
          }
        }
      } on AccountDeletedException catch (e) {
        await handleAccountDeletedGlobally(reason: e.message);
        return await finish(false);
      } on ApiException catch (e) {
        if (e.code == 'ACCOUNT_DELETED' || e.statusCode == 403 || e.message.toLowerCase().contains('permanently deleted')) {
          await handleAccountDeletedGlobally(reason: e.message);
          return await finish(false);
        }
      } catch (_) {}

      return await finish(true);
    } finally {
      if (identical(_statusCheckInFlight, completer)) {
        _statusCheckInFlight = null;
      }
    }
  }

  Future<GuestUser?> updatePaymentInfo(String upiId, {String? upiQr}) async {
    final current = getCurrentUser();
    if (current == null) return null;
    final updated = current.copyWith(upiId: upiId, upiQr: upiQr);
    await storage.saveUser(updated.toJson());
    await storage.setPrimaryUpiId(upiId);
    try {
      await apiClient.post('/auth/payment', body: {'upiId': upiId, 'upiQr': upiQr});
    } catch (_) {
      try {
        await apiClient.put('/users/${current.id}/payment-info', body: {'upiId': upiId, 'upiQr': upiQr});
      } catch (_) {}
    }
    syncLocalGuestSession(updated);
    return updated;
  }

  /// Returns true if [userId] is an active non-virtual member of any active trip.
  static bool hasActiveTripsInStorage(
    LocalStorageService storage,
    String? userId,
  ) {
    if (userId == null || userId.isEmpty) return false;
    final leftIds = storage.getLeftTripIds(userId: userId);
    final kithId = storage.getSavedUser()?['kithId']?.toString();
    for (final rawTrip in storage.getSavedTrips()) {
      final trip = Trip.fromJson(rawTrip);
      if (leftIds.contains(trip.id)) continue;
      if (trip.lifecycleState.name != 'active') continue;
      final isActiveMember = trip.members.any(
        (m) =>
            !m.isMerged &&
            !m.isVirtual &&
            m.isClaimed &&
            (m.userId == userId ||
                m.id == userId ||
                (kithId != null &&
                    kithId.isNotEmpty &&
                    m.userId == kithId)),
      );
      if (isActiveMember) return true;
    }
    return false;
  }

  bool hasActiveTripsForUser(String? userId) =>
      hasActiveTripsInStorage(storage, userId);

  Future<GuestUser> updateUserProfile({
    required String displayName,
    String? phoneNumber,
    String? avatarUrl,
    String? email,
    String? upiId,
    String? bio,
  }) async {
    final current = getCurrentUser();
    if (current == null) {
      throw Exception('No active user session');
    }
    final trimmedNew = displayName.trim();
    final trimmedCurrent = current.displayName.trim();
    final isNameChanging =
        trimmedNew.isNotEmpty && trimmedNew != trimmedCurrent;

    if (isNameChanging && hasActiveTripsForUser(current.id)) {
      throw const ApiException(
        statusCode: 409,
        code: 'ACTIVE_TRIP_NAME_LOCKED',
        message:
            'Name locked during active trips — Complete or leave your active trip(s) to change your display name.',
      );
    }

    final effectiveName = trimmedNew.isNotEmpty ? trimmedNew : trimmedCurrent;
    try {
      await apiClient.patch(
        '/users/me',
        body: {
          'displayName': effectiveName,
          'avatarUrl': ?avatarUrl,
          'email': ?email,
          'upiId': ?upiId,
        },
      );
    } on ApiException catch (e) {
      if (e.statusCode == 409 || e.code == 'ACTIVE_TRIP_NAME_LOCKED') {
        rethrow;
      }
      // Transient backend unavailability falls back to local save + guest sync
    } catch (_) {
      // Offline fallback
    }

    final updated = current.copyWith(
      displayName: effectiveName,
      avatarUrl: avatarUrl ?? current.avatarUrl,
      email: email ?? current.email,
      upiId: upiId ?? current.upiId,
    );
    await storage.saveUser(updated.toJson());

    // Propagate updated displayName cleanly to local trip_members without altering id/userId/kithId
    if (isNameChanging) {
      final savedTrips = storage.getSavedTrips();
      final updatedTrips = <Map<String, dynamic>>[];
      bool changed = false;
      for (final rawTrip in savedTrips) {
        final trip = Trip.fromJson(rawTrip);
        bool tripChanged = false;
        final nextMembers = trip.members.map((m) {
          if (!m.isMerged &&
              (m.userId == current.id ||
                  (current.kithId.isNotEmpty &&
                      m.userId == current.kithId))) {
            tripChanged = true;
            return m.copyWith(displayName: effectiveName);
          }
          return m;
        }).toList();
        if (tripChanged) {
          changed = true;
          updatedTrips.add(trip.copyWith(members: nextMembers).toJson());
        } else {
          updatedTrips.add(rawTrip);
        }
      }
      if (changed) {
        await storage.saveTrips(updatedTrips);
      }
    }

    syncLocalGuestSession(updated);
    return updated;
  }

  Future<String?> getUserUpi(String userId) async {
    final current = getCurrentUser();
    if (current != null && current.id == userId && current.upiId != null) {
      return current.upiId;
    }
    try {
      final res = await apiClient.get('/auth/users/$userId/upi');
      if (res is Map<String, dynamic> && res.containsKey('upiId')) {
        return res['upiId'] as String?;
      }
    } catch (_) {}
    return current?.upiId;
  }

  void dispose() {
    _realtimeSub?.cancel();
    _accountDeletedController.close();
    _sessionRestoredController.close();
  }
}

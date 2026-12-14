import '../../core/services/background_sync_worker.dart';
import '../../core/services/connectivity_service.dart';
import '../../core/services/supabase_cloud_sync.dart';
import '../../core/events/app_event_bus.dart';
import '../../core/events/app_events.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exceptions.dart';
import '../../core/network/realtime_client.dart';
import '../../domain/engine/deterministic_ledger_reconciler.dart';
import '../../domain/engine/expense_merge.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/guest_user.dart';
import '../../domain/models/trip.dart';
import '../../domain/models/trip_member.dart';
import '../repositories/trip_repository.dart';
import 'auth_service.dart';
import 'local_storage_service.dart';

enum MutationType {
  createTrip,
  joinTrip,
  addMember,
  renameMember,
  removeMember,
  convertMemberToVirtual,
  mergeVirtualMember,
  updateTripLifecycle,
  deleteTrip,
  addExpense,
  updateExpense,
  deleteExpense,
  recordExpensePartialPayment,
  transferExpenseCustody,
  createPersonalExpense,
  updatePersonalExpense,
  deletePersonalExpense,
  createPersonalDebt,
  updatePersonalDebt,
  recordPersonalRepayment,
  deletePersonalDebt,
  setPersonalBudget,
  createJourneyMoment,
  deleteJourneyMoment,
  recordTripSettlement,
  confirmTripSettlement,
  disputeTripSettlement,
  submitSettlementProof,
}

enum SyncStatus { synced, syncing, pending, offline, reconnecting, error }

/// Distinguishes device-level offline from cloud/server/Render/Supabase outages
/// when the user's phone has active 5G/Wi-Fi connectivity.
enum SyncHealthState { healthy, deviceOffline, serverError }

enum SyncState { localPending, p2pShared, serverPending, serverAcked, failed, quarantined }

/// Explicit persistent SQLite outbox state machine (`PENDING -> IN_FLIGHT -> ACKED`).
enum OutboxStatus {
  pending('PENDING'),
  inFlight('IN_FLIGHT'),
  acked('ACKED');

  final String wireValue;
  const OutboxStatus(this.wireValue);

  static OutboxStatus parse(dynamic raw) {
    final s = raw?.toString().trim().toUpperCase() ?? '';
    switch (s) {
      case 'IN_FLIGHT':
      case 'INFLIGHT':
      case 'SERVERPENDING':
        return OutboxStatus.inFlight;
      case 'ACKED':
      case 'SERVERACKED':
        return OutboxStatus.acked;
      default:
        return OutboxStatus.pending;
    }
  }
}

enum SyncOperationOutcome { success, partial, failed, skipped }

enum SyncSourceType { cloud, nearbyPeer, local }

class SyncSourceResult {
  final String name;
  final SyncSourceType type;
  final String status; // 'synced', 'failed', 'offline', 'up_to_date'
  final int changesSent;
  final int changesReceived;
  final String? errorMessage;
  final bool isSuccess;

  const SyncSourceResult({
    required this.name,
    required this.type,
    required this.status,
    this.changesSent = 0,
    this.changesReceived = 0,
    this.errorMessage,
    required this.isSuccess,
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'type': type.name,
    'status': status,
    'changesSent': changesSent,
    'changesReceived': changesReceived,
    'errorMessage': errorMessage,
    'isSuccess': isSuccess,
  };
}

class TripSyncReport {
  final String tripId;
  final DateTime timestamp;
  final List<SyncSourceResult> sources;
  final int totalChangesSent;
  final int totalChangesReceived;
  final int pendingChangesCount;
  final bool isFullySynced;
  final String? errorMessage;
  final SyncOperationOutcome outcome;

  const TripSyncReport({
    required this.tripId,
    required this.timestamp,
    required this.sources,
    required this.totalChangesSent,
    required this.totalChangesReceived,
    required this.pendingChangesCount,
    required this.isFullySynced,
    this.errorMessage,
    this.outcome = SyncOperationOutcome.success,
  });

  Map<String, dynamic> toJson() => {
    'tripId': tripId,
    'timestamp': timestamp.toIso8601String(),
    'sources': sources.map((s) => s.toJson()).toList(),
    'totalChangesSent': totalChangesSent,
    'totalChangesReceived': totalChangesReceived,
    'pendingChangesCount': pendingChangesCount,
    'isFullySynced': isFullySynced,
    'errorMessage': errorMessage,
    'outcome': outcome.name,
  };
}

class SyncMutation {
  final String id;
  final String clientMutationId;
  final String idempotencyKey;
  final String? userId;
  final String payloadChecksum;
  final MutationType type;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
  final int retryCount;
  final DateTime? lastAttemptAt;
  final List<String> dependsOn;
  final SyncState syncState;
  final OutboxStatus outboxStatus;
  final String? originDeviceId;
  final String? lastError;
  final int version;
  final int hopCount;
  final List<String> forwardedBy;
  final SyncOperationOutcome? outcome;

  SyncMutation({
    required this.id,
    String? clientMutationId,
    String? idempotencyKey,
    this.userId,
    String? payloadChecksum,
    required this.type,
    required this.payload,
    required this.createdAt,
    this.retryCount = 0,
    this.lastAttemptAt,
    this.dependsOn = const [],
    this.syncState = SyncState.localPending,
    OutboxStatus? outboxStatus,
    this.originDeviceId,
    this.lastError,
    this.version = 1,
    this.hopCount = 0,
    this.forwardedBy = const [],
    this.outcome,
  }) : clientMutationId = clientMutationId ??
           idempotencyKey ??
           computeClientMutationId(
             tripId: (payload['tripId'] ?? payload['id'])?.toString(),
             entityId: (payload['id'] ??
                     payload['expenseId'] ??
                     payload['settlementId'] ??
                     id)
                 .toString(),
             operationType: type.name,
             logicalTimestampMs: createdAt.millisecondsSinceEpoch,
           ),
       idempotencyKey = idempotencyKey ??
           clientMutationId ??
           id,
       outboxStatus = outboxStatus ??
           (syncState == SyncState.serverAcked
               ? OutboxStatus.acked
               : (syncState == SyncState.serverPending
                   ? OutboxStatus.inFlight
                   : OutboxStatus.pending)),
       payloadChecksum = payloadChecksum ?? computePayloadChecksum(payload);

  /// Generates a deterministic SHA-256 `client_mutation_id` from
  /// `(tripId, entityId, operationType, logicalTimestampMs)`.
  static String computeClientMutationId({
    String? tripId,
    String? entityId,
    required String operationType,
    required int logicalTimestampMs,
  }) {
    final canonical =
        '${tripId ?? ''}|${entityId ?? ''}|$operationType|$logicalTimestampMs';
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  /// Computes a deterministic SHA-256 hash of the canonical JSON representation of [payload].
  static String computePayloadChecksum(Map<String, dynamic> payload) {
    final canonical = _canonicalJson(payload);
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  static String _canonicalJson(dynamic obj) {
    if (obj is Map) {
      final sortedKeys = obj.keys.map((k) => k.toString()).toList()..sort();
      final parts = sortedKeys.map((k) => '"$k":${_canonicalJson(obj[k])}');
      return '{${parts.join(',')}}';
    } else if (obj is List) {
      final parts = obj.map((item) => _canonicalJson(item));
      return '[${parts.join(',')}]';
    } else if (obj is String) {
      return jsonEncode(obj);
    } else if (obj is num || obj is bool) {
      return obj.toString();
    } else if (obj == null) {
      return 'null';
    } else {
      return jsonEncode(obj.toString());
    }
  }

  /// Returns the tripId associated with this mutation, if applicable.
  String? get tripId {
    if (payload.containsKey('tripId') && payload['tripId'] != null) {
      return payload['tripId'] as String;
    }
    if (type == MutationType.createTrip &&
        payload.containsKey('id') &&
        payload['id'] != null) {
      return payload['id'] as String;
    }
    return null;
  }

  /// Returns the entity ID associated with this mutation (e.g. expense ID, debt ID).
  String? get entityId {
    if (payload.containsKey('id') && payload['id'] != null) {
      return payload['id'] as String;
    }
    if (payload.containsKey('expenseId') && payload['expenseId'] != null) {
      return payload['expenseId'] as String;
    }
    if (payload.containsKey('debtId') && payload['debtId'] != null) {
      return payload['debtId'] as String;
    }
    if (payload.containsKey('settlementId') &&
        payload['settlementId'] != null) {
      return payload['settlementId'] as String;
    }
    if (payload.containsKey('momentId') && payload['momentId'] != null) {
      return payload['momentId'] as String;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'clientMutationId': clientMutationId,
    'client_mutation_id': clientMutationId,
    'idempotencyKey': idempotencyKey,
    'userId': userId,
    'payloadChecksum': payloadChecksum,
    'type': type.name,
    'payload': payload,
    'createdAt': createdAt.toIso8601String(),
    'retryCount': retryCount,
    'lastAttemptAt': lastAttemptAt?.toIso8601String(),
    'dependsOn': dependsOn,
    'syncState': syncState.name,
    'outboxStatus': outboxStatus.wireValue,
    'status': outboxStatus.wireValue,
    'originDeviceId': originDeviceId,
    'lastError': lastError,
    'version': version,
    'hopCount': hopCount,
    'forwardedBy': forwardedBy,
    'outcome': outcome?.name,
    if (tripId != null) 'tripId': tripId,
    if (entityId != null) 'entityId': entityId,
  };

  factory SyncMutation.fromJson(Map<String, dynamic> json) {
    final parsedSyncState = SyncState.values.firstWhere(
      (e) => e.name == json['syncState'],
      orElse: () => SyncState.localPending,
    );
    final rawOutbox = json['outboxStatus'] ?? json['status'];
    final parsedOutbox = rawOutbox != null
        ? OutboxStatus.parse(rawOutbox)
        : (parsedSyncState == SyncState.serverAcked
            ? OutboxStatus.acked
            : (parsedSyncState == SyncState.serverPending
                ? OutboxStatus.inFlight
                : OutboxStatus.pending));
    final mutId = json['id'] as String;
    final clientMutId = (json['clientMutationId'] ??
            json['client_mutation_id'] ??
            json['idempotencyKey'] ??
            mutId)
        .toString();
    return SyncMutation(
      id: mutId,
      clientMutationId: clientMutId,
      idempotencyKey: json['idempotencyKey'] as String? ?? clientMutId,
      userId: json['userId'] as String?,
      payloadChecksum: json['payloadChecksum'] as String?,
      type: MutationType.values.firstWhere(
        (e) => e.name == json['type'],
        orElse: () => MutationType.addExpense,
      ),
      payload: json['payload'] is Map
          ? Map<String, dynamic>.from(json['payload'] as Map)
          : {},
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now()
          : DateTime.now(),
      retryCount: json['retryCount'] as int? ?? 0,
      lastAttemptAt: json['lastAttemptAt'] != null
          ? DateTime.tryParse(json['lastAttemptAt'] as String)
          : null,
      dependsOn: json['dependsOn'] is List
          ? (json['dependsOn'] as List).map((e) => e.toString()).toList()
          : const [],
      syncState: parsedSyncState,
      outboxStatus: parsedOutbox,
      originDeviceId: json['originDeviceId'] as String?,
      lastError: json['lastError'] as String?,
      version: json['version'] as int? ?? 1,
      hopCount: json['hopCount'] as int? ?? 0,
      forwardedBy: json['forwardedBy'] is List
          ? (json['forwardedBy'] as List).map((e) => e.toString()).toList()
          : const [],
      outcome: json['outcome'] != null
          ? SyncOperationOutcome.values.firstWhere(
              (e) => e.name == json['outcome'],
              orElse: () => SyncOperationOutcome.success,
            )
          : null,
    );
  }

  SyncMutation copyWith({
    int? retryCount,
    DateTime? lastAttemptAt,
    List<String>? dependsOn,
    SyncState? syncState,
    OutboxStatus? outboxStatus,
    String? clientMutationId,
    String? originDeviceId,
    String? lastError,
    int? version,
    int? hopCount,
    List<String>? forwardedBy,
    SyncOperationOutcome? outcome,
    String? payloadChecksum,
    String? userId,
    Map<String, dynamic>? payload,
  }) => SyncMutation(
    id: id,
    clientMutationId: clientMutationId ?? this.clientMutationId,
    idempotencyKey: idempotencyKey,
    userId: userId ?? this.userId,
    payloadChecksum: payloadChecksum ?? this.payloadChecksum,
    type: type,
    payload: payload ?? this.payload,
    createdAt: createdAt,
    retryCount: retryCount ?? this.retryCount,
    lastAttemptAt: lastAttemptAt ?? this.lastAttemptAt,
    dependsOn: dependsOn ?? this.dependsOn,
    syncState: syncState ?? this.syncState,
    outboxStatus: outboxStatus ?? this.outboxStatus,
    originDeviceId: originDeviceId ?? this.originDeviceId,
    lastError: lastError ?? this.lastError,
    version: version ?? this.version,
    hopCount: hopCount ?? this.hopCount,
    forwardedBy: forwardedBy ?? this.forwardedBy,
    outcome: outcome ?? this.outcome,
  );
}

/// Offline-first synchronization queue service.
/// Enqueues user mutations when offline, manages P2P operation exchanges,
/// and reconciles operations with the server with jittered backoff.
class SyncService {
  final LocalStorageService _storage;
  final SupabaseCloudSync _cloudSync = SupabaseCloudSync();
  SupabaseCloudSync get cloudSync => _cloudSync;
  final Uuid _uuid = const Uuid();
  final Map<String, Completer<void>> _tripLocks = {};
  SyncStatus _currentStatus = SyncStatus.synced;
  final StreamController<SyncStatus> _statusController =
      StreamController<SyncStatus>.broadcast();
  StreamSubscription? _realtimeSubscription;
  Timer? _periodicSyncTimer;
  Timer? _reconnectBackoffTimer;
  Timer? _backOnlineBannerTimer;
  ApiClient? _registeredApiClient;
  ConnectivityService? _connectivityService;
  VoidCallback? _connectivityListener;
  Future<void> Function(ApiClient client)? onDeltaPullRequested;

  bool get isSyncing => _currentStatus == SyncStatus.syncing;

  @visibleForTesting
  void setStatusForTesting(SyncStatus status) {
    _currentStatus = status;
    if (!_statusController.isClosed) {
      _statusController.add(status);
    }
  }
  AppEventBus? _eventBus;
  Future<void> Function()? _nearbyPeerSyncTrigger;

  bool _isSessionExpired = false;
  bool _isAuthPaused = false;
  bool _isRefreshingSession = false;
  bool _requiresManualAuthRecovery = false;
  bool _hasServerError = false;
  bool _outageDialogShownForSession = false;
  bool _hasShownSlowSyncQrTipThisSession = false;
  double? _progressOverrideForTesting;
  DateTime? _rateLimitedUntil;
  AuthService? _authService;
  Future<bool> Function()? _sessionRefresher;
  StreamSubscription<GuestUser>? _authRestoredSub;
  final Expando<bool> _boundCircuitBreakerClients = Expando<bool>(
    'kith_sync_cb_clients',
  );
  String? _lastErrorMessage;
  bool _isNearbyPeerSyncing = false;
  bool _backOnlineNoticeVisible = false;
  bool _wasOfflineInSession = false;
  int _reconnectAttempt = 0;
  final StreamController<bool> _backOnlineController =
      StreamController<bool>.broadcast();
  final StreamController<bool> _nearbySyncController =
      StreamController<bool>.broadcast();
  final StreamController<int> _outboxCountController =
      StreamController<int>.broadcast();
  final StreamController<DateTime?> _lastSyncController =
      StreamController<DateTime?>.broadcast();
  final StreamController<int> _syncProgressController =
      StreamController<int>.broadcast();
  int _syncProgressPercent = 0;

  Stream<int> get syncProgressStream => _syncProgressController.stream;

  void _reportSyncProgress(double fraction) {
    final nextPct = (fraction.clamp(0.0, 1.0) * 100).round();
    if (nextPct == _syncProgressPercent) return;
    _syncProgressPercent = nextPct;
    if (!_syncProgressController.isClosed) {
      _syncProgressController.add(nextPct);
    }
  }

  static const List<int> _reconnectBackoffMs = [500, 1000, 2000, 5000];

  @visibleForTesting
  List<int> get reconnectBackoffDelaysMs => _reconnectBackoffMs;
  @visibleForTesting
  int get reconnectAttemptCount => _reconnectAttempt;
  Duration? get nextReconnectBackoffDelay {
    if (_reconnectBackoffTimer == null || !_reconnectBackoffTimer!.isActive) {
      return null;
    }
    final idx = _reconnectAttempt > 0
        ? min(_reconnectAttempt - 1, _reconnectBackoffMs.length - 1)
        : 0;
    return Duration(milliseconds: _reconnectBackoffMs[idx]);
  }

  bool get isSessionExpired => _isSessionExpired;
  bool get isAuthPaused => _isAuthPaused;
  bool get requiresManualAuthRecovery =>
      _requiresManualAuthRecovery || (_authService?.requiresManualAuthRecovery ?? false);
  DateTime? get rateLimitedUntil => _rateLimitedUntil;
  bool get isRateLimited {
    final until = _rateLimitedUntil;
    final localLimited = until != null && DateTime.now().isBefore(until);
    if (!localLimited && until != null) {
      _rateLimitedUntil = null;
    }
    final apiLimited = _registeredApiClient?.isRateLimited ?? false;
    return localLimited || apiLimited;
  }

  bool get isSyncPaused => _isAuthPaused || isRateLimited;
  String? get lastErrorMessage => _lastErrorMessage;
  bool get isNearbyPeerSyncing => _isNearbyPeerSyncing;
  bool get isBackOnlineNoticeVisible => _backOnlineNoticeVisible;
  Stream<bool> get backOnlineNoticeStream => _backOnlineController.stream;
  Stream<bool> get nearbyPeerSyncStream => _nearbySyncController.stream;
  Stream<int> get outboxCountStream => _outboxCountController.stream;
  DateTime? get lastSyncedAt => _storage.getLastSyncTime();
  Stream<DateTime?> get lastSyncedAtStream => _lastSyncController.stream;

  Future<void> _recordLastSyncSuccess() async {
    final now = DateTime.now();
    await _storage.saveLastSyncTime(now);
    if (!_lastSyncController.isClosed) {
      _lastSyncController.add(now);
    }
  }

  void _notifyOutboxChanged() {
    if (!_outboxCountController.isClosed) {
      _outboxCountController.add(pendingCount);
    }
  }

  SyncService(this._storage) {
    _storage.addOnClearDataListener(() {
      // Preserve session/error status if unsynced outbox items remain waiting for restore
      if (getPendingMutations(includeQuarantined: true).isEmpty) {
        _isAuthPaused = false;
        _isSessionExpired = false;
        _requiresManualAuthRecovery = false;
        _lastErrorMessage = null;
        _setStatus(SyncStatus.synced);
      }
    });
    _recoverInterruptedInFlightMutations();
  }

  static const Set<String> _staleAuthPayloadKeys = {
    'token',
    'anonymousToken',
    'anonymous_token',
    'authToken',
    'auth_token',
    'authorization',
    'bearerToken',
  };

  /// Removes any cached auth/session token keys from an outbox payload so
  /// network requests always send the dynamic current `Authorization` header.
  static Map<String, dynamic> stripStaleAuthFields(Map<String, dynamic> raw) {
    final cleaned = Map<String, dynamic>.from(raw);
    for (final key in _staleAuthPayloadKeys) {
      cleaned.remove(key);
    }
    return cleaned;
  }

  /// Decodes JWT `exp` locally (when [token] is a 3-part JWT) to detect
  /// already-expired session tokens before dispatching outbox mutations.
  static bool isJwtTokenExpired(String? token, {DateTime? now}) {
    if (token == null) return false;
    final trimmed = token.trim();
    final parts = trimmed.split('.');
    if (parts.length != 3) return false;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final jsonStr = utf8.decode(base64Url.decode(normalized));
      final payload = jsonDecode(jsonStr);
      if (payload is Map && payload['exp'] is num) {
        final expSec = (payload['exp'] as num).toInt();
        final nowSec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
        return expSec <= nowSec + 5;
      }
    } catch (_) {}
    return false;
  }

  /// Recovers any stale `IN_FLIGHT` outbox rows back to `PENDING` on startup.
  void _recoverInterruptedInFlightMutations() {
    try {
      final queue = getAllMutations();
      bool changed = false;
      for (int i = 0; i < queue.length; i++) {
        if (queue[i].outboxStatus == OutboxStatus.inFlight) {
          queue[i] = queue[i].copyWith(
            outboxStatus: OutboxStatus.pending,
            syncState: SyncState.localPending,
          );
          changed = true;
        }
      }
      if (changed) {
        unawaited(_storage.saveMutationQueue(queue.map((m) => m.toJson()).toList()));
      }
    } catch (_) {}
  }

  /// Registers [ApiClient] and [ConnectivityService] for autonomous Trigger 2
  /// (instant connectivity restore + `/health` reachability probe + exponential backoff).
  void attachConnectivityService(
    ConnectivityService connectivity, {
    ApiClient? apiClient,
  }) {
    if (apiClient != null) {
      _registeredApiClient = apiClient;
    }
    if (_connectivityListener != null && _connectivityService != null) {
      _connectivityService!.removeListener(_connectivityListener!);
    }
    _connectivityService = connectivity;
    bool wasOnline = connectivity.isOnline;
    if (!wasOnline) {
      _wasOfflineInSession = true;
      _setStatus(SyncStatus.offline);
    }
    _connectivityListener = () {
      final nowOnline = connectivity.isOnline;
      if (nowOnline && !wasOnline) {
        handleConnectivityChange(true);
      } else if (!nowOnline && wasOnline) {
        handleConnectivityChange(false);
      }
      wasOnline = nowOnline;
    };
    connectivity.addListener(_connectivityListener!);
  }

  void attachEventBus(AppEventBus eventBus) {
    _eventBus = eventBus;
  }

  /// Registers a silent session refresher callback (e.g. `AuthService.refreshSession`).
  void attachSessionRefresher(Future<bool> Function()? refresher) {
    _sessionRefresher = refresher;
  }

  /// Attaches [AuthService] so `401` errors attempt one silent token refresh first
  /// and explicit user sign-in automatically clears [isAuthPaused] and flushes.
  void _bindApiClientCircuitBreaker(ApiClient client) {
    if (_boundCircuitBreakerClients[client] == true) return;
    _boundCircuitBreakerClients[client] = true;

    final prevUnauth = client.onUnauthorizedDetected;
    client.onUnauthorizedDetected = () {
      pauseForAuth();
      prevUnauth?.call();
    };

    final prevRateLimited = client.onRateLimited;
    client.onRateLimited = (Duration retryAfter) {
      pauseForRateLimit(retryAfter);
      prevRateLimited?.call(retryAfter);
    };

    final prevRefreshSucceeded = client.onRefreshSucceeded;
    client.onRefreshSucceeded = () {
      resumeAfterRefresh();
      prevRefreshSucceeded?.call();
    };
  }

  /// Immediately halts background outbox and polling retries on `401`
  /// without emitting a transient status banner flicker.
  void pauseForAuth() {
    _isAuthPaused = true;
    _reconnectBackoffTimer?.cancel();
    _reconnectBackoffTimer = null;
    _reconnectAttempt = 0;
  }

  /// Immediately halts all background sync retries for the server's `Retry-After` window.
  void pauseForRateLimit(Duration retryAfter, {String? message}) {
    final seconds = retryAfter.inSeconds < 1 ? 1 : retryAfter.inSeconds;
    final candidateUntil = DateTime.now().add(Duration(seconds: seconds));
    if (_rateLimitedUntil == null || candidateUntil.isAfter(_rateLimitedUntil!)) {
      _rateLimitedUntil = candidateUntil;
    }
    _isAuthPaused = true;
    _reconnectBackoffTimer?.cancel();
    _reconnectBackoffTimer = null;
    _reconnectAttempt = 0;
    _lastErrorMessage =
        message ?? 'Rate limited. Retrying after $seconds seconds.';
    _setStatus(SyncStatus.error);
  }

  /// Clears in-flight auth pause once silent token renewal succeeds (unless rate-limited).
  void resumeAfterRefresh() {
    if (isRateLimited) return;
    _isAuthPaused = false;
    _isSessionExpired = false;
    _requiresManualAuthRecovery = false;
    _lastErrorMessage = null;
  }

  void attachAuthService(
    AuthService authService, {
    ApiClient? apiClient,
  }) {
    _authService = authService;
    final targetClient = apiClient ?? authService.apiClient;
    _registeredApiClient = targetClient;
    _bindApiClientCircuitBreaker(targetClient);
    _sessionRefresher = () => authService.refreshSession();
    _authRestoredSub?.cancel();
    _authRestoredSub = authService.sessionRestoredStream.listen((user) {
      if (_isRefreshingSession) return;
      final client = _registeredApiClient ?? authService.apiClient;
      if (user.anonymousToken.isNotEmpty) {
        client.setAuthToken(user.anonymousToken);
      }
      unawaited(onSessionRestored(client));
    });
  }

  /// Clears terminal `401` pause state after user re-authentication and flushes
  /// pending and retryable failed/quarantined mutations once.
  Future<void> onSessionRestored([ApiClient? apiClient]) async {
    final client = apiClient ?? _registeredApiClient;
    if (client != null && client.isRateLimited) {
      return;
    }
    _rateLimitedUntil = null;
    _isAuthPaused = false;
    _isSessionExpired = false;
    _requiresManualAuthRecovery = false;
    _lastErrorMessage = null;
    _reconnectAttempt = 0;

    if (client == null || _isRefreshingSession || _tripLocks.containsKey('__outbox_queue__')) {
      return;
    }

    if (getPendingMutations(includeQuarantined: true).isNotEmpty) {
      await flushQueue(client, force: true, retryQuarantined: true);
    } else {
      _setStatus(SyncStatus.synced);
      await _recordLastSyncSuccess();
    }
  }

  /// Registers Trigger 3 callback executed silently whenever nearby BLE/LAN peers
  /// with matching trip tokens are detected while offline.
  void attachNearbyPeerSyncTrigger(Future<void> Function() trigger) {
    _nearbyPeerSyncTrigger = trigger;
  }

  void setNearbyPeerSyncing(bool syncing) {
    if (_isNearbyPeerSyncing != syncing) {
      _isNearbyPeerSyncing = syncing;
      if (!_nearbySyncController.isClosed) {
        _nearbySyncController.add(syncing);
      }
      if (!_statusController.isClosed) {
        _statusController.add(_currentStatus);
      }
    }
  }

  /// Trigger 3 entry point: invokes silent P2P handshake when nearby peer detected.
  Future<void> onNearbyPeerDiscovered() async {
    if (_nearbyPeerSyncTrigger != null) {
      try {
        setNearbyPeerSyncing(true);
        await _nearbyPeerSyncTrigger!();
      } finally {
        setNearbyPeerSyncing(false);
      }
    }
  }

  /// Trigger 3 cloud-handoff hook: invoked after a P2P exchange stores
  /// `needs_cloud_upload = true` records and relays pending mutations.
  /// If cloud `/health` is reachable, drains the outbox atomically under mutex.
  Future<void> onP2PSyncCompleted({
    ApiClient? apiClient,
    String? tripId,
  }) async {
    final client = apiClient ?? _registeredApiClient;
    if (client == null) return;
    _registeredApiClient = client;
    if (_isAuthPaused) return;

    final hasPendingWork = _storage.hasEntitiesNeedingCloudUpload(tripId: tripId) ||
        getPendingMutations(includeQuarantined: true).isNotEmpty;
    if (!hasPendingWork) return;

    try {
      final reachable = await client.checkServerReachability(
        timeout: const Duration(seconds: 2),
      );
      if (reachable) {
        _connectivityService?.reportConnectivity(true);
        await flushQueue(client, force: true, retryQuarantined: true);
      }
    } catch (_) {}
  }

  bool get hasServerError => _hasServerError;
  bool get hasShownSlowSyncQrTipThisSession => _hasShownSlowSyncQrTipThisSession;
  bool get shouldShowOutageDialogOnce =>
      healthState == SyncHealthState.serverError && !_outageDialogShownForSession;

  int get syncProgressPercent {
    if (_progressOverrideForTesting != null) {
      return (_progressOverrideForTesting!.clamp(0.0, 1.0) * 100).round();
    }
    if (!isSyncing) return 100;
    return _syncProgressPercent > 0 ? _syncProgressPercent : 12;
  }

  void markSlowSyncQrTipShown() {
    _hasShownSlowSyncQrTipThisSession = true;
  }

  @visibleForTesting
  void resetSlowSyncQrTipForTesting() {
    _hasShownSlowSyncQrTipThisSession = false;
  }

  @visibleForTesting
  void setProgressForTesting(double? value) {
    _progressOverrideForTesting = value;
  }

  SyncHealthState get healthState {
    if (_connectivityService != null && !_connectivityService!.isOnline) {
      return SyncHealthState.deviceOffline;
    }
    if (currentStatus == SyncStatus.offline) {
      return SyncHealthState.deviceOffline;
    }
    if (_hasServerError || currentStatus == SyncStatus.error || isRateLimited) {
      return SyncHealthState.serverError;
    }
    return SyncHealthState.healthy;
  }

  void markOutageDialogShown() {
    _outageDialogShownForSession = true;
  }

  void reportServerOutage({String? message, int? statusCode}) {
    _hasServerError = true;
    _lastErrorMessage = message ??
        'Looking like some error at our end • Your expenses are saved locally';
    _setStatus(SyncStatus.error);
  }

  void clearServerOutage() {
    if (!_hasServerError && !_outageDialogShownForSession) return;
    _hasServerError = false;
    _outageDialogShownForSession = false;
    if (currentStatus == SyncStatus.error) {
      _setStatus(SyncStatus.synced);
    }
  }

  /// Triggers an immediate priority foreground sync (wake backend, renew session
  /// if needed, flush outbox, and pull full trip deltas).
  Future<void> triggerPriorityForegroundSync({ApiClient? apiClient}) =>
      onAppResumed(apiClient: apiClient);

  final Map<String, Timer> _postWriteTimers = <String, Timer>{};
  final Map<String, Completer<void>> _postWriteCompleters =
      <String, Completer<void>>{};
  Duration postWriteCoalesceWindow = const Duration(seconds: 3);

  @visibleForTesting
  void setPostWriteCoalesceWindowForTesting(Duration window) {
    postWriteCoalesceWindow = window;
  }

  /// Coalesced non-blocking post-write sync (`3s` trailing window + per-trip
  /// async mutex): pushes queued `mutation_outbox` items and pulls the latest
  /// trip delta for [tripId]. Fails silently when offline or rate-limited.
  Future<void> syncTripAfterWrite(
    String tripId, {
    ApiClient? apiClient,
    Future<void> Function(String tripId)? onPullTripDelta,
  }) {
    if (tripId.isEmpty) return Future<void>.value();
    _postWriteTimers[tripId]?.cancel();
    final completer =
        _postWriteCompleters.putIfAbsent(tripId, () => Completer<void>());

    _postWriteTimers[tripId] = Timer(postWriteCoalesceWindow, () async {
      _postWriteTimers.remove(tripId);
      final activeCompleter = _postWriteCompleters.remove(tripId);
      try {
        await runWithTripLock<void>('post_write_$tripId', () async {
          final client = apiClient ?? _registeredApiClient;
          final isDeviceOffline =
              (_connectivityService != null && !_connectivityService!.isOnline) ||
                  _currentStatus == SyncStatus.offline;
          if (client == null ||
              isDeviceOffline ||
              isSyncPaused ||
              client.isRateLimited) {
            return;
          }
          try {
            await flushQueue(client, force: true);
            if (onPullTripDelta != null) {
              await onPullTripDelta(tripId);
            } else if (onDeltaPullRequested != null) {
              await onDeltaPullRequested!(client);
            }
            await _recordLastSyncSuccess();
          } catch (_) {
            // Silent failure: expense remains safely queued in mutation_outbox.
          }
        });
      } finally {
        if (activeCompleter != null && !activeCompleter.isCompleted) {
          activeCompleter.complete();
        }
      }
    });

    return completer.future;
  }

  /// Forces an immediate sync for [tripId] (wakes backend, flushes outbox, and pulls deltas).
  Future<void> forceSyncTrip(String tripId, {ApiClient? apiClient}) async {
    final client = apiClient ?? _registeredApiClient;
    _reportSyncProgress(0.15);
    _setStatus(SyncStatus.syncing);
    _connectivityService?.setBackendWaking(true);
    try {
      if (client != null) {
        final awake = await client.wakeUpBackendInBackground(
          maxDuration: const Duration(seconds: 35),
          onBackendWakingChanged: _connectivityService?.setBackendWaking,
        );
        if (!awake) {
          reportServerOutage();
          return;
        }
        _reportSyncProgress(0.42);
        if (getPendingMutations(includeQuarantined: true).isNotEmpty &&
            !isSyncPaused) {
          await flushQueue(client, force: true, retryQuarantined: true);
        }
        _reportSyncProgress(0.75);
        await onDeltaPullRequested?.call(client);
      }
      _reportSyncProgress(1.0);
      clearServerOutage();
      if (currentStatus == SyncStatus.syncing) {
        _setStatus(SyncStatus.synced);
      }
    } finally {
      _connectivityService?.setBackendWaking(false);
    }
  }

  bool _resumeSyncInFlight = false;
  bool _manualAndMidnightSyncOnly = true;

  bool get manualAndMidnightSyncOnly => _manualAndMidnightSyncOnly;

  @visibleForTesting
  void setManualAndMidnightSyncOnlyForTesting(bool value) {
    _manualAndMidnightSyncOnly = value;
  }

  /// Runs a catch-up midnight batch sync only if today's 12:00 AM sync was missed
  /// (e.g., device was asleep at 00:00) and queued mutations exist.
  Future<bool> runCatchUpMidnightSyncIfMissed({ApiClient? apiClient}) async {
    final client = apiClient ?? _registeredApiClient;
    if (client == null || isSyncPaused || client.isRateLimited) return false;
    if (!BackgroundSyncWorker.hasMissedMidnightSyncToday(_storage)) {
      return false;
    }
    await _runOnAppResumed(apiClient: client);
    return true;
  }

  /// Trigger 4 entry point: invoked when the app returns to the foreground (`AppLifecycleState.resumed`).
  Future<void> onAppResumed({ApiClient? apiClient}) async {
    if (_manualAndMidnightSyncOnly) {
      await runCatchUpMidnightSyncIfMissed(apiClient: apiClient);
      return;
    }
    if (_resumeSyncInFlight) return;
    _resumeSyncInFlight = true;
    try {
      await _runOnAppResumed(apiClient: apiClient);
    } finally {
      _resumeSyncInFlight = false;
    }
  }

  Future<void> _runOnAppResumed({ApiClient? apiClient}) async {
    final client = apiClient ?? _registeredApiClient;
    if (client == null) return;
    _registeredApiClient = client;
    _bindApiClientCircuitBreaker(client);
    if (isRateLimited || client.isRateLimited) {
      _isAuthPaused = true;
      _reconnectBackoffTimer?.cancel();
      _reconnectBackoffTimer = null;
      return;
    }
    if (_isAuthPaused) {
      if (_isSessionExpired) {
        return;
      }
      // Attempt silent recovery on resume only if session wasn't marked expired,
      // and only resume when a genuinely different/new token is obtained.
      bool recovered = false;
      final previousToken = client.authToken;
      if (_authService != null) {
        try {
          final validUser = await _authService!.ensureValidSession();
          if (validUser != null &&
              validUser.anonymousToken.isNotEmpty &&
              validUser.anonymousToken != previousToken) {
            client.setAuthToken(validUser.anonymousToken);
            recovered = true;
          }
        } catch (_) {}
      } else if (_sessionRefresher != null) {
        try {
          recovered = await _sessionRefresher!();
        } catch (_) {}
      }
      if (!recovered) return;
      _isAuthPaused = false;
      _isSessionExpired = false;
      _lastErrorMessage = null;
    }
    try {
      final hasInternet = _connectivityService != null
          ? await _connectivityService!.refreshConnectivity(forceProbe: true)
          : await client.checkServerReachability();
      if (hasInternet) {
        _connectivityService?.reportConnectivity(true);
        handleConnectivityChange(true);
        _connectivityService?.setBackendWaking(true);
        _reportSyncProgress(0.12);
        _setStatus(SyncStatus.syncing);
        try {
          await client.wakeUpBackendInBackground(
            maxDuration: const Duration(seconds: 40),
            onBackendWakingChanged: _connectivityService?.setBackendWaking,
          );
          _reportSyncProgress(0.40);
          if (getPendingMutations(includeQuarantined: true).isNotEmpty &&
              !isSyncPaused) {
            await flushQueue(
              client,
              force: true,
              retryQuarantined: true,
            );
          }
          _reportSyncProgress(0.76);
          await onDeltaPullRequested?.call(client);
          _reportSyncProgress(1.0);
          if (currentStatus == SyncStatus.syncing) {
            _setStatus(SyncStatus.synced);
          }
        } finally {
          _connectivityService?.setBackendWaking(false);
        }
      } else {
        handleConnectivityChange(false);
        await onNearbyPeerDiscovered();
      }
    } catch (_) {}
  }

  void _showBackOnlineSyncedToast() {
    _backOnlineBannerTimer?.cancel();
    _statusDebounceTimer?.cancel();
    for (final timer in _postWriteTimers.values) {
      timer.cancel();
    }
    _postWriteTimers.clear();
    for (final completer in _postWriteCompleters.values) {
      if (!completer.isCompleted) completer.complete();
    }
    _postWriteCompleters.clear();
    _backOnlineNoticeVisible = true;
    if (!_backOnlineController.isClosed) {
      _backOnlineController.add(true);
    }
    _backOnlineBannerTimer = Timer(const Duration(milliseconds: 2500), () {
      _backOnlineNoticeVisible = false;
      _wasOfflineInSession = false;
      if (!_backOnlineController.isClosed) {
        _backOnlineController.add(false);
      }
    });
  }

  void _scheduleReconnectFlushWithBackoff([ApiClient? apiClient]) {
    final client = apiClient ?? _registeredApiClient;
    if (client == null || isSyncPaused || client.isRateLimited) return;
    _reconnectBackoffTimer?.cancel();
    final idx = _reconnectAttempt < _reconnectBackoffMs.length
        ? _reconnectAttempt
        : _reconnectBackoffMs.length - 1;
    final delayMs = _reconnectBackoffMs[idx];
    _reconnectAttempt++;
    _reconnectBackoffTimer = Timer(Duration(milliseconds: delayMs), () async {
      if (isSyncPaused ||
          client.isRateLimited ||
          getPendingMutations(includeQuarantined: true).isEmpty) {
        return;
      }
      try {
        final reachable = await client.checkServerReachability(
          timeout: const Duration(seconds: 2),
        );
        if (isSyncPaused || client.isRateLimited) return;
        if (reachable) {
          await flushQueue(client, force: true, retryQuarantined: true);
        } else {
          _scheduleReconnectFlushWithBackoff(client);
        }
      } catch (_) {
        _scheduleReconnectFlushWithBackoff(client);
      }
    });
  }

  Future<void> _verifyHealthAndFlushOnReconnect(ApiClient client) async {
    if (isSyncPaused || client.isRateLimited) return;
    try {
      final reachable = await client.checkServerReachability(
        timeout: const Duration(seconds: 2),
      );
      if (isSyncPaused || client.isRateLimited) return;
      if (reachable) {
        _connectivityService?.reportConnectivity(true);
        await flushQueue(client, force: true, retryQuarantined: true);
      } else {
        _scheduleReconnectFlushWithBackoff(client);
      }
    } catch (_) {
      _scheduleReconnectFlushWithBackoff(client);
    }
  }

  /// Starts continuous periodic background synchronization to ensure offline
  /// mutations and pending deltas are automatically pushed to the cloud in the background.
  void startPeriodicSync(
    ApiClient apiClient, {
    Duration interval = const Duration(seconds: 15),
  }) {
    _registeredApiClient = apiClient;
    _bindApiClientCircuitBreaker(apiClient);
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = Timer.periodic(interval, (_) {
      if (!isSyncPaused &&
          !apiClient.isRateLimited &&
          !isProcessing &&
          getPendingMutations(includeQuarantined: false).isNotEmpty) {
        unawaited(flushQueue(_registeredApiClient!));
      }
    });
  }

  void stopPeriodicSync() {
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = null;
    _reconnectBackoffTimer?.cancel();
    _reconnectBackoffTimer = null;
  }

  bool get isProcessing => _tripLocks.isNotEmpty;

  /// Coordinates per-trip synchronization mutexes.
  /// Guarantees that mutations and synchronizations on the same trip are serialized,
  /// while distinct trips synchronize in parallel without lock contention.
  Future<T> runWithTripLock<T>(
    String tripId,
    Future<T> Function() action,
  ) async {
    while (_tripLocks.containsKey(tripId)) {
      await _tripLocks[tripId]!.future;
    }
    final completer = Completer<void>();
    _tripLocks[tripId] = completer;
    try {
      return await action();
    } finally {
      _tripLocks.remove(tripId);
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  int get pendingCount => getPendingMutations(includeQuarantined: false).length;
  int get pendingMutationCount => pendingCount;
  int get quarantinedCount => getQuarantinedMutations().length;
  List<SyncMutation> getQueue() => getPendingMutations(includeQuarantined: false);
  SyncStatus get currentStatus => _currentStatus;
  Stream<SyncStatus> get statusStream => _statusController.stream;

  Timer? _statusDebounceTimer;

  void _setStatus(SyncStatus status) {
    if (_currentStatus == status) return;
    _currentStatus = status;
    _statusDebounceTimer?.cancel();
    _statusDebounceTimer = Timer(const Duration(milliseconds: 300), () {
      if (!_statusController.isClosed) {
        _statusController.add(_currentStatus);
      }
    });
  }

  /// Returns all mutations in the local storage outbox table (including quarantined).
  List<SyncMutation> getAllMutations({String? userId}) {
    final raw = _storage.getMutationQueue(userId: userId);
    return raw.map((json) => SyncMutation.fromJson(json)).toList();
  }

  /// Returns actionable pending mutations. By default, quarantined and already-ACKED
  /// mutations are excluded to prevent duplicate replays and UI lockups.
  List<SyncMutation> getPendingMutations({String? userId, bool includeQuarantined = false}) {
    final all = getAllMutations(userId: userId)
        .where((m) => m.outboxStatus != OutboxStatus.acked && m.syncState != SyncState.serverAcked)
        .toList();
    if (includeQuarantined) return all;
    return all.where((m) => m.syncState != SyncState.quarantined).toList();
  }

  /// Returns mutations that were quarantined due to unresolvable validation errors or exceeded retries.
  List<SyncMutation> getQuarantinedMutations({String? userId}) {
    return getAllMutations(userId: userId)
        .where((m) => m.syncState == SyncState.quarantined)
        .toList();
  }

  Future<void> clearQueue() async {
    await _storage.clearMutationQueue();
    _isAuthPaused = false;
    _isSessionExpired = false;
    _lastErrorMessage = null;
    _setStatus(SyncStatus.synced);
    _notifyOutboxChanged();
  }

  /// Clears only quarantined mutations from the outbox after user review.
  Future<void> clearQuarantinedMutations() async {
    final queue = getAllMutations();
    queue.removeWhere((m) => m.syncState == SyncState.quarantined);
    await _storage.saveMutationQueue(queue.map((m) => m.toJson()).toList());
    _notifyOutboxChanged();
    final remaining = queue.where((m) => m.syncState != SyncState.quarantined);
    if (remaining.isEmpty) {
      _lastErrorMessage = null;
      _setStatus(SyncStatus.synced);
    }
  }

  /// Purges all pending and quarantined mutations from local storage outbox.
  Future<void> clearAllPendingMutations() async {
    await clearQueue();
    _lastErrorMessage = null;
    _setStatus(SyncStatus.synced);
  }

  /// Resets quarantined mutations back to localPending for user-directed retry.
  Future<void> retryQuarantinedMutations(ApiClient apiClient) async {
    final queue = getAllMutations();
    bool updated = false;
    for (int i = 0; i < queue.length; i++) {
      if (queue[i].syncState == SyncState.quarantined) {
        queue[i] = queue[i].copyWith(
          syncState: SyncState.localPending,
          retryCount: 0,
          lastError: null,
          lastAttemptAt: null,
        );
        updated = true;
      }
    }
    if (updated) {
      await _storage.saveMutationQueue(queue.map((m) => m.toJson()).toList());
      _setStatus(SyncStatus.pending);
      await flushQueue(apiClient, force: true);
    }
  }

  /// Returns all pending mutations for a specific trip, excluding permanently quarantined operations.
  List<SyncMutation> getPendingMutationsForTrip(String tripId) {
    return getPendingMutations(includeQuarantined: false)
        .where((m) => m.tripId == tripId)
        .toList();
  }

  /// Returns the number of pending mutations for a specific trip.
  int getPendingCountForTrip(String tripId) {
    return getPendingMutationsForTrip(tripId).length;
  }

  /// Returns true if there are pending un-synced operations for a trip.
  bool hasPendingMutationsForTrip(String tripId) {
    return getPendingCountForTrip(tripId) > 0;
  }

  /// Returns true if the specific expense has pending un-synced operations in the outbox.
  bool isExpensePendingSync(String expenseId, {String? tripId}) {
    final mutations = tripId != null ? getPendingMutationsForTrip(tripId) : getPendingMutations();
    return mutations.any((m) {
      final entityId = (m.payload['id'] ?? m.payload['expenseId'])?.toString();
      return entityId == expenseId &&
          (m.type == MutationType.addExpense ||
           m.type == MutationType.updateExpense ||
           m.type == MutationType.deleteExpense ||
           m.type == MutationType.recordExpensePartialPayment);
    });
  }

  /// Returns true if the specific settlement has pending un-synced operations in the outbox.
  bool isSettlementPendingSync(String settlementId, {String? tripId}) {
    final mutations = tripId != null ? getPendingMutationsForTrip(tripId) : getPendingMutations();
    return mutations.any((m) {
      final entityId = (m.payload['id'] ?? m.payload['settlementId'])?.toString();
      return entityId == settlementId &&
          (m.type == MutationType.recordTripSettlement ||
           m.type == MutationType.confirmTripSettlement ||
           m.type == MutationType.disputeTripSettlement ||
           m.type == MutationType.submitSettlementProof);
    });
  }

  /// Reactively responds to network connectivity status changes detected by ApiClient or NetworkMonitor.
  void handleConnectivityChange(bool isOnline) {
    if (isSyncPaused) {
      _reconnectBackoffTimer?.cancel();
      _reconnectBackoffTimer = null;
      _reconnectAttempt = 0;
      if (!isOnline) {
        _wasOfflineInSession = true;
      } else if (getPendingMutations(includeQuarantined: false).isNotEmpty) {
        if (!isRateLimited) {
          _isSessionExpired = true;
          _lastErrorMessage ??=
              'Your session has expired. Sign in again to synchronize your changes.';
        }
        _setStatus(SyncStatus.error);
      }
      return;
    }

    if (!isOnline) {
      _wasOfflineInSession = true;
      _reconnectAttempt = 0;
      _reconnectBackoffTimer?.cancel();
      if (_currentStatus != SyncStatus.offline) {
        _setStatus(SyncStatus.offline);
      }
    } else {
      if (_currentStatus == SyncStatus.syncing ||
          _tripLocks.containsKey('__outbox_queue__')) {
        return;
      }
      final wasOffline = _currentStatus == SyncStatus.offline ||
          _currentStatus == SyncStatus.reconnecting ||
          _wasOfflineInSession;
      if (wasOffline) {
        final pending = getPendingMutations(includeQuarantined: true);
        if (pending.isNotEmpty) {
          _setStatus(SyncStatus.pending);
          if (!_manualAndMidnightSyncOnly) {
            if (_registeredApiClient != null) {
              // Immediate Trigger 2 (/health probe + flush) with exponential backoff (500ms -> 1s -> 2s -> 5s)
              unawaited(_verifyHealthAndFlushOnReconnect(_registeredApiClient!));
            } else {
              _scheduleReconnectFlushWithBackoff();
            }
          }
        } else {
          _setStatus(SyncStatus.synced);
          if (_wasOfflineInSession) {
            _wasOfflineInSession = false;
          }
        }
      }
    }
  }

  Future<SyncMutation> enqueueMutation(
    MutationType type,
    Map<String, dynamic> payload, {
    String? idempotencyKey,
    String? clientMutationId,
    String? userId,
    List<String>? dependsOn,
    ApiClient? backgroundApiClient,
  }) async {
    final mutationId = _uuid.v4();
    final now = DateTime.now();
    final effectiveUserId = userId ??
        _storage.getSavedUser()?['id'] as String? ??
        _storage.getSavedUser()?['accountId'] as String?;

    final targetTripId = (payload['tripId'] ?? (type == MutationType.createTrip ? payload['id'] : null))?.toString();
    final targetEntityId = (payload['id'] ??
            payload['expenseId'] ??
            payload['settlementId'] ??
            payload['debtId'] ??
            mutationId)
        .toString();

    final resolvedClientMutationId = clientMutationId ??
        payload['clientMutationId']?.toString() ??
        payload['client_mutation_id']?.toString() ??
        SyncMutation.computeClientMutationId(
          tripId: targetTripId,
          entityId: targetEntityId,
          operationType: type.name,
          logicalTimestampMs: now.millisecondsSinceEpoch,
        );

    final enrichedPayload = stripStaleAuthFields(payload)
      ..putIfAbsent('clientMutationId', () => resolvedClientMutationId)
      ..putIfAbsent('client_mutation_id', () => resolvedClientMutationId);

    // State-Machine Safety: NEVER re-enqueue a client_mutation_id that is already ACKED.
    if (_storage.isClientMutationProcessed(resolvedClientMutationId)) {
      return SyncMutation(
        id: mutationId,
        clientMutationId: resolvedClientMutationId,
        idempotencyKey: resolvedClientMutationId,
        userId: effectiveUserId,
        type: type,
        payload: enrichedPayload,
        createdAt: now,
        syncState: SyncState.serverAcked,
        outboxStatus: OutboxStatus.acked,
        originDeviceId: _storage.getDeviceId(),
      );
    }

    final queuedOrExisting = await runWithTripLock<SyncMutation>('__outbox_queue__', () async {
      final queue = getAllMutations();

      // Prevent queueing an identical pending client_mutation_id twice for the same operation type
      final existingIdx = queue.indexWhere((m) =>
          m.clientMutationId == resolvedClientMutationId &&
          m.type == type &&
          m.outboxStatus != OutboxStatus.acked);
      if (existingIdx != -1) {
        return queue[existingIdx];
      }

      final resolvedDependsOn = Set<String>.from(dependsOn ?? const []);

      // Automatic Causal Dependency Resolution:
      // Preserves causal ordering so child operations never sync before parent entities
      if (targetTripId != null && targetTripId.isNotEmpty) {
        if (type != MutationType.createTrip) {
          // Any mutation on a trip depends on its initial trip creation mutation if still pending
          for (final pending in queue) {
            if (pending.type == MutationType.createTrip &&
                (pending.payload['id'] == targetTripId || pending.idempotencyKey == targetTripId)) {
              resolvedDependsOn.add(pending.id);
            }
          }
        }

        // Sequential expense operations: update and delete depend on earlier mutations for the same expense
        final expenseId = (payload['id'] ?? payload['expenseId'])?.toString();
        if (expenseId != null && expenseId.isNotEmpty &&
            (type == MutationType.updateExpense || type == MutationType.deleteExpense)) {
          for (final pending in queue) {
            if ((pending.type == MutationType.addExpense || pending.type == MutationType.updateExpense) &&
                (pending.payload['id'] == expenseId || pending.idempotencyKey == expenseId)) {
              resolvedDependsOn.add(pending.id);
            }
          }
        }

        // Member additions before expense creation: if adding an expense, depend on any pending member additions for this trip
        if (type == MutationType.addExpense) {
          for (final pending in queue) {
            if (pending.tripId == targetTripId && pending.type == MutationType.addMember) {
              resolvedDependsOn.add(pending.id);
            }
          }
        }

        // Trip completion or member removal depends on preceding pending mutations for this trip
        if (type == MutationType.updateTripLifecycle || type == MutationType.removeMember) {
          for (final pending in queue) {
            if (pending.tripId == targetTripId && pending.id != mutationId) {
              resolvedDependsOn.add(pending.id);
            }
          }
        }
      }

      final created = SyncMutation(
        id: mutationId,
        clientMutationId: resolvedClientMutationId,
        idempotencyKey: idempotencyKey ?? resolvedClientMutationId,
        userId: effectiveUserId,
        type: type,
        payload: enrichedPayload,
        createdAt: now,
        dependsOn: resolvedDependsOn.toList(),
        syncState: SyncState.localPending,
        outboxStatus: OutboxStatus.pending,
        originDeviceId: _storage.getDeviceId(),
      );

      queue.add(created);
      await _storage.saveMutationQueue(queue.map((m) => m.toJson()).toList());
      _notifyOutboxChanged();
      return created;
    });
    final mutation = queuedOrExisting;

    // Circuit-breaker & offline guard: keep mutation safely queued without flickering or firing network retries
    // while auth-paused or while the device is offline.
    final isDeviceOffline =
        (_connectivityService != null && !_connectivityService!.isOnline) ||
        _currentStatus == SyncStatus.offline;
    if (isSyncPaused) {
      return mutation;
    }
    if (isDeviceOffline) {
      if (_currentStatus != SyncStatus.offline) {
        _setStatus(SyncStatus.offline);
      }
      return mutation;
    }

    _setStatus(SyncStatus.pending);

    // Free-tier quota-saving mode: keep writes local in `mutation_outbox` until
    // the 12:00 AM midnight batch or an explicit user "Sync Now" tap.
    if (!_manualAndMidnightSyncOnly) {
      final client = backgroundApiClient ?? _registeredApiClient;
      if (client != null) {
        unawaited(flushQueue(client));
      }
    }

    return mutation;
  }

  /// Marks an outbox item as `IN_FLIGHT` before network dispatch so it is never
  /// prematurely deleted before server acknowledgement.
  Future<void> _markMutationInFlight(String id) async {
    final queue = getAllMutations();
    final idx = queue.indexWhere((m) => m.id == id);
    if (idx != -1) {
      queue[idx] = queue[idx].copyWith(
        outboxStatus: OutboxStatus.inFlight,
        syncState: SyncState.serverPending,
        lastAttemptAt: DateTime.now(),
      );
      await _storage.saveMutationQueue(queue.map((m) => m.toJson()).toList());
    }
  }

  /// Public acknowledgment helper for online repository fast-paths:
  /// transitions `mutation` to `ACKED`, writes `processed_mutations`, and clears
  /// `needs_cloud_upload`.
  Future<void> markMutationAcked(SyncMutation mutation) =>
      _ackAndPruneMutation(mutation);

  /// Transitions an outbox item to `ACKED`, writes `client_mutation_id` into
  /// `processed_mutations` atomically, clears `needsCloudUpload` on the entity,
  /// and prunes the acknowledged entry from the active pending queue.
  Future<void> _ackAndPruneMutation(SyncMutation mutation) async {
    final queue = getAllMutations();
    final idx = queue.indexWhere((m) => m.id == mutation.id);
    if (idx != -1) {
      queue[idx] = queue[idx].copyWith(
        outboxStatus: OutboxStatus.acked,
        syncState: SyncState.serverAcked,
      );
      await _storage.saveMutationQueue(queue.map((m) => m.toJson()).toList());
    }

    await _storage.markClientMutationProcessed(
      mutation.clientMutationId,
      entityId: mutation.entityId,
      tripId: mutation.tripId,
      operationType: mutation.type.name,
      payloadChecksum: mutation.payloadChecksum,
      source: 'cloud',
    );

    if (mutation.tripId != null && mutation.entityId != null) {
      await _storage.tagEntityNeedsCloudUpload(
        tripId: mutation.tripId!,
        expenseId: (mutation.type == MutationType.addExpense ||
                mutation.type == MutationType.updateExpense ||
                mutation.type == MutationType.recordExpensePartialPayment)
            ? (mutation.payload['id']?.toString() ??
                mutation.payload['expenseId']?.toString())
            : null,
        partialPaymentId: mutation.type == MutationType.recordExpensePartialPayment
            ? mutation.payload['id']?.toString()
            : null,
        settlementId: mutation.type == MutationType.recordTripSettlement
            ? mutation.entityId
            : null,
        memberId: (mutation.type == MutationType.addMember ||
                mutation.type == MutationType.renameMember)
            ? (mutation.payload['id']?.toString() ??
                mutation.payload['memberId']?.toString())
            : null,
        needsUpload: false,
      );
    }

    await removeMutation(mutation.id);
  }

  Future<void> removeMutation(String id) async {
    final queue = getAllMutations();
    queue.removeWhere((m) => m.id == id);
    await _storage.saveMutationQueue(queue.map((m) => m.toJson()).toList());
    _notifyOutboxChanged();
    final actionable = queue.where((m) => m.syncState != SyncState.quarantined);
    if (actionable.isEmpty) {
      if (queue.isEmpty) {
        _lastErrorMessage = null;
        _setStatus(SyncStatus.synced);
      } else {
        _setStatus(SyncStatus.error);
        _lastErrorMessage = '${queue.length} change${queue.length > 1 ? "s" : ""} could not be synced.';
      }
    }
  }

  Future<void> markMutationP2PShared(String id) async {
    final queue = getAllMutations();
    final idx = queue.indexWhere((m) => m.id == id);
    if (idx != -1) {
      queue[idx] = queue[idx].copyWith(syncState: SyncState.p2pShared);
      await _storage.saveMutationQueue(queue.map((m) => m.toJson()).toList());
    }
  }

  /// Applies a mutation received from a nearby peer device or cloud delta idempotently.
  /// Preserves the EXACT original operation ID and updates local persistent cache.
  Future<bool> applyRemoteP2PMutation(
    SyncMutation mutation,
    LocalStorageService storage,
  ) async {
    try {
      final myDeviceId = storage.getDeviceId();

      // Loop Prevention: Drop packets that have already traversed this node
      if (mutation.forwardedBy.contains(myDeviceId) ||
          mutation.originDeviceId == myDeviceId) {
        return false;
      }

      // Hop Count Limit: Drop packets exceeding mesh boundary (max 5 hops)
      if (mutation.hopCount >= 5) {
        debugPrint(
          '[SyncService] Dropping mutation ${mutation.id}: max hop count (5) reached.',
        );
        return false;
      }

      // Strict Idempotency & Payload Tamper Verification
      final opStatus = storage.checkOperationStatus(
        mutation.id,
        mutation.payloadChecksum,
      );
      if (opStatus.isMismatch) {
        debugPrint(
          '[SyncService] WARNING: Payload mismatch detected for reused operation ID ${mutation.id}!',
        );
        return false;
      }
      if (opStatus.isProcessed) {
        return false;
      }

      final queue = getAllMutations();
      final duplicateInQueue = queue.any((m) => m.id == mutation.id);
      if (duplicateInQueue) {
        await storage.recordProcessedOperation(
          ProcessedOperationRecord(
            operationId: mutation.id,
            payloadChecksum: mutation.payloadChecksum,
            processedAt: DateTime.now(),
            source: 'p2p',
          ),
        );
        return false;
      }

      final payload = mutation.payload;
      final tripId = mutation.tripId ?? payload['tripId']?.toString();

      // 2. Apply Domain State Locally
      switch (mutation.type) {
        case MutationType.addExpense:
          if (tripId != null) {
            final expId = payload['id'] as String? ?? mutation.id;
            // Tombstone check: Never resurrect deleted expenses
            if (storage.isExpenseTombstoned(tripId, expId)) {
              await storage.markP2POperationProcessed(mutation.id);
              return false;
            }
            await _upsertRemoteExpenseIntoStorage(
              storage: storage,
              tripId: tripId,
              expId: expId,
              payload: payload,
            );
          }
          break;

        case MutationType.updateExpense:
        case MutationType.transferExpenseCustody:
          if (tripId != null) {
            final expId =
                payload['id'] as String? ?? payload['expenseId'] as String?;
            if (expId != null) {
              // Tombstone check: Never resurrect deleted expenses
              if (storage.isExpenseTombstoned(tripId, expId)) {
                await storage.markP2POperationProcessed(mutation.id);
                return false;
              }
              final baseExpense = payload['baseExpense'] != null
                  ? Expense.fromJson(
                      payload['baseExpense'] as Map<String, dynamic>,
                    )
                  : null;
              await _upsertRemoteExpenseIntoStorage(
                storage: storage,
                tripId: tripId,
                expId: expId,
                payload: payload,
                baseExpense: baseExpense,
              );
            }
          }
          break;

        case MutationType.deleteExpense:
          if (tripId != null) {
            final expId =
                payload['id'] as String? ?? payload['expenseId'] as String?;
            if (expId != null) {
              await storage.markExpenseTombstoned(
                tripId,
                expId,
                mutation.createdAt,
              );
              final expenses = storage.getSavedExpenses(tripId);
              expenses.removeWhere((e) => e['id'] == expId);
              await storage.saveExpenses(tripId, expenses);
            }
          }
          break;

        case MutationType.recordExpensePartialPayment:
          if (tripId != null) {
            final expId = payload['expenseId']?.toString() ?? '';
            final paymentId = payload['id']?.toString() ?? '';
            final paymentAmt = (payload['amountInPaise'] as num?)?.toInt() ?? 0;
            if (expId.isNotEmpty && paymentAmt > 0 && !storage.isExpenseTombstoned(tripId, expId)) {
              final expenses = storage.getSavedExpenses(tripId);
              final idx = expenses.indexWhere((e) => e['id'] == expId);
              if (idx != -1) {
                final existing = Expense.fromJson(expenses[idx]);
                final alreadyRecorded =
                    paymentId.isNotEmpty && existing.partialPayments.any((p) => p.id == paymentId);
                if (!alreadyRecorded && paymentAmt <= existing.remainingAmountInPaise) {
                  final existingPayments = List<Map<String, dynamic>>.from(
                    (expenses[idx]['partialPayments'] as List?)?.map((e) => Map<String, dynamic>.from(e as Map)) ?? [],
                  );
                  // Seed implicit initial advance payment entry if partial tracking existed without ledger rows
                  if (existingPayments.isEmpty && existing.paidAmountInPaise > 0) {
                    final createdIso = existing.createdAt.toUtc().toIso8601String();
                    if (existing.paidByMap != null && existing.paidByMap!.isNotEmpty) {
                      existing.paidByMap!.forEach((mId, amt) {
                        if (amt > 0) {
                          existingPayments.add({
                            'id': 'epp_init_${existing.id}_$mId',
                            'expenseId': expId,
                            'tripId': tripId,
                            'paidByMemberId': mId,
                            'amountInPaise': amt,
                            'note': 'Advance payment',
                            'paymentMethod': 'direct',
                            'paidAt': createdIso,
                            'createdAt': createdIso,
                          });
                        }
                      });
                    } else {
                      existingPayments.add({
                        'id': 'epp_init_${existing.id}',
                        'expenseId': expId,
                        'tripId': tripId,
                        'paidByMemberId': existing.paidById,
                        'amountInPaise': existing.paidAmountInPaise,
                        'note': 'Advance payment',
                        'paymentMethod': 'direct',
                        'paidAt': createdIso,
                        'createdAt': createdIso,
                      });
                    }
                  }
                  final cleanPaymentPayload = Map<String, dynamic>.from(payload)..remove('expenseUpdated');
                  existingPayments.add(cleanPaymentPayload);
                  final nextPaid = existing.paidAmountInPaise + paymentAmt;
                  final nextRemaining = (existing.amountInPaise - nextPaid).clamp(0, existing.amountInPaise);
                  final paidByMemberId = payload['paidByMemberId']?.toString() ?? existing.paidById;
                  final nextPaidByMap = <String, int>{};
                  for (final p in existingPayments) {
                    final mId = p['paidByMemberId']?.toString() ?? existing.paidById;
                    final amt = (p['amountInPaise'] as num?)?.toInt() ?? 0;
                    if (amt > 0) nextPaidByMap[mId] = (nextPaidByMap[mId] ?? 0) + amt;
                  }
                  if (nextPaidByMap.isEmpty && paidByMemberId.isNotEmpty) {
                    nextPaidByMap[paidByMemberId] = nextPaid;
                  }
                  final updatedEnvelope = payload['expenseUpdated'];
                  final deterministicUpdatedAtIso =
                      (updatedEnvelope is Map
                          ? updatedEnvelope['updatedAt']?.toString()
                          : null) ??
                      payload['updatedAt']?.toString() ??
                      payload['paidAt']?.toString() ??
                      mutation.createdAt.toIso8601String();
                  expenses[idx] = {
                    ...expenses[idx],
                    'isPartialPaymentEnabled': true,
                    'paidAmountInPaise': nextPaid,
                    'remainingAmountInPaise': nextRemaining,
                    'paymentStatus': nextRemaining == 0 ? 'paid_full' : 'partially_paid',
                    'paidByMap': nextPaidByMap,
                    'partialPayments': existingPayments,
                    'updatedAt': deterministicUpdatedAtIso,
                  };
                  await storage.saveExpenses(
                    tripId,
                    DeterministicLedgerReconciler.sortExpenseMaps(expenses),
                  );
                }
              } else if (payload['expenseUpdated'] is Map) {
                expenses.add(
                  Map<String, dynamic>.from(payload['expenseUpdated'] as Map),
                );
                await storage.saveExpenses(
                  tripId,
                  DeterministicLedgerReconciler.sortExpenseMaps(expenses),
                );
              } else {
                return false;
              }
            }
          }
          break;

        case MutationType.recordTripSettlement:
          if (tripId != null) {
            final settlements = storage.getSavedTripSettlements(tripId);
            final stlId = payload['id'] as String? ?? mutation.id;
            settlements.removeWhere((s) => s['id'] == stlId);
            settlements.add(Map<String, dynamic>.from(payload));
            await storage.saveTripSettlements(
              tripId,
              DeterministicLedgerReconciler.sortSettlementMaps(settlements),
            );
          }
          break;

        case MutationType.confirmTripSettlement:
        case MutationType.disputeTripSettlement:
        case MutationType.submitSettlementProof:
          if (tripId != null) {
            final settlements = storage.getSavedTripSettlements(tripId);
            final stlId =
                payload['id'] as String? ?? payload['settlementId'] as String?;
            if (stlId != null) {
              final idx = settlements.indexWhere((s) => s['id'] == stlId);
              if (idx != -1) {
                settlements[idx] = {...settlements[idx], ...payload};
                await storage.saveTripSettlements(
                  tripId,
                  DeterministicLedgerReconciler.sortSettlementMaps(settlements),
                );
              }
            }
          }
          break;

        case MutationType.createPersonalDebt:
          final debts = storage.getPersonalDebts();
          final debtId = payload['id'] as String? ?? mutation.id;
          debts.removeWhere((d) => d['id'] == debtId);
          debts.insert(0, payload);
          await storage.savePersonalDebts(debts);
          break;

        case MutationType.recordPersonalRepayment:
          final debts = storage.getPersonalDebts();
          final debtId =
              payload['debtId'] as String? ?? payload['id'] as String?;
          if (debtId != null) {
            final idx = debts.indexWhere((d) => d['id'] == debtId);
            if (idx != -1) {
              final repayments = List<Map<String, dynamic>>.from(
                debts[idx]['repayments'] ?? [],
              );
              repayments.insert(0, payload);
              debts[idx]['repayments'] = repayments;
              await storage.savePersonalDebts(debts);
            }
          }
          break;

        case MutationType.createJourneyMoment:
          if (tripId != null) {
            final moments = storage.getSavedJourneyMoments(tripId);
            final momentId = payload['id'] as String? ?? mutation.id;
            moments.removeWhere((m) => m['id'] == momentId);
            moments.insert(0, payload);
            await storage.saveJourneyMoments(tripId, moments);
          }
          break;

        case MutationType.deleteJourneyMoment:
          if (tripId != null) {
            final moments = storage.getSavedJourneyMoments(tripId);
            final momentId =
                payload['id'] as String? ?? payload['momentId'] as String?;
            if (momentId != null) {
              moments.removeWhere((m) => m['id'] == momentId);
              await storage.saveJourneyMoments(tripId, moments);
            }
          }
          break;

        case MutationType.createTrip:
        case MutationType.joinTrip:
        case MutationType.updateTripLifecycle:
        case MutationType.addMember:
        case MutationType.renameMember:
        case MutationType.removeMember:
        case MutationType.convertMemberToVirtual:
        case MutationType.mergeVirtualMember:
        case MutationType.deleteTrip:
          final trips = storage.getSavedTrips();
          final tId =
              payload['id'] as String? ??
              payload['tripId'] as String? ??
              mutation.tripId;
          if (tId != null) {
            if (mutation.type == MutationType.deleteTrip) {
              await storage.deleteTripCascade(tId);
              _eventBus?.emit(TripDeletedEvent(tripId: tId));
              return true;
            }
            final idx = trips.indexWhere((t) => t['id'] == tId);
            if (idx != -1) {
              final existingTrip = Trip.fromJson(trips[idx]);
              Trip updatedTrip = existingTrip;
              if (mutation.type == MutationType.mergeVirtualMember) {
                final sourceMemberId = payload['sourceMemberId']?.toString() ?? '';
                final targetMemberId = payload['targetMemberId']?.toString() ??
                    payload['canonicalMemberId']?.toString() ??
                    '';
                if (sourceMemberId.isNotEmpty &&
                    targetMemberId.isNotEmpty &&
                    sourceMemberId != targetMemberId) {
                  await storage.mergeTripMemberAtomic(
                    tripId: tId,
                    sourceMemberId: sourceMemberId,
                    canonicalMemberId: targetMemberId,
                  );
                  final refreshedTrips = storage.getSavedTrips();
                  final refreshedIdx = refreshedTrips.indexWhere((t) => t['id'] == tId);
                  if (refreshedIdx != -1) {
                    final refreshedTrip = Trip.fromJson(refreshedTrips[refreshedIdx]);
                    _eventBus?.emit(TripUpdatedEvent(trip: refreshedTrip));
                  }
                  return true;
                }
              } else if (payload.containsKey('member') && payload['member'] is Map<String, dynamic>) {
                final incomingMember = TripMember.fromJson(payload['member'] as Map<String, dynamic>);
                final mergedDetailed = existingTrip.mergeWithDetailed(
                  existingTrip.copyWith(members: [...existingTrip.members, incomingMember]),
                );
                updatedTrip = mergedDetailed.mergedTrip;
              } else if (payload.containsKey('user') && payload['user'] is Map<String, dynamic>) {
                final guestUser = GuestUser.fromJson(payload['user'] as Map<String, dynamic>);
                updatedTrip = TripRepository.processLocalParticipantClaim(
                  existingTrip,
                  guestUser,
                  claimMemberId: payload['claimMemberId'] as String?,
                  claimToken: payload['claimToken'] as String?,
                );
              } else if (mutation.type == MutationType.addMember && payload.containsKey('displayName')) {
                final rawName = payload['displayName'] as String;
                final existing = existingTrip.members.where((m) => m.displayName.trim().toLowerCase() == rawName.trim().toLowerCase()).firstOrNull;
                if (existing == null) {
                  final newMember = TripMember(
                    id: payload['id'] as String? ?? 'mbr_${const Uuid().v4().replaceAll('-', '').substring(0, 10)}',
                    userId: payload['userId'] as String? ?? 'unclaimed_${const Uuid().v4().replaceAll('-', '').substring(0, 8)}',
                    displayName: rawName.trim(),
                    role: payload['role'] as String? ?? 'member',
                    status: 'unclaimed',
                    isClaimed: false,
                    isVirtualMember: true,
                    claimToken: payload['claimToken'] as String?,
                    joinedAt: DateTime.now(),
                  );
                  updatedTrip = existingTrip.copyWith(
                    members: [...existingTrip.members, newMember],
                    updatedAt: DateTime.now(),
                  );
                }
              } else if (mutation.type == MutationType.renameMember && payload.containsKey('memberId') && payload.containsKey('displayName')) {
                final mId = payload['memberId'] as String;
                final newName = payload['displayName'] as String;
                final updatedMemberList = existingTrip.members.map((m) {
                  if (m.id == mId) return m.copyWith(displayName: newName);
                  return m;
                }).toList();
                updatedTrip = existingTrip.copyWith(members: updatedMemberList, updatedAt: DateTime.now());
              } else if (mutation.type == MutationType.removeMember && payload.containsKey('memberId')) {
                final mId = payload['memberId'] as String;
                final updatedMemberList = existingTrip.members.where((m) => m.id != mId).toList();
                updatedTrip = existingTrip.copyWith(members: updatedMemberList, updatedAt: DateTime.now());
              } else {
                trips[idx] = {...trips[idx], ...payload};
                updatedTrip = Trip.fromJson(trips[idx]);
              }
              trips[idx] = updatedTrip.toJson();
            } else if (payload.containsKey('trip') && payload['trip'] is Map<String, dynamic>) {
              trips.insert(0, payload['trip'] as Map<String, dynamic>);
            } else {
              trips.insert(0, payload);
            }
            await storage.saveTrips(trips);
          }
          break;

        default:
          break;
      }

      // Record in authoritative processed operations & processed mutations ledgers
      await storage.recordProcessedOperation(
        ProcessedOperationRecord(
          operationId: mutation.id,
          payloadChecksum: mutation.payloadChecksum,
          processedAt: DateTime.now(),
          source: 'p2p',
        ),
      );

      // Tag received entity with `needs_cloud_upload = true` for reliable cloud handoff
      if (tripId != null && mutation.entityId != null) {
        final expIdForTag = (mutation.type == MutationType.addExpense ||
                mutation.type == MutationType.updateExpense)
            ? (payload['id']?.toString() ?? mutation.id)
            : (mutation.type == MutationType.recordExpensePartialPayment
                ? payload['expenseId']?.toString()
                : null);
        final ppIdForTag = mutation.type == MutationType.recordExpensePartialPayment
            ? payload['id']?.toString()
            : null;
        final stlIdForTag = mutation.type == MutationType.recordTripSettlement
            ? mutation.entityId
            : null;
        final mbrIdForTag = (mutation.type == MutationType.addMember ||
                mutation.type == MutationType.renameMember)
            ? (payload['id']?.toString() ?? payload['memberId']?.toString())
            : null;
        if (expIdForTag != null ||
            ppIdForTag != null ||
            stlIdForTag != null ||
            mbrIdForTag != null) {
          await storage.tagEntityNeedsCloudUpload(
            tripId: tripId,
            expenseId: expIdForTag,
            partialPaymentId: ppIdForTag,
            settlementId: stlIdForTag,
            memberId: mbrIdForTag,
            needsUpload: true,
          );
        }
      }

      // Store-and-Forward Replication:
      // Enqueue in local outbox with incremented hopCount, tagged forwardedBy,
      // and PENDING outbox status so whichever peer reaches the internet first
      // uploads this mutation idempotently via `clientMutationId`.
      final updatedForwardedBy = [...mutation.forwardedBy, myDeviceId];
      final p2pMutation = mutation.copyWith(
        syncState: SyncState.p2pShared,
        outboxStatus: OutboxStatus.pending,
        hopCount: mutation.hopCount + 1,
        forwardedBy: updatedForwardedBy,
      );
      queue.add(p2pMutation);
      await storage.saveMutationQueue(queue.map((m) => m.toJson()).toList());
      _setStatus(SyncStatus.pending);
      if (tripId != null) {
        _eventBus?.emit(MeshSyncCompletedEvent(tripId: tripId, appliedCount: 1));
      }
      return true;
    } catch (e) {
      debugPrint(
        '[SyncService] Failed to apply remote P2P mutation ${mutation.id}: $e',
      );
      return false;
    }
  }

  Map<String, dynamic> _mergeDeterministicClockMetadata({
    required Map<String, dynamic> target,
    required Map<String, dynamic> localSource,
    required Map<String, dynamic> remoteSource,
  }) {
    final result = Map<String, dynamic>.from(target);
    final localLogical = DeterministicLedgerReconciler.keyForRawMap(localSource);
    final remoteLogical = DeterministicLedgerReconciler.keyForRawMap(remoteSource);
    final hasExplicitLogical =
        localSource['logicalTimestamp'] != null ||
        localSource['logicalTimestampMs'] != null ||
        remoteSource['logicalTimestamp'] != null ||
        remoteSource['logicalTimestampMs'] != null;
    if (hasExplicitLogical) {
      final chosenLogical =
          localLogical.logicalTimestamp <= remoteLogical.logicalTimestamp
              ? localLogical.logicalTimestamp
              : remoteLogical.logicalTimestamp;
      result['logicalTimestamp'] = chosenLogical;
    }

    final mergedVector = <String, int>{};
    for (final src in [localSource, remoteSource]) {
      final rawVector = src['versionVector'] ?? src['version_vector'];
      if (rawVector is Map) {
        for (final entry in rawVector.entries) {
          final k = entry.key.toString();
          final v = (entry.value as num?)?.toInt() ??
              int.tryParse(entry.value.toString()) ??
              0;
          if (v > (mergedVector[k] ?? -1)) {
            mergedVector[k] = v;
          }
        }
      }
    }
    if (mergedVector.isNotEmpty) {
      result['versionVector'] = mergedVector;
    }
    return result;
  }

  Future<void> _upsertRemoteExpenseIntoStorage({
    required LocalStorageService storage,
    required String tripId,
    required String expId,
    required Map<String, dynamic> payload,
    Expense? baseExpense,
  }) async {
    final expenses = storage.getSavedExpenses(tripId);
    final compositeKey =
        DeterministicLedgerReconciler.computeExpenseCompositeKeyFromMap(
          tripId,
          payload,
        );
    int idx = expenses.indexWhere((e) => e['id'] == expId);
    if (idx == -1) {
      idx = expenses.indexWhere(
        (e) =>
            DeterministicLedgerReconciler.computeExpenseCompositeKeyFromMap(
              tripId,
              e,
            ) ==
            compositeKey,
      );
    }
    if (idx != -1) {
      final localJson = expenses[idx];
      final localExpense = Expense.fromJson(localJson);
      final incomingExpense = Expense.fromJson(payload);
      final mergedExpense = ExpenseMerge.mergeExpenses(
        local: localExpense,
        remote: incomingExpense,
        base: baseExpense,
      );
      final canonicalId = localExpense.id.compareTo(incomingExpense.id) <= 0
          ? localExpense.id
          : incomingExpense.id;
      final canonicalExpense = mergedExpense.id == canonicalId
          ? mergedExpense
          : mergedExpense.copyWith(
              id: canonicalId,
              partialPayments: mergedExpense.partialPayments
                  .map((p) => p.copyWith(expenseId: canonicalId))
                  .toList(),
            );
      final mergedJson = _mergeDeterministicClockMetadata(
        target: canonicalExpense.toJson(),
        localSource: localJson,
        remoteSource: payload,
      )..['expenseCompositeKey'] = compositeKey;
      expenses[idx] = mergedJson;
    } else {
      final enrichedPayload = Map<String, dynamic>.from(payload)
        ..['expenseCompositeKey'] = compositeKey;
      expenses.add(enrichedPayload);
    }
    await storage.saveExpenses(
      tripId,
      DeterministicLedgerReconciler.sortExpenseMaps(expenses),
    );
  }

  Future<void> _updateMutationAttempt(
    String id,
    int retryCount, {
    String? errorMessage,
    SyncState syncState = SyncState.localPending,
    OutboxStatus? outboxStatus,
  }) async {
    final queue = getAllMutations();
    final idx = queue.indexWhere((m) => m.id == id);
    if (idx != -1) {
      queue[idx] = queue[idx].copyWith(
        retryCount: retryCount,
        lastAttemptAt: DateTime.now(),
        lastError: errorMessage,
        syncState: syncState,
        outboxStatus: outboxStatus ?? OutboxStatus.pending,
      );
      await _storage.saveMutationQueue(queue.map((m) => m.toJson()).toList());
      _notifyOutboxChanged();
    }
  }

  /// Batch reconciles all pending mutations for a trip against the authoritative server endpoint
  /// under the shared outbox mutex and strict `PENDING -> IN_FLIGHT -> ACKED` state machine.
  Future<int> syncTripBatchWithServer(
    ApiClient apiClient,
    String tripId,
  ) async {
    return runWithTripLock('__outbox_queue__', () async {
      final tripMutations = getPendingMutationsForTrip(tripId)
          .where((m) => !_storage.isClientMutationProcessed(m.clientMutationId))
          .toList();
      if (tripMutations.isEmpty) return 0;

      for (final m in tripMutations) {
        await _markMutationInFlight(m.id);
      }

      try {
        final res = await apiClient.post(
          '/trips/$tripId/sync-operations',
          body: {'operations': tripMutations.map((m) => m.toJson()).toList()},
        );

        final data = res is Map<String, dynamic> && res.containsKey('data')
            ? res['data'] as Map<String, dynamic>
            : (res is Map<String, dynamic> ? res : <String, dynamic>{});

        final results = data['results'] as List<dynamic>? ?? [];
        int ackedCount = 0;

        for (final r in results) {
          if (r is Map<String, dynamic>) {
            final opId = r['operationId'] as String?;
            final clientMutId = (r['clientMutationId'] ?? r['client_mutation_id'])?.toString();
            final status = r['status'] as String?;
            final matched = tripMutations.where((m) =>
                m.id == opId ||
                (clientMutId != null && m.clientMutationId == clientMutId)).firstOrNull;
            if (matched != null &&
                (status == 'APPLIED' || status == 'ALREADY_PROCESSED')) {
              await _ackAndPruneMutation(matched);
              ackedCount++;
            } else if (matched != null && status == 'FAILED') {
              await _updateMutationAttempt(
                matched.id,
                matched.retryCount + 1,
                errorMessage:
                    r['errorMessage'] as String? ??
                    'Operation rejected by server',
                syncState: SyncState.failed,
                outboxStatus: OutboxStatus.pending,
              );
            }
          }
        }

        // Reset any un-acknowledged items still IN_FLIGHT back to PENDING
        for (final m in getPendingMutationsForTrip(tripId)) {
          if (m.outboxStatus == OutboxStatus.inFlight) {
            await _updateMutationAttempt(
              m.id,
              m.retryCount,
              syncState: m.syncState == SyncState.serverPending ? SyncState.localPending : m.syncState,
              outboxStatus: OutboxStatus.pending,
            );
          }
        }

        // Update local storage trip snapshot if returned
        if (data.containsKey('trip') && data['trip'] is Map<String, dynamic>) {
          final serverTrip = Trip.fromJson(data['trip'] as Map<String, dynamic>);
          final trips = _storage.getSavedTrips();
          final idx = trips.indexWhere((t) => t['id'] == tripId);
          if (idx != -1) {
            final localTrip = Trip.fromJson(trips[idx]);
            final mergeResult = localTrip.mergeWithDetailed(serverTrip);
            trips[idx] = mergeResult.mergedTrip.toJson();
            await _storage.saveTrips(trips);

            // Apply any remote merged-member tombstones atomically
            for (final m in mergeResult.mergedTrip.members) {
              if (m.isMerged &&
                  m.mergedIntoMemberId != null &&
                  m.mergedIntoMemberId!.isNotEmpty) {
                await _storage.mergeTripMemberAtomic(
                  tripId: tripId,
                  sourceMemberId: m.id,
                  canonicalMemberId: m.mergedIntoMemberId!,
                );
              }
            }
            if (mergeResult.memberIdMap.isNotEmpty) {
              await _storage.translateMemberIds(
                tripId: tripId,
                translationMap: mergeResult.memberIdMap,
              );
            }
          }
        }

        return ackedCount;
      } catch (e) {
        debugPrint('[SyncService] Batch sync error: $e');
        for (final m in tripMutations) {
          await _updateMutationAttempt(
            m.id,
            m.retryCount + 1,
            errorMessage: e.toString(),
            syncState: SyncState.localPending,
            outboxStatus: OutboxStatus.pending,
          );
        }
        return 0;
      }
    });
  }

  /// Comprehensive multi-source canonical reconciliation for a single trip.
  /// Reconciles both Cloud (API/Supabase) and nearby P2P devices, returning a transparent source-by-source report.
  Future<TripSyncReport> reconcileTripWithAllSources({
    required String tripId,
    ApiClient? apiClient,
    dynamic p2pService, // P2PSyncService instance if available
  }) async {
    final sources = <SyncSourceResult>[];
    int totalSent = 0;
    int totalReceived = 0;

    // ── 1. Cloud (Server / Supabase) Reconciliation ────────────────────────
    if (apiClient != null) {
      try {
        final sentCount = await syncTripBatchWithServer(apiClient, tripId);
        totalSent += sentCount;

        // Fetch remote expenses to pull down changes created by other members
        int receivedCount = 0;
        try {
          final res = await apiClient.get('/trips/$tripId/expenses');
          if (res is List) {
            final serverExpenses = res
                .map((j) => Expense.fromJson(j as Map<String, dynamic>))
                .toList();
            final localExpensesRaw = _storage.getSavedExpenses(tripId);
            final localExpenses = localExpensesRaw
                .map((j) => Expense.fromJson(j))
                .toList();

            final pendingAfterBatch = getPendingMutationsForTrip(tripId);
            final pendingDeletedIds = pendingAfterBatch
                .where((m) => m.type == MutationType.deleteExpense)
                .map(
                  (m) => (m.payload['id'] ?? m.payload['expenseId']).toString(),
                )
                .toSet();
            final pendingUpdateIds = pendingAfterBatch
                .where((m) => m.type == MutationType.updateExpense)
                .map(
                  (m) => (m.payload['id'] ?? m.payload['expenseId']).toString(),
                )
                .toSet();
            final pendingBaseExpenses = <String, Expense>{};
            for (final m in pendingAfterBatch.where((m) => m.type == MutationType.updateExpense)) {
              final expId = (m.payload['id'] ?? m.payload['expenseId'])?.toString();
              if (expId != null && m.payload['baseExpense'] is Map<String, dynamic>) {
                try {
                  pendingBaseExpenses[expId] = Expense.fromJson(
                    m.payload['baseExpense'] as Map<String, dynamic>,
                  );
                } catch (_) {}
              }
            }

            final mergedMap = <String, Expense>{};
            for (final local in localExpenses) {
              if (!local.isDeleted && !pendingDeletedIds.contains(local.id)) {
                mergedMap[local.id] = local;
              }
            }

            for (final server in serverExpenses) {
              if (pendingDeletedIds.contains(server.id)) {
                continue;
              }
              if (pendingUpdateIds.contains(server.id)) {
                // Reconcile non-conflicting field edits via 3-way merge
                final localExisting = mergedMap[server.id];
                if (localExisting != null) {
                  final baseExp = pendingBaseExpenses[server.id];
                  mergedMap[server.id] = ExpenseMergeEngine.merge3Way(
                    local: localExisting,
                    remote: server,
                    base: baseExp,
                  );
                  continue;
                }
              }
              if (!server.isDeleted) {
                if (!mergedMap.containsKey(server.id)) {
                  receivedCount++;
                  mergedMap[server.id] = server;
                } else {
                  final localExisting = mergedMap[server.id]!;
                  mergedMap[server.id] = ExpenseMergeEngine.merge3Way(
                    local: localExisting,
                    remote: server,
                  );
                }
              } else {
                mergedMap.remove(server.id);
              }
            }

            final mergedList = mergedMap.values.toList();
            mergedList.sort((a, b) => b.createdAt.compareTo(a.createdAt));
            await _storage.saveExpenses(
              tripId,
              mergedList.map((e) => e.toJson()).toList(),
            );
          }
        } catch (_) {}

        totalReceived += receivedCount;
        sources.add(
          SyncSourceResult(
            name: 'Kith Cloud (Supabase)',
            type: SyncSourceType.cloud,
            status: 'synced',
            changesSent: sentCount,
            changesReceived: receivedCount,
            isSuccess: true,
          ),
        );
      } on NetworkException catch (_) {
        sources.add(
          const SyncSourceResult(
            name: 'Kith Cloud (Supabase)',
            type: SyncSourceType.cloud,
            status: 'offline',
            errorMessage: 'No internet connection',
            isSuccess: false,
          ),
        );
      } catch (e) {
        sources.add(
          SyncSourceResult(
            name: 'Kith Cloud (Supabase)',
            type: SyncSourceType.cloud,
            status: 'failed',
            errorMessage: e.toString(),
            isSuccess: false,
          ),
        );
      }
    } else {
      sources.add(
        const SyncSourceResult(
          name: 'Kith Cloud (Supabase)',
          type: SyncSourceType.cloud,
          status: 'offline',
          errorMessage: 'Device offline • Changes queued locally',
          isSuccess: false,
        ),
      );
    }

    // ── 2. Nearby P2P Peers Reconciliation ──────────────────────────────────
    if (p2pService != null) {
      try {
        final activePeers = p2pService.activePeers as List<dynamic>? ?? [];
        for (final peer in activePeers) {
          final peerTripIds = (peer.sharedTripIds as List<String>?) ?? [];
          if (peerTripIds.contains(tripId)) {
            final p2pResult = await p2pService.syncWithPeer(peer);
            totalSent += p2pResult.operationsSent as int? ?? 0;
            totalReceived += p2pResult.operationsReceived as int? ?? 0;

            sources.add(
              SyncSourceResult(
                name: peer.displayName as String? ?? 'Nearby Friend',
                type: SyncSourceType.nearbyPeer,
                status: p2pResult.success ? 'synced' : 'failed',
                changesSent: p2pResult.operationsSent as int? ?? 0,
                changesReceived: p2pResult.operationsReceived as int? ?? 0,
                errorMessage: p2pResult.errorMessage as String?,
                isSuccess: p2pResult.success as bool? ?? false,
              ),
            );
          }
        }
      } catch (e) {
        debugPrint('[SyncService] P2P reconciliation notice: $e');
      }
    }

    final remainingPending = getPendingCountForTrip(tripId);
    final isFullySynced =
        sources.isNotEmpty &&
        remainingPending == 0 &&
        sources.every((s) => s.isSuccess);

    await _storage.addSyncLog(
      source: 'Trip Sync ($tripId)',
      status: isFullySynced
          ? 'synced'
          : (sources.any((s) => s.status == 'offline') ? 'offline' : 'partial'),
      changesSent: totalSent,
      changesReceived: totalReceived,
      tripId: tripId,
      details:
          '$totalSent sent, $totalReceived received, $remainingPending pending',
    );

    if (isFullySynced && sources.any((s) => s.isSuccess)) {
      await _recordLastSyncSuccess();
    }

    return TripSyncReport(
      tripId: tripId,
      timestamp: DateTime.now(),
      sources: sources,
      totalChangesSent: totalSent,
      totalChangesReceived: totalReceived,
      pendingChangesCount: remainingPending,
      isFullySynced: isFullySynced,
      errorMessage: sources.any((s) => !s.isSuccess)
          ? sources.firstWhere((s) => !s.isSuccess).errorMessage
          : null,
    );
  }

  bool _isMutationOwnedOrRelayForUser(SyncMutation m, String? activeUserId) {
    if (activeUserId == null ||
        m.userId == null ||
        m.userId!.isEmpty ||
        m.userId == activeUserId) {
      return true;
    }
    return m.syncState == SyncState.p2pShared &&
        m.tripId != null &&
        _storage.getSavedTrips().any((t) => t['id'] == m.tripId);
  }

  /// Processes all pending offline mutations against the remote backend in dependency order.
  /// Topological sort priority so parent entities (trip, members) always flush
  /// strictly before child entities (expenses, partial payments, settlements).
  static int _topologicalMutationPriority(MutationType type) {
    switch (type) {
      case MutationType.createTrip:
        return 0;
      case MutationType.joinTrip:
      case MutationType.addMember:
      case MutationType.renameMember:
        return 1;
      case MutationType.addExpense:
      case MutationType.updateExpense:
      case MutationType.recordTripSettlement:
      case MutationType.updateTripLifecycle:
      case MutationType.createPersonalExpense:
      case MutationType.updatePersonalExpense:
      case MutationType.createPersonalDebt:
      case MutationType.updatePersonalDebt:
      case MutationType.setPersonalBudget:
      case MutationType.createJourneyMoment:
        return 2;
      case MutationType.recordExpensePartialPayment:
      case MutationType.transferExpenseCustody:
      case MutationType.confirmTripSettlement:
      case MutationType.disputeTripSettlement:
      case MutationType.submitSettlementProof:
      case MutationType.recordPersonalRepayment:
      case MutationType.deleteExpense:
      case MutationType.deletePersonalExpense:
      case MutationType.deletePersonalDebt:
      case MutationType.deleteJourneyMoment:
      case MutationType.removeMember:
      case MutationType.convertMemberToVirtual:
      case MutationType.mergeVirtualMember:
      case MutationType.deleteTrip:
        return 3;
    }
  }

  /// Promotes retryable `failed` and `quarantined` outbox rows back to
  /// `localPending` so transient errors, cold-start timeouts, or stale auth
  /// tokens self-heal automatically when connectivity or auth recovers.
  Future<int> _promoteRetryableQuarantinedMutations({
    String? activeUserId,
    bool resetRetryCount = true,
  }) async {
    final queue = getAllMutations();
    int promoted = 0;
    for (int i = 0; i < queue.length; i++) {
      final m = queue[i];
      if (!_isMutationOwnedOrRelayForUser(m, activeUserId)) continue;
      if (m.outboxStatus == OutboxStatus.acked ||
          m.syncState == SyncState.serverAcked) {
        continue;
      }
      if (m.syncState == SyncState.quarantined ||
          m.syncState == SyncState.failed) {
        queue[i] = m.copyWith(
          syncState: SyncState.localPending,
          retryCount: resetRetryCount ? 0 : m.retryCount,
          lastAttemptAt: null,
        );
        promoted++;
      }
    }
    if (promoted > 0) {
      await _storage.saveMutationQueue(queue.map((m) => m.toJson()).toList());
      _notifyOutboxChanged();
    }
    return promoted;
  }

  /// Checks cached token validity and silently renews the session token via
  /// stored `kithId` + credentials before dispatching queued outbox rows.
  Future<bool> _attemptSilentSessionHeal(
    ApiClient client, {
    bool proactiveEvenWithOpaqueToken = false,
  }) async {
    if (isRateLimited || client.isRateLimited) {
      _isAuthPaused = true;
      return false;
    }

    if (_authService != null) {
      if (!_authService!.hasSilentRenewalCredentials) {
        _requiresManualAuthRecovery = true;
        _isAuthPaused = true;
        _isSessionExpired = true;
        _lastErrorMessage =
            'Your session has expired. Sign in or restore with your Kith ID to synchronize your changes.';
        _setStatus(SyncStatus.error);
        return false;
      }

      final needsRefresh =
          proactiveEvenWithOpaqueToken ||
          _isAuthPaused ||
          _isSessionExpired ||
          client.authToken == null ||
          client.authToken!.isEmpty ||
          isJwtTokenExpired(client.authToken);
      if (!needsRefresh) return true;

      _isRefreshingSession = true;
      try {
        final validUser = await _authService!.ensureValidSession();
        if (validUser != null && validUser.anonymousToken.isNotEmpty) {
          client.setAuthToken(validUser.anonymousToken);
          _authService!.realtimeClient?.setAuthToken(validUser.anonymousToken);
          _isAuthPaused = false;
          _isSessionExpired = false;
          _requiresManualAuthRecovery = false;
          _lastErrorMessage = null;
          return true;
        }
      } catch (_) {
        // Handled cleanly below
      } finally {
        _isRefreshingSession = false;
      }

      if (client.isRateLimited || isRateLimited) {
        _isAuthPaused = true;
        return false;
      }

      _isAuthPaused = true;
      _isSessionExpired = true;
      _requiresManualAuthRecovery = _authService!.requiresManualAuthRecovery;
      _lastErrorMessage = _requiresManualAuthRecovery
          ? 'Your session has expired. Sign in or restore with your Kith ID to synchronize your changes.'
          : 'Your session has expired. Sign in again to synchronize your changes.';
      _setStatus(SyncStatus.error);
      return false;
    }

    final needsRefresh =
        _isAuthPaused ||
        _isSessionExpired ||
        client.authToken == null ||
        client.authToken!.isEmpty ||
        isJwtTokenExpired(client.authToken);
    if (!needsRefresh) return true;

    if (client.onRefreshSession != null) {
      _isRefreshingSession = true;
      try {
        final freshToken = await client.onRefreshSession!();
        if (freshToken != null && freshToken.isNotEmpty) {
          client.setAuthToken(freshToken);
          _isAuthPaused = false;
          _isSessionExpired = false;
          _requiresManualAuthRecovery = false;
          _lastErrorMessage = null;
          return true;
        }
      } catch (_) {
      } finally {
        _isRefreshingSession = false;
      }
      if (!client.isRateLimited && !isRateLimited) {
        _isAuthPaused = true;
        _isSessionExpired = true;
        _lastErrorMessage =
            'Your session has expired. Sign in again to synchronize your changes.';
        _setStatus(SyncStatus.error);
      }
      return false;
    }

    if (_sessionRefresher != null) {
      _isRefreshingSession = true;
      try {
        final refreshed = await _sessionRefresher!();
        if (refreshed) {
          final refreshedToken =
              _storage.getSavedUser()?['anonymousToken'] as String? ??
              _storage.getSavedUser()?['token'] as String?;
          if (refreshedToken != null && refreshedToken.isNotEmpty) {
            client.setAuthToken(refreshedToken);
          }
          _isAuthPaused = false;
          _isSessionExpired = false;
          _requiresManualAuthRecovery = false;
          _lastErrorMessage = null;
          return true;
        }
      } catch (_) {
      } finally {
        _isRefreshingSession = false;
      }
    }

    if (_isAuthPaused || _isSessionExpired) {
      _setStatus(SyncStatus.error);
      return false;
    }
    return true;
  }

  /// Public self-healing outbox flush that ensures a valid auth session,
  /// promotes retryable `FAILED` / `QUARANTINED` mutations, and flushes in
  /// topological order.
  Future<void> flushOutbox({
    ApiClient? apiClient,
    bool force = true,
    bool retryQuarantined = true,
  }) async {
    final client = apiClient ?? _registeredApiClient;
    if (client == null) return;
    _registeredApiClient = client;
    _bindApiClientCircuitBreaker(client);
    if (isRateLimited || client.isRateLimited) {
      _isAuthPaused = true;
      _reconnectBackoffTimer?.cancel();
      _reconnectBackoffTimer = null;
      return;
    }
    final hasPendingWork =
        getPendingMutations(includeQuarantined: retryQuarantined).isNotEmpty;
    if (_isAuthPaused && _isSessionExpired) {
      if (!force && _requiresManualAuthRecovery) {
        debugPrint(
          '[SyncService] Skipping background flushOutbox while awaiting manual Kith ID recovery.',
        );
        return;
      }
      if (hasPendingWork || force) {
        final healed = await _attemptSilentSessionHeal(
          client,
          proactiveEvenWithOpaqueToken: true,
        );
        if (!healed) return;
      } else {
        return;
      }
    } else if (hasPendingWork) {
      final shouldHealProactively =
          _authService != null ||
          client.authToken == null ||
          client.authToken!.isEmpty ||
          isJwtTokenExpired(client.authToken);
      if (shouldHealProactively) {
        final ok = await _attemptSilentSessionHeal(
          client,
          proactiveEvenWithOpaqueToken: _authService != null,
        );
        if (!ok) return;
      }
    }
    await flushQueue(client, force: force, retryQuarantined: retryQuarantined);
  }

  Future<void> flushQueue(
    ApiClient apiClient, {
    bool force = false,
    bool retryQuarantined = false,
  }) async {
    _registeredApiClient = apiClient;
    _bindApiClientCircuitBreaker(apiClient);
    if (isSyncPaused || apiClient.isRateLimited) {
      debugPrint('[SyncService] Skipping flushQueue while auth-paused or rate-limited.');
      return;
    }
    return runWithTripLock('__outbox_queue__', () async {
      if (isSyncPaused || apiClient.isRateLimited) {
        return;
      }
      if (apiClient.authToken == null ||
          apiClient.authToken!.isEmpty ||
          isJwtTokenExpired(apiClient.authToken)) {
        final healed = await _attemptSilentSessionHeal(apiClient);
        if (!healed && (isSyncPaused || apiClient.isRateLimited)) {
          return;
        }
      }
      final activeUser = _storage.getSavedUser();
      final activeUserId = activeUser?['id'] as String? ?? activeUser?['accountId'] as String?;
      final token = activeUser?['anonymousToken'] as String? ?? activeUser?['token'] as String?;
      if (token != null && token.isNotEmpty && (apiClient.authToken == null || apiClient.authToken!.isEmpty)) {
        apiClient.setAuthToken(token);
      }

      if (force || retryQuarantined) {
        await _promoteRetryableQuarantinedMutations(
          activeUserId: activeUserId,
          resetRetryCount: true,
        );
      }

      // Auto-adopt any mutations created on this device by earlier unassigned guest sessions
      if (activeUserId != null) {
        final allMutations = getAllMutations();
        bool queueChanged = false;
        for (int i = 0; i < allMutations.length; i++) {
          final m = allMutations[i];
          final isGuestOrUnassigned = m.userId == null ||
              m.userId!.isEmpty ||
              m.userId!.toLowerCase().contains('guest') ||
              m.userId!.toLowerCase().contains('unclaimed');
          if (m.originDeviceId == _storage.getDeviceId() && isGuestOrUnassigned && m.userId != activeUserId) {
            final payload = Map<String, dynamic>.from(m.payload);
            if (payload['userId'] == m.userId || payload['userId'] == null) {
              payload['userId'] = activeUserId;
            }
            if (payload['creatorId'] == m.userId || payload['creatorId'] == null) {
              payload['creatorId'] = activeUserId;
            }
            allMutations[i] = m.copyWith(
              userId: activeUserId,
              payload: payload,
            );
            queueChanged = true;
          }
        }
        if (queueChanged) {
          await _storage.saveMutationQueue(allMutations.map((m) => m.toJson()).toList());
        }
      }

      final actionableQueue = getPendingMutations(includeQuarantined: false)
          .where((m) => _isMutationOwnedOrRelayForUser(m, activeUserId))
          .toList()
        ..sort((a, b) {
          final pCmp = _topologicalMutationPriority(a.type)
              .compareTo(_topologicalMutationPriority(b.type));
          if (pCmp != 0) return pCmp;
          return a.createdAt.compareTo(b.createdAt);
        });
      final quarantinedQueue = getQuarantinedMutations()
          .where((m) => _isMutationOwnedOrRelayForUser(m, activeUserId))
          .toList();
      final int initialPendingCount = actionableQueue.length;
      final bool wasOfflineBeforeFlush =
          _wasOfflineInSession ||
          _currentStatus == SyncStatus.offline ||
          _currentStatus == SyncStatus.reconnecting;

      // Guard: Do not display "Sync in progress..." if there are no actionable operations!
      if (actionableQueue.isEmpty) {
        if (quarantinedQueue.isNotEmpty) {
          _setStatus(SyncStatus.error);
          _lastErrorMessage = '${quarantinedQueue.length} change${quarantinedQueue.length > 1 ? "s" : ""} could not be synced.';
        } else {
          _isAuthPaused = false;
          _isSessionExpired = false;
          _requiresManualAuthRecovery = false;
          _lastErrorMessage = null;
          _setStatus(SyncStatus.synced);
      await _recordLastSyncSuccess();
        }
        return;
      }

      _setStatus(SyncStatus.syncing);

      try {
        final now = DateTime.now();

        final blockedTripIds = <String>{};
        final completedMutationIds = <String>{};
        bool attemptedSessionRefresh = false;

        for (final mutation in actionableQueue) {
          final tId = mutation.tripId;

          // Multi-user safety: Skip mutations created by a different user account
          // unless received via authenticated P2P trip mesh for carrier upload.
          if (!_isMutationOwnedOrRelayForUser(mutation, activeUserId)) {
            continue;
          }

          // If trip is blocked due to prior failure in this cycle (unless forced by user), skip
          if (!force && tId != null && blockedTripIds.contains(tId)) {
            continue;
          }

          // Dependency check
          final pendingIds = actionableQueue.map((m) => m.id).toSet();
          final hasUnresolvedDependencies = mutation.dependsOn.any(
            (depId) =>
                pendingIds.contains(depId) &&
                !completedMutationIds.contains(depId),
          );
          if (hasUnresolvedDependencies) {
            continue;
          }

          // Jittered exponential backoff check
          if (!force &&
              mutation.lastAttemptAt != null &&
              mutation.retryCount > 0) {
            final backoffSeconds = min(30, pow(2, mutation.retryCount).toInt());
            final nextAllowed = mutation.lastAttemptAt!.add(
              Duration(seconds: backoffSeconds),
            );
            if (now.isBefore(nextAllowed)) {
              if (tId != null) blockedTripIds.add(tId);
              continue;
            }
          }

          // Skip if already ACKED in processed_mutations ledger
          if (_storage.isClientMutationProcessed(mutation.clientMutationId)) {
            completedMutationIds.add(mutation.id);
            await _ackAndPruneMutation(mutation);
            continue;
          }

          try {
            // State Machine: PENDING -> IN_FLIGHT -> ACKED (never delete before server ACK)
            await _markMutationInFlight(mutation.id);
            await _executeMutation(apiClient, mutation);
            completedMutationIds.add(mutation.id);
            _reconnectAttempt = 0;
            await _ackAndPruneMutation(mutation);

            if (mutation.type == MutationType.updateTripLifecycle &&
                tId != null) {
              final targetLifecycle =
                  mutation.payload['lifecycleState'] as String?;
              if (targetLifecycle == 'completed' ||
                  targetLifecycle == 'settled') {
                _promoteLocalTripLifecycle(tId, targetLifecycle!);
              }
            }
          } on NetworkException catch (_) {
            final deviceHasInternet = _connectivityService != null &&
                await _connectivityService!.refreshConnectivity(forceProbe: false);
            _lastErrorMessage = deviceHasInternet
                ? 'Backend warming up or temporarily unreachable. Retrying shortly.'
                : 'No internet connection. Changes saved locally.';
            await _updateMutationAttempt(
              mutation.id,
              mutation.retryCount + 1,
              errorMessage: _lastErrorMessage,
              syncState: SyncState.localPending,
            );
            if (tId != null) blockedTripIds.add(tId);
            if (deviceHasInternet) {
              _setStatus(SyncStatus.reconnecting);
              _scheduleReconnectFlushWithBackoff(apiClient);
            } else {
              _wasOfflineInSession = true;
              _setStatus(SyncStatus.offline);
            }
            break;
          } on AccountDeletedException catch (e) {
            debugPrint('[SyncService] Global account deletion encountered during flush: $e');
            await clearQueue();
            _setStatus(SyncStatus.error);
            break;
          } on ApiException catch (e) {
            if (e.code == 'ACCOUNT_DELETED' ||
                (e.message.toLowerCase().contains('account') &&
                    e.message.toLowerCase().contains('permanently deleted'))) {
              debugPrint('[SyncService] Global account deletion code encountered during flush: ${e.message}');
              await clearQueue();
              _setStatus(SyncStatus.error);
              break;
            }
            debugPrint(
              '[SyncService] Client error ${e.statusCode} for mutation ${mutation.id}: ${e.message}',
            );
            _lastErrorMessage = e.message;
            if (e.statusCode == 429) {
              debugPrint(
                '[SyncService] Rate limited (429). Pausing background sync retries.',
              );
              final retrySec = (e.details is Map &&
                      e.details['retryAfterSeconds'] is int)
                  ? (e.details['retryAfterSeconds'] as int)
                  : (apiClient.remainingRateLimitCooldown?.inSeconds ?? 60);
              pauseForRateLimit(
                Duration(seconds: retrySec < 1 ? 1 : retrySec),
                message: e.message,
              );
              await _updateMutationAttempt(
                mutation.id,
                mutation.retryCount,
                errorMessage: e.message,
                syncState: SyncState.localPending,
              );
              break;
            }
            if (e.statusCode == 401) {
              bool refreshedAndSucceeded = false;
              ApiException? retryApiError;

              // ApiClient already performs a single-flight silent refresh on 401 when wired.
              // Only invoke _sessionRefresher here if ApiClient did not already handle refresh.
              final apiAlreadyHandledRefresh = apiClient.onRefreshSession != null;
              if (!attemptedSessionRefresh &&
                  !apiAlreadyHandledRefresh &&
                  _sessionRefresher != null &&
                  !isRateLimited &&
                  !apiClient.isRateLimited) {
                attemptedSessionRefresh = true;
                bool refreshed = false;
                _isRefreshingSession = true;
                try {
                  refreshed = await _sessionRefresher!();
                } catch (_) {
                  refreshed = false;
                } finally {
                  _isRefreshingSession = false;
                }

                if (refreshed) {
                  final refreshedToken =
                      _storage.getSavedUser()?['anonymousToken'] as String? ??
                      _storage.getSavedUser()?['token'] as String?;
                  if (refreshedToken != null && refreshedToken.isNotEmpty) {
                    apiClient.setAuthToken(refreshedToken);
                  }
                  try {
                    await _executeMutation(apiClient, mutation);
                    completedMutationIds.add(mutation.id);
                    _reconnectAttempt = 0;
                    _isAuthPaused = false;
                    _isSessionExpired = false;
                    _lastErrorMessage = null;
                    await _ackAndPruneMutation(mutation);
                    if (mutation.type == MutationType.updateTripLifecycle &&
                        tId != null) {
                      final targetLifecycle =
                          mutation.payload['lifecycleState'] as String?;
                      if (targetLifecycle == 'completed' ||
                          targetLifecycle == 'settled') {
                        _promoteLocalTripLifecycle(tId, targetLifecycle!);
                      }
                    }
                    refreshedAndSucceeded = true;
                  } on NetworkException catch (_) {
                    final deviceHasInternet = _connectivityService != null &&
                        await _connectivityService!.refreshConnectivity(
                          forceProbe: false,
                        );
                    _lastErrorMessage = deviceHasInternet
                        ? 'Backend warming up or temporarily unreachable. Retrying shortly.'
                        : 'No internet connection. Changes saved locally.';
                    await _updateMutationAttempt(
                      mutation.id,
                      mutation.retryCount + 1,
                      errorMessage: _lastErrorMessage,
                      syncState: SyncState.localPending,
                    );
                    if (tId != null) blockedTripIds.add(tId);
                    if (deviceHasInternet) {
                      _setStatus(SyncStatus.reconnecting);
                      _scheduleReconnectFlushWithBackoff(apiClient);
                    } else {
                      _wasOfflineInSession = true;
                      _setStatus(SyncStatus.offline);
                    }
                    break;
                  } on ApiException catch (retryEx) {
                    retryApiError = retryEx;
                  }
                }
              }

              if (refreshedAndSucceeded) {
                continue;
              }

              if (retryApiError != null && retryApiError.statusCode != 401) {
                _lastErrorMessage = retryApiError.message;
                await _updateMutationAttempt(
                  mutation.id,
                  mutation.retryCount + 1,
                  errorMessage: retryApiError.message,
                  syncState: retryApiError.statusCode >= 500
                      ? SyncState.localPending
                      : SyncState.failed,
                );
                if (tId != null) blockedTripIds.add(tId);
                if (retryApiError.statusCode >= 500) {
                  _setStatus(SyncStatus.reconnecting);
                  break;
                }
                continue;
              }

              debugPrint(
                '[SyncService] Authentication expired (401). Pausing sync queue.',
              );
              _isSessionExpired = true;
              _isAuthPaused = true;
              _requiresManualAuthRecovery =
                  _authService != null && _authService!.requiresManualAuthRecovery;
              _reconnectBackoffTimer?.cancel();
              _reconnectBackoffTimer = null;
              _reconnectAttempt = 0;
              _lastErrorMessage = _requiresManualAuthRecovery
                  ? 'Your session has expired. Sign in or restore with your Kith ID to synchronize your changes.'
                  : 'Your session has expired. Sign in again to synchronize your changes.';
              _setStatus(SyncStatus.error);
              await _updateMutationAttempt(
                mutation.id,
                mutation.retryCount,
                errorMessage: 'Session expired. Please sign in again.',
                syncState: SyncState.localPending,
              );
              break;
            } else if (e.statusCode >= 500) {
              debugPrint(
                '[SyncService] Server error ${e.statusCode} for mutation ${mutation.id}. Pausing sync with exponential backoff.',
              );
              await _updateMutationAttempt(
                mutation.id,
                mutation.retryCount + 1,
                errorMessage: 'Kith servers temporarily unavailable (${e.statusCode}). Will retry.',
                syncState: SyncState.localPending,
              );
              if (tId != null) blockedTripIds.add(tId);
              _setStatus(SyncStatus.reconnecting);
              break;
            } else if (e.statusCode == 409 ||
                e.message.toLowerCase().contains('already processed') ||
                e.message.toLowerCase().contains('already exists')) {
              // Already resolved conflict / duplicate -> mark ACKED safely
              completedMutationIds.add(mutation.id);
              await _ackAndPruneMutation(mutation);
            } else if (e.statusCode == 410) {
              // Permanently deleted / tombstoned on server -> prune obsolete row cleanly
              debugPrint(
                '[SyncService] Pruning permanently deleted mutation ${mutation.id} (410): ${e.message}',
              );
              completedMutationIds.add(mutation.id);
              await removeMutation(mutation.id);
            } else if (e.statusCode == 403 &&
                mutation.type == MutationType.updateTripLifecycle) {
              // Unauthorized lifecycle transition by non-creator: Drop mutation and revert local trip state to active
              debugPrint(
                '[SyncService] Dropping unauthorized lifecycle mutation ${mutation.id} (403): ${e.message}',
              );
              completedMutationIds.add(mutation.id);
              await removeMutation(mutation.id);
              if (tId != null) {
                _promoteLocalTripLifecycle(tId, 'active');
              }
            } else if (e.statusCode == 404 &&
                (mutation.type == MutationType.deleteExpense ||
                    mutation.type == MutationType.deletePersonalExpense ||
                    mutation.type == MutationType.deletePersonalDebt ||
                    mutation.type == MutationType.deleteJourneyMoment ||
                    mutation.type == MutationType.removeMember)) {
              completedMutationIds.add(mutation.id);
              await removeMutation(mutation.id);
            } else if (e.statusCode == 404 &&
                mutation.type == MutationType.updateExpense &&
                (e.message.toLowerCase().contains('expense not found') ||
                 e.message.toLowerCase().contains('not found'))) {
              // CASE A / SELF-HEALING: The expense exists locally (or in mutation payload)
              // but does not exist on the server. Safely create it remotely using its original stable ID!
              bool expenseHealed = false;
              if (tId != null) {
                try {
                  final expensePayload = Map<String, dynamic>.from(mutation.payload);
                  final expenseId = expensePayload['id'] as String? ??
                      expensePayload['expenseId'] as String? ??
                      mutation.id;
                  expensePayload['id'] = expenseId;

                  // First check if it was intentionally deleted/tombstoned locally
                  if (!_storage.isExpenseTombstoned(tId, expenseId)) {
                    // Enrich payload from local storage if fields are missing
                    final localExpenses = _storage.getSavedExpenses(tId);
                    final localMatch = localExpenses.where((exp) =>
                        (exp['id'] as String? ?? exp['expenseId'] as String?) == expenseId).firstOrNull;
                    if (localMatch != null) {
                      for (final entry in localMatch.entries) {
                        expensePayload.putIfAbsent(entry.key, () => entry.value);
                      }
                    }
                    if (expensePayload['amountInPaise'] != null) {
                      expensePayload['amountInPaise'] = (expensePayload['amountInPaise'] as num).toInt();
                    }
                    if (expensePayload['title'] == null || (expensePayload['title'] as String).trim().isEmpty) {
                      expensePayload['title'] = 'Expense';
                    }
                    await apiClient.postWithHeaders(
                      '/trips/$tId/expenses',
                      body: expensePayload,
                      headers: {'X-Idempotency-Key': mutation.clientMutationId},
                    );
                    completedMutationIds.add(mutation.id);
                    await _ackAndPruneMutation(mutation);
                    expenseHealed = true;
                  } else {
                    // CASE C: The expense was intentionally deleted locally. Acknowledge safely!
                    completedMutationIds.add(mutation.id);
                    await _ackAndPruneMutation(mutation);
                    expenseHealed = true;
                  }
                } catch (createErr) {
                  debugPrint('[SyncService] Failed to auto-create missing expense on server: $createErr');
                  if (createErr is ApiException && createErr.statusCode == 409) {
                    completedMutationIds.add(mutation.id);
                    await _ackAndPruneMutation(mutation);
                    expenseHealed = true;
                  } else if (createErr is ApiException && createErr.statusCode == 404 &&
                      (createErr.message.toLowerCase().contains('trip not found') ||
                       createErr.message.toLowerCase().contains('not found'))) {
                    completedMutationIds.add(mutation.id);
                    await removeMutation(mutation.id);
                    expenseHealed = true;
                  }
                }
              }
              if (!expenseHealed) {
                _lastErrorMessage = e.message;
                await _updateMutationAttempt(
                  mutation.id,
                  mutation.retryCount + 1,
                  errorMessage: e.message,
                  syncState: SyncState.failed,
                );
                if (tId != null) blockedTripIds.add(tId);
              }
            } else if (e.statusCode == 404 &&
                (e.message.toLowerCase().contains('trip not found') ||
                 e.message.toLowerCase().contains('not found'))) {
              // Self-healing: Trip is missing on server! Re-create trip on server and retry
              // ONLY if the trip still exists locally; otherwise prune obsolete outbox row.
              final tripId = mutation.tripId;
              final localTripExists = tripId != null &&
                  _storage.getSavedTrips().any((t) => t['id'] == tripId);
              if (!localTripExists) {
                debugPrint(
                  '[SyncService] Pruning stale mutation ${mutation.id} (404): trip $tripId no longer exists locally.',
                );
                completedMutationIds.add(mutation.id);
                await removeMutation(mutation.id);
              } else {
                bool autoHealed = false;
                final healed = await _ensureTripOnServer(apiClient, tripId);
                if (healed) {
                  try {
                    await _executeMutation(apiClient, mutation);
                    completedMutationIds.add(mutation.id);
                    await _ackAndPruneMutation(mutation);
                    autoHealed = true;
                  } catch (_) {}
                }
                if (!autoHealed) {
                  _lastErrorMessage = e.message;
                  await _updateMutationAttempt(
                    mutation.id,
                    mutation.retryCount + 1,
                    errorMessage: e.message,
                    syncState: SyncState.failed,
                  );
                  if (tId != null) blockedTripIds.add(tId);
                }
              }
            } else {
              final msgLower = e.message.toLowerCase();
              final isMembershipError = (e.statusCode == 400 || e.statusCode == 422 || e.statusCode == 403) &&
                  (msgLower.contains('payer member') ||
                   msgLower.contains('split participant') ||
                   msgLower.contains('member not found') ||
                   msgLower.contains('not part of this trip') ||
                   msgLower.contains('is not in this trip') ||
                   msgLower.contains('not a member'));

              // Self-healing: Member or trip out of sync on server. Re-push trip & members and retry!
              bool autoHealed = false;
              if (isMembershipError && tId != null) {
                final healed = await _ensureTripOnServer(apiClient, tId);
                if (healed) {
                  try {
                    await _executeMutation(apiClient, mutation);
                    completedMutationIds.add(mutation.id);
                    await _ackAndPruneMutation(mutation);
                    autoHealed = true;
                  } catch (_) {}
                }
              }

              if (!autoHealed) {
                _lastErrorMessage = e.message;
                final isMaxRetryExceeded = mutation.retryCount >= 5 && (e.statusCode == 400 || e.statusCode == 422);

                if (isMembershipError || isMaxRetryExceeded) {
                  debugPrint(
                    '[SyncService] Quarantining mutation ${mutation.id} due to ${isMembershipError ? "member-ID divergence" : "max retries exceeded"}: ${e.message}',
                  );
                  await _updateMutationAttempt(
                    mutation.id,
                    mutation.retryCount + 1,
                    errorMessage: e.message,
                    syncState: SyncState.quarantined,
                  );
                  // CRITICAL: Do NOT add tId to blockedTripIds so independent trip operations can proceed!
                } else {
                  // Record failure reason and retry with backoff, NEVER silently drop financial mutations!
                  await _updateMutationAttempt(
                    mutation.id,
                    mutation.retryCount + 1,
                    errorMessage: e.message,
                    syncState: SyncState.failed,
                  );
                  if (tId != null) blockedTripIds.add(tId);
                }
              }
            }
          } catch (e) {
            debugPrint(
              '[SyncService] Unexpected error on mutation ${mutation.id}: $e',
            );
            _lastErrorMessage = e.toString();
            await _updateMutationAttempt(
              mutation.id,
              mutation.retryCount + 1,
              errorMessage: e.toString(),
              syncState: SyncState.failed,
            );
            if (tId != null) blockedTripIds.add(tId);
            _setStatus(SyncStatus.error);
            break;
          }
        }

        final remainingActionable = getPendingMutations(includeQuarantined: false)
            .where((m) => _isMutationOwnedOrRelayForUser(m, activeUserId))
            .toList();
        final remainingQuarantined = getQuarantinedMutations()
            .where((m) => _isMutationOwnedOrRelayForUser(m, activeUserId))
            .toList();

        if (remainingActionable.isEmpty) {
          _isAuthPaused = false;
          _isSessionExpired = false;
          _requiresManualAuthRecovery = false;
          _lastErrorMessage = null;
          if (remainingQuarantined.isNotEmpty) {
            _setStatus(SyncStatus.error);
            _lastErrorMessage = '${remainingQuarantined.length} change${remainingQuarantined.length > 1 ? "s" : ""} could not be synced.';
          } else {
            _reconnectAttempt = 0;
            _setStatus(SyncStatus.synced);
            await _recordLastSyncSuccess();
            if (completedMutationIds.isNotEmpty) {
              final flushedTripIds = actionableQueue
                  .where((m) => completedMutationIds.contains(m.id) && m.tripId != null && m.tripId!.isNotEmpty)
                  .map((m) => m.tripId!)
                  .toSet();
              for (final tid in flushedTripIds) {
                try {
                  await pullTripDelta(tid, apiClient: apiClient);
                } catch (pullErr) {
                  debugPrint('[SyncService] Post-flush delta pull notice ($tid): $pullErr');
                }
              }
              _eventBus?.emit(OutboxSyncedEvent(syncedCount: completedMutationIds.length));
            }
            if (wasOfflineBeforeFlush && initialPendingCount > 0 && completedMutationIds.isNotEmpty) {
              _showBackOnlineSyncedToast();
            } else {
              _wasOfflineInSession = false;
            }
          }
        } else if (_currentStatus != SyncStatus.offline &&
            _currentStatus != SyncStatus.error &&
            _currentStatus != SyncStatus.reconnecting) {
          if (completedMutationIds.isNotEmpty) {
            _setStatus(SyncStatus.pending);
          } else if (force || blockedTripIds.isNotEmpty || remainingActionable.any((m) => m.retryCount > 0)) {
            // Keep retrying/pruning stale outbox rows silently in the background
            // without surfacing noisy error banners when online.
            _lastErrorMessage = null;
            _setStatus(SyncStatus.pending);
          } else {
            _setStatus(SyncStatus.pending);
          }
        }
      } finally {
        // Per-trip lock releases in runWithTripLock
      }
    });
  }

  Future<bool> _ensureTripOnServer(ApiClient apiClient, String tripId) async {
    final trips = _storage.getSavedTrips();
    final tripJson = trips.where((t) => t['id'] == tripId).firstOrNull;
    if (tripJson == null) return false;

    final user = _storage.getSavedUser();
    final accountId =
        user?['accountId'] as String? ?? user?['id'] as String? ?? 'guest_acc';

    // 1. Sync to Supabase directly
    if (_cloudSync.isAvailable) {
      try {
        await _cloudSync.syncTrip(tripJson, accountId: accountId);
      } catch (_) {}
    }

    // 2. Post to API backend
    try {
      final members = (tripJson['members'] as List<dynamic>? ?? []);
      final friendNames = members
          .where((m) => m is Map && m['role'] != 'creator')
          .map((m) => (m as Map)['displayName']?.toString() ?? '')
          .where((name) => name.isNotEmpty)
          .toList();

      final payload = {
        'id': tripJson['id'],
        'name': tripJson['name'],
        'description': tripJson['description'],
        'emoji': tripJson['emoji'] ?? '✈️',
        'coverGradientIndex': tripJson['coverGradientIndex'] ?? 0,
        'currencyCode': tripJson['currencyCode'] ?? 'INR',
        'tripMode': tripJson['tripMode'] ?? 'split_only',
        'inviteCode': tripJson['inviteCode'],
        'p2pTripSecret': tripJson['p2pTripSecret'] ?? tripJson['p2p_trip_secret'],
        'p2p_trip_secret': tripJson['p2pTripSecret'] ?? tripJson['p2p_trip_secret'],
        'initialFriendNames': friendNames,
        'members': members,
      };

      try {
        await apiClient.post('/trips', body: payload);
      } on ApiException catch (e) {
        if (e.statusCode != 409) {
          rethrow;
        }
        // 409 Conflict: trip already exists on server, proceed to synchronize members
      }

      // Re-push members to guarantee all participant IDs exist on server
      for (final m in members) {
        if (m is Map) {
          try {
            final mUid = m['userId']?.toString() ?? '';
            final hasRealUid = mUid.isNotEmpty &&
                !mUid.startsWith('unclaimed_') &&
                !mUid.startsWith('virtual_');
            final isClaimed = m['isClaimed'] == true;
            final isExplicitVirtual = m['isVirtual'] == true || m['isVirtualMember'] == true;
            final isVirtual = isExplicitVirtual && !hasRealUid && !isClaimed;

            await apiClient.post('/trips/$tripId/members', body: {
              'tripId': tripId,
              'id': m['id'],
              'userId': m['userId'],
              'displayName': m['displayName'],
              'claimToken': m['claimToken'],
              'isVirtual': isVirtual,
              'isClaimed': !isVirtual,
              'status': isVirtual ? 'unclaimed' : 'claimed',
            });
          } catch (_) {}
        }
      }

      return true;
    } catch (e) {
      debugPrint('[SyncService] Failed to auto-heal trip $tripId on server: $e');
      return false;
    }
  }

  /// Pulls the latest canonical state/delta for [tripId] from the cloud,
  /// merges expenses via [ExpenseMerge] (preserving soft-delete tombstones),
  /// merges settlements & canonical members, updates the local sync cursor,
  /// and recomputes the deterministic [LedgerReconciliationSnapshot].
  Future<LedgerReconciliationSnapshot?> pullTripDelta(
    String tripId, {
    ApiClient? apiClient,
    int? lastSyncedVersion,
  }) async {
    final client = apiClient ?? _registeredApiClient;
    if (client == null ||
        isSyncPaused ||
        client.isRateLimited ||
        tripId.trim().isEmpty) {
      return null;
    }

    final cursorKey = 'kith_trip_rev_$tripId';
    final sinceRev = lastSyncedVersion ?? _storage.getInt(cursorKey) ?? 0;

    final res = await client.get(
      '/trips/$tripId',
      queryParams: {'sinceRevision': sinceRev},
    );
    if (res is! Map<String, dynamic>) return null;

    final serverTripMap = res['trip'] is Map
        ? Map<String, dynamic>.from(res['trip'] as Map)
        : Map<String, dynamic>.from(res);

    // 1. Merge canonical trip metadata & members (preserving canonical member.id)
    final trips = _storage.getSavedTrips();
    final existingIdx = trips.indexWhere((t) => t['id'] == tripId);
    Trip canonicalTrip;
    final serverTrip = Trip.fromJson(serverTripMap);
    if (existingIdx != -1) {
      final localTrip = Trip.fromJson(trips[existingIdx]);
      final merged = localTrip.mergeWithDetailed(serverTrip);
      canonicalTrip = merged.mergedTrip;
      trips[existingIdx] = canonicalTrip.toJson();
      if (merged.memberIdMap.isNotEmpty) {
        await _storage.translateMemberIds(
          tripId: tripId,
          translationMap: merged.memberIdMap,
        );
      }
    } else {
      canonicalTrip = serverTrip;
      trips.insert(0, canonicalTrip.toJson());
    }
    await _storage.saveTrips(trips);

    // 1b. Apply any remote merged-member tombstones atomically to local expenses/splits/settlements
    for (final m in canonicalTrip.members) {
      if (m.isMerged &&
          m.mergedIntoMemberId != null &&
          m.mergedIntoMemberId!.isNotEmpty) {
        await _storage.mergeTripMemberAtomic(
          tripId: tripId,
          sourceMemberId: m.id,
          canonicalMemberId: m.mergedIntoMemberId!,
        );
      }
    }

    // 2. Pull and merge expenses via ExpenseMerge (respecting soft-delete tombstones)
    List<Map<String, dynamic>> serverExpensesRaw = const [];
    if (res['expenses'] is List) {
      serverExpensesRaw = (res['expenses'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } else {
      try {
        final expRes = await client.get(
          '/trips/$tripId/expenses',
          queryParams: {'includeDeleted': true, 'sinceRevision': sinceRev},
        );
        if (expRes is List) {
          serverExpensesRaw = expRes
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        } else if (expRes is Map && expRes['expenses'] is List) {
          serverExpensesRaw = (expRes['expenses'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      } catch (_) {}
    }

    if (serverExpensesRaw.isNotEmpty) {
      final localExpenses = _storage
          .getSavedExpenses(tripId)
          .map(Expense.fromJson)
          .toList();
      final serverExpenses = serverExpensesRaw.map(Expense.fromJson).toList();
      final tombstonedIds = _storage
          .getDeletedExpenseTombstones(tripId)
          .keys
          .toSet();
      final mergeOutcome = mergeAuthoritativeExpenses(
        localExpenses: localExpenses,
        serverExpenses: serverExpenses,
        pendingDeletedIds: const <String>{},
        pendingUpserts: const <String, Expense>{},
        tombstonedIds: tombstonedIds,
      );
      await _storage.saveExpenses(
        tripId,
        mergeOutcome.expenses.map((e) => e.toJson()).toList(),
      );
      for (final exp in mergeOutcome.expenses) {
        if (exp.isDeleted) {
          await _storage.markExpenseTombstoned(tripId, exp.id);
        }
      }
    }

    // 3. Merge settlements if returned in trip payload
    if (res['settlements'] is List) {
      final serverSettlements = (res['settlements'] as List)
          .whereType<Map>()
          .map((s) => Map<String, dynamic>.from(s))
          .toList();
      final localSettlements = _storage.getSavedTripSettlements(tripId);
      final byId = <String, Map<String, dynamic>>{
        for (final s in localSettlements)
          if (s['id'] != null) s['id'].toString(): Map<String, dynamic>.from(s),
      };
      for (final s in serverSettlements) {
        final sid = s['id']?.toString();
        if (sid != null && sid.isNotEmpty) {
          byId[sid] = s;
        }
      }
      await _storage.saveTripSettlements(tripId, byId.values.toList());
    }

    // 4. Advance revision cursor & recompute deterministic ledger fingerprint
    final serverRev = (serverTripMap['revision'] as num?)?.toInt();
    if (serverRev != null && serverRev > sinceRev) {
      await _storage.setInt(cursorKey, serverRev);
    }

    final snapshot = DeterministicLedgerReconciler.reconcileRawMaps(
      members: canonicalTrip.members,
      rawExpenses: _storage.getSavedExpenses(tripId),
      rawSettlements: _storage.getSavedTripSettlements(tripId),
    );
    _eventBus?.emit(TripUpdatedEvent(trip: canonicalTrip));
    return snapshot;
  }

  /// Authoritative incremental Delta Cloud reconciliation using Supabase.
  /// Fetches only changes that occurred after the last sync cursor to protect Supabase Free Tier.
  Future<TripSyncReport> reconcileWithCloud(
    String accountId, {
    ApiClient? apiClient,
  }) async {
    if (isSyncPaused) {
      return TripSyncReport(
        tripId: accountId,
        timestamp: DateTime.now(),
        sources: const [],
        totalChangesSent: 0,
        totalChangesReceived: 0,
        pendingChangesCount: pendingCount,
        isFullySynced: false,
        errorMessage: _lastErrorMessage,
        outcome: SyncOperationOutcome.skipped,
      );
    }
    _setStatus(SyncStatus.syncing);
    final sources = <SyncSourceResult>[];
    int totalSent = 0;
    int totalReceived = 0;

    try {
      // 1. Flush pending mutations first
      if (apiClient != null) {
        await flushQueue(apiClient);
      }

      // 2. Fetch change events using PostgreSQL serialized monotonic sequence RPC
      final lastSeq = _storage.getInt('kith_last_sync_seq_$accountId') ?? 0;
      final syncEvents = await _cloudSync.fetchSyncEvents(
        accountId: accountId,
        lastSeq: lastSeq,
      );

      if (syncEvents.isNotEmpty) {
        int maxSeq = lastSeq;
        final workingTrips = Map<String, Map<String, dynamic>>.fromEntries(
          _storage.getSavedTrips().map((t) => MapEntry(t['id'] as String, t)),
        );
        final workingExpensesByTrip =
            <String, Map<String, Map<String, dynamic>>>{};
        final workingSettlementsByTrip =
            <String, Map<String, Map<String, dynamic>>>{};
        final workingPE = Map<String, Map<String, dynamic>>.fromEntries(
          _storage.getSavedPersonalExpenses().map(
            (pe) => MapEntry(pe['id'] as String, pe),
          ),
        );
        final workingPD = Map<String, Map<String, dynamic>>.fromEntries(
          _storage.getSavedPersonalDebts().map(
            (pd) => MapEntry(pd['id'] as String, pd),
          ),
        );
        final tombstonesToAdd = <Map<String, String>>[];

        for (final ev in syncEvents) {
          final seq = (ev['seq'] as num?)?.toInt() ?? 0;
          if (seq > maxSeq) maxSeq = seq;

          final table = ev['table_name'] as String?;
          final action = ev['action'] as String?;
          final recordId = ev['record_id'] as String?;
          final tripId = ev['trip_id'] as String?;
          final rawPayload = ev['payload'];
          final payload = rawPayload is Map
              ? Map<String, dynamic>.from(rawPayload)
              : <String, dynamic>{};

          if (table == 'trips' && recordId != null) {
            if (action == 'DELETE') {
              workingTrips.remove(recordId);
            } else if (payload.isNotEmpty) {
              final existingJson = workingTrips[recordId];
              if (existingJson != null) {
                final localTrip = Trip.fromJson(existingJson);
                final remoteTrip = Trip.fromJson(payload);
                final mergeResult = localTrip.mergeWithDetailed(remoteTrip);
                workingTrips[recordId] = mergeResult.mergedTrip.toJson();
                if (mergeResult.memberIdMap.isNotEmpty) {
                  await _storage.translateMemberIds(
                    tripId: recordId,
                    translationMap: mergeResult.memberIdMap,
                  );
                }
              } else {
                workingTrips[recordId] = payload;
              }
            }
          } else if (table == 'expenses' &&
              tripId != null &&
              recordId != null) {
            workingExpensesByTrip.putIfAbsent(
              tripId,
              () => Map.fromEntries(
                _storage
                    .getSavedExpenses(tripId)
                    .map((e) => MapEntry(e['id'] as String, e)),
              ),
            );
            if (action == 'DELETE') {
              workingExpensesByTrip[tripId]!.remove(recordId);
              tombstonesToAdd.add({'tripId': tripId, 'expenseId': recordId});
            } else if (payload.isNotEmpty) {
              final pendingForExpense = getPendingMutationsForTrip(tripId).any((m) {
                final entityId = (m.payload['id'] ?? m.payload['expenseId'])?.toString();
                return entityId == recordId &&
                    (m.type == MutationType.addExpense ||
                        m.type == MutationType.updateExpense ||
                        m.type == MutationType.deleteExpense);
              });
              final existing = workingExpensesByTrip[tripId]![recordId];
              final localUpdated = DateTime.tryParse(existing?['updatedAt']?.toString() ?? '') ??
                  DateTime.fromMillisecondsSinceEpoch(0);
              final remoteUpdated = DateTime.tryParse(
                    payload['updatedAt']?.toString() ?? payload['updated_at']?.toString() ?? '',
                  ) ??
                  DateTime.fromMillisecondsSinceEpoch(0);
              final tombstoned = _storage.isExpenseTombstoned(tripId, recordId);
              if (!pendingForExpense && !tombstoned && (existing == null || !localUpdated.isAfter(remoteUpdated))) {
                workingExpensesByTrip[tripId]![recordId] = payload;
              }
            }
          } else if (table == 'settlements' &&
              tripId != null &&
              recordId != null) {
            workingSettlementsByTrip.putIfAbsent(
              tripId,
              () => Map.fromEntries(
                _storage
                    .getSavedTripSettlements(tripId)
                    .map((s) => MapEntry(s['id'] as String, s)),
              ),
            );
            if (action == 'DELETE') {
              workingSettlementsByTrip[tripId]!.remove(recordId);
            } else if (payload.isNotEmpty) {
              workingSettlementsByTrip[tripId]![recordId] = payload;
            }
          } else if (table == 'personal_expenses' && recordId != null) {
            if (action == 'DELETE') {
              workingPE.remove(recordId);
            } else if (payload.isNotEmpty) {
              workingPE[recordId] = payload;
            }
          } else if (table == 'personal_debts' && recordId != null) {
            if (action == 'DELETE') {
              workingPD.remove(recordId);
            } else if (payload.isNotEmpty) {
              workingPD[recordId] = payload;
            }
          }
        }

        // Apply entire event page atomically before advancing cursor
        final commitOk = await _storage.commitAtomicMutationBatch(
          updatedTrips: workingTrips.values.toList(),
          updatedExpensesByTrip: workingExpensesByTrip.map(
            (k, v) => MapEntry(k, v.values.toList()),
          ),
          updatedSettlementsByTrip: workingSettlementsByTrip.map(
            (k, v) => MapEntry(k, v.values.toList()),
          ),
          updatedPersonalExpenses: workingPE.values.toList(),
          updatedPersonalDebts: workingPD.values.toList(),
        );

        if (commitOk) {
          for (final t in tombstonesToAdd) {
            await _storage.markExpenseTombstoned(t['tripId']!, t['expenseId']!);
          }
          await _storage.setInt('kith_last_sync_seq_$accountId', maxSeq);
          totalReceived += syncEvents.length;
        } else {
          throw StateError(
            'Atomic commit failed for sync events batch up to seq $maxSeq',
          );
        }
      }

      // 3. Fallback / Cold Start Bootstrap:
      // Keyset pagination delta changes run ONLY when lastSeq == 0 AND syncEvents.isEmpty
      // (e.g. cold start on an older backend or when event changelog has not been initialized).
      // Once lastSeq > 0, an empty syncEvents simply means "zero new changes", NOT a fallback!
      final shouldRunColdStartFallback = (lastSeq == 0 && syncEvents.isEmpty);

      if (shouldRunColdStartFallback) {
        final rawCursor = _storage.getString(
          'kith_last_sync_cursor_$accountId',
        );
        final cursor = rawCursor != null && rawCursor.isNotEmpty
            ? (DateTime.tryParse(rawCursor) ??
                  DateTime.now().subtract(const Duration(days: 30)))
            : DateTime.now().subtract(const Duration(days: 30));

        final activeTrips = _storage
            .getSavedTrips()
            .map((t) => t['id'] as String)
            .toList();
        final deltas = await _cloudSync.fetchDeltaChanges(
          accountId: accountId,
          sinceCursor: cursor,
          activeTripIds: activeTrips,
        );

        // Reconcile modified trips with Non-Destructive Safe Union Merge
        final modifiedTrips =
            deltas['modifiedTrips'] as List<Map<String, dynamic>>? ?? [];
        if (modifiedTrips.isNotEmpty) {
          final existingTrips = _storage.getSavedTrips();
          final tripMap = {for (final t in existingTrips) t['id']: t};
          for (final t in modifiedTrips) {
            if (t['is_deleted'] == true) {
              tripMap.remove(t['id']);
            } else {
              final existingJson = tripMap[t['id']];
              if (existingJson != null) {
                final localTrip = Trip.fromJson(existingJson);
                final remoteTrip = Trip.fromJson(t);
                final mergeResult = localTrip.mergeWithDetailed(remoteTrip);
                tripMap[t['id']] = mergeResult.mergedTrip.toJson();
                if (mergeResult.memberIdMap.isNotEmpty) {
                  await _storage.translateMemberIds(
                    tripId: t['id'] as String,
                    translationMap: mergeResult.memberIdMap,
                  );
                }
              } else {
                tripMap[t['id']] = t;
              }
            }
          }
          await _storage.saveTrips(tripMap.values.toList());
          totalReceived += modifiedTrips.length;
        }

        // Reconcile modified expenses
        final modifiedExpenses =
            deltas['modifiedExpenses'] as List<Map<String, dynamic>>? ?? [];
        for (final exp in modifiedExpenses) {
          final tripId = exp['trip_id'] as String? ?? exp['tripId'] as String?;
          if (tripId != null && tripId.isNotEmpty) {
            final existingExp = _storage.getSavedExpenses(tripId);
            final expId = exp['id'] as String;
            final isDeleted =
                exp['is_deleted'] == true || exp['isDeleted'] == true;
            existingExp.removeWhere((e) => e['id'] == expId);
            if (!isDeleted) {
              existingExp.insert(0, exp);
            }
            await _storage.saveExpenses(tripId, existingExp);
            totalReceived++;
          }
        }

        // Reconcile modified settlements
        final modifiedSettlements =
            deltas['modifiedSettlements'] as List<Map<String, dynamic>>? ?? [];
        for (final stl in modifiedSettlements) {
          final tripId = stl['trip_id'] as String? ?? stl['tripId'] as String?;
          if (tripId != null && tripId.isNotEmpty) {
            final existingStl = _storage.getSavedTripSettlements(tripId);
            final stlId = stl['id'] as String;
            final isDeleted =
                stl['is_deleted'] == true || stl['isDeleted'] == true;
            existingStl.removeWhere((s) => s['id'] == stlId);
            if (!isDeleted) {
              existingStl.insert(0, stl);
            }
            await _storage.saveTripSettlements(tripId, existingStl);
            totalReceived++;
          }
        }

        // Reconcile modified personal expenses
        final modifiedPE =
            deltas['modifiedPersonalExpenses'] as List<Map<String, dynamic>>? ??
            [];
        if (modifiedPE.isNotEmpty) {
          final existingPE = _storage.getSavedPersonalExpenses();
          final peMap = {for (final pe in existingPE) pe['id']: pe};
          for (final pe in modifiedPE) {
            if (pe['is_deleted'] == true) {
              peMap.remove(pe['id']);
            } else {
              peMap[pe['id']] = pe;
            }
          }
          await _storage.savePersonalExpenses(peMap.values.toList());
          totalReceived += modifiedPE.length;
        }

        // Reconcile modified personal debts
        final modifiedPD =
            deltas['modifiedPersonalDebts'] as List<Map<String, dynamic>>? ??
            [];
        if (modifiedPD.isNotEmpty) {
          final existingPD = _storage.getSavedPersonalDebts();
          final pdMap = {for (final pd in existingPD) pd['id']: pd};
          for (final pd in modifiedPD) {
            if (pd['is_deleted'] == true) {
              pdMap.remove(pd['id']);
            } else {
              pdMap[pd['id']] = pd;
            }
          }
          await _storage.savePersonalDebts(pdMap.values.toList());
          totalReceived += modifiedPD.length;
        }

        // Advance server sync cursor accurately
        final serverTsStr = deltas['latestServerTimestamp'] as String?;
        final nextCursor = serverTsStr != null && serverTsStr.isNotEmpty
            ? DateTime.tryParse(serverTsStr) ??
                  DateTime.now().subtract(const Duration(seconds: 2))
            : DateTime.now().subtract(const Duration(seconds: 2));
        await _storage.setString(
          'kith_last_sync_cursor_$accountId',
          nextCursor.toIso8601String(),
        );
      }

      _setStatus(SyncStatus.synced);
      await _recordLastSyncSuccess();

      sources.add(
        SyncSourceResult(
          name: 'Kith Authoritative Cloud (Supabase)',
          type: SyncSourceType.cloud,
          status: 'synced',
          changesSent: totalSent,
          changesReceived: totalReceived,
          isSuccess: true,
        ),
      );
    } catch (e) {
      debugPrint('[SyncService] Cloud reconciliation notice: $e');
      _setStatus(SyncStatus.error);
      sources.add(
        SyncSourceResult(
          name: 'Kith Authoritative Cloud (Supabase)',
          type: SyncSourceType.cloud,
          status: 'failed',
          errorMessage: e.toString(),
          isSuccess: false,
        ),
      );
    }

    final hasSuccess = sources.any((s) => s.isSuccess);
    final hasFailure = sources.any((s) => !s.isSuccess);
    final finalOutcome = (hasSuccess && !hasFailure)
        ? SyncOperationOutcome.success
        : (hasSuccess && hasFailure)
        ? SyncOperationOutcome.partial
        : SyncOperationOutcome.failed;

    return TripSyncReport(
      tripId: 'all_trips',
      timestamp: DateTime.now(),
      sources: sources,
      totalChangesSent: totalSent,
      totalChangesReceived: totalReceived,
      pendingChangesCount: pendingCount,
      isFullySynced: pendingCount == 0,
      outcome: finalOutcome,
    );
  }

  void _promoteLocalTripLifecycle(String tripId, String targetLifecycle) {
    try {
      final trips = _storage.getSavedTrips();
      final idx = trips.indexWhere((t) => t['id'] == tripId);
      if (idx != -1) {
        trips[idx] = {
          ...trips[idx],
          'lifecycleState': targetLifecycle,
          'completedAt':
              targetLifecycle == 'completed' || targetLifecycle == 'settled'
              ? (trips[idx]['completedAt'] ?? DateTime.now().toIso8601String())
              : trips[idx]['completedAt'],
        };
        _storage.saveTrips(trips);
      }
    } catch (_) {}
  }

  Future<void> _executeMutation(
    ApiClient apiClient,
    SyncMutation mutation,
  ) async {
    final payload = mutation.payload;
    final user = _storage.getSavedUser();
    final accountId =
        user?['accountId'] as String? ?? user?['id'] as String? ?? 'guest_acc';

    // Supabase is a best-effort mirror. Outbox acknowledgement depends on the API push below.
    if (_cloudSync.isAvailable) {
      try {
        switch (mutation.type) {
          case MutationType.createTrip:
          case MutationType.joinTrip:
await _cloudSync.syncTrip(payload, accountId: accountId);
            break;
          case MutationType.addMember:
          case MutationType.renameMember:
          case MutationType.removeMember:
          case MutationType.convertMemberToVirtual:
          case MutationType.mergeVirtualMember:
            final tId = mutation.payload['tripId'] as String?;
            if (tId != null) {
              final tripJson = _storage
                  .getSavedTrips()
                  .where((t) => t['id'] == tId)
                  .firstOrNull;
              if (tripJson != null) {
await _cloudSync.syncTrip(
                  tripJson,
                  accountId: accountId,
                );
              }
            }
            break;
          case MutationType.deleteTrip:
            break;
          case MutationType.addExpense:
          case MutationType.updateExpense:
          case MutationType.transferExpenseCustody:
await _cloudSync.syncExpense(payload, accountId: accountId);
            break;
          case MutationType.recordExpensePartialPayment:
            await _cloudSync.syncExpensePartialPayment(payload);
            final expenseUpdated = payload['expenseUpdated'];
            if (expenseUpdated is Map) {
              await _cloudSync.syncExpense(
                Map<String, dynamic>.from(expenseUpdated),
                accountId: accountId,
              );
            }
            break;
          case MutationType.deleteExpense:
            final tripId = mutation.payload['tripId'] as String? ?? '';
            final expenseId =
                payload['id'] as String? ??
                payload['expenseId'] as String? ??
                '';
            if (expenseId.isNotEmpty) {
await _cloudSync.markExpenseDeleted(expenseId, tripId);
            }
            break;
          case MutationType.recordTripSettlement:
          case MutationType.confirmTripSettlement:
          case MutationType.disputeTripSettlement:
          case MutationType.submitSettlementProof:
await _cloudSync.syncSettlement(payload, accountId: accountId);
            break;
          case MutationType.createPersonalExpense:
          case MutationType.updatePersonalExpense:
await _cloudSync.syncPersonalExpense(payload, accountId: accountId);
            break;
          case MutationType.createPersonalDebt:
          case MutationType.updatePersonalDebt:
          case MutationType.recordPersonalRepayment:
await _cloudSync.syncPersonalDebt(payload, accountId: accountId);
            break;
          default:
            break;
        }
      } catch (e) {
        debugPrint('[SyncService] Direct Supabase push notice: $e');
      }
    }

    // The Node API is the read path for trips and expenses. A Supabase mirror
    // write must not acknowledge the outbox until that API accepts the change.
    await _pushToSecondaryApi(apiClient, mutation);
  }

  Future<void> _pushToSecondaryApi(
    ApiClient apiClient,
    SyncMutation mutation,
  ) async {
    final payload = stripStaleAuthFields(mutation.payload);
    switch (mutation.type) {
      case MutationType.createTrip:
        await apiClient.post('/trips', body: payload);
        break;

      case MutationType.joinTrip:
        await apiClient.post('/trips/join', body: payload);
        break;

      case MutationType.addMember:
        final tripId = mutation.payload['tripId'] as String;
        final res = await apiClient.post('/trips/$tripId/members', body: payload);
        if (res is Map<String, dynamic>) {
          final serverTrip = Trip.fromJson(res);
          final trips = _storage.getSavedTrips().map((j) => Trip.fromJson(j)).toList();
          final idx = trips.indexWhere((t) => t.id == tripId);
          if (idx != -1) {
            final mergeResult = trips[idx].mergeWithDetailed(serverTrip);
            trips[idx] = mergeResult.mergedTrip;
            await _storage.saveTrips(trips.map((t) => t.toJson()).toList());
            if (mergeResult.memberIdMap.isNotEmpty) {
              await _storage.translateMemberIds(
                tripId: tripId,
                translationMap: mergeResult.memberIdMap,
              );
            }
          }
        }
        break;

      case MutationType.renameMember:
        final tripId = mutation.payload['tripId'] as String;
        final memberId =
            payload['memberId'] as String? ?? payload['id'] as String;
        await apiClient.patch(
          '/trips/$tripId/members/$memberId',
          body: payload,
        );
        break;

      case MutationType.removeMember:
        final tripId = mutation.payload['tripId'] as String;
        final memberId =
            payload['memberId'] as String? ?? payload['id'] as String;
        await apiClient.delete('/trips/$tripId/members/$memberId');
        break;

      case MutationType.deleteTrip:
        final tripId = mutation.payload['tripId'] as String;
        await apiClient.deleteWithOptions(
          '/trips/$tripId',
          body: {
            'clientMutationId': mutation.clientMutationId,
            'client_mutation_id': mutation.clientMutationId,
          },
        );
        break;

      case MutationType.convertMemberToVirtual:
        final tripId = mutation.payload['tripId'] as String;
        if (mutation.payload['isLeaveTrip'] == true) {
          await apiClient.post(
            '/trips/$tripId/leave',
            body: {
              'clientMutationId': mutation.clientMutationId,
              'client_mutation_id': mutation.clientMutationId,
            },
          );
          break;
        }
        final memberId = payload['memberId']?.toString() ?? '';
        await apiClient.post('/trips/$tripId/members/$memberId/convert-virtual');
        break;

      case MutationType.mergeVirtualMember:
        final tripId = mutation.payload['tripId'] as String;
        final sourceMemberId =
            payload['sourceMemberId']?.toString() ?? '';
        final canonicalMemberId =
            payload['targetMemberId']?.toString() ??
            payload['canonicalMemberId']?.toString() ??
            '';
        final opId = payload['operationId']?.toString() ?? mutation.clientMutationId;
        final res = await apiClient.post(
          '/trips/$tripId/members/merge',
          body: {
            'sourceMemberId': sourceMemberId,
            'canonicalMemberId': canonicalMemberId,
            'targetMemberId': canonicalMemberId,
            'operationId': opId,
          },
        );
        await _storage.mergeTripMemberAtomic(
          tripId: tripId,
          sourceMemberId: sourceMemberId,
          canonicalMemberId: canonicalMemberId,
        );
        if (res is Map<String, dynamic>) {
          final serverTrip = Trip.fromJson(res);
          final trips = _storage.getSavedTrips().map((j) => Trip.fromJson(j)).toList();
          final idx = trips.indexWhere((t) => t.id == tripId);
          if (idx != -1) {
            trips[idx] = trips[idx].mergeWithDetailed(serverTrip).mergedTrip;
            await _storage.saveTrips(trips.map((t) => t.toJson()).toList());
          }
        }
        break;

      case MutationType.updateTripLifecycle:
        final tripId = mutation.tripId ?? (mutation.payload['tripId'] as String?) ?? '';
        await apiClient.patch('/trips/$tripId/lifecycle', body: payload);
        break;

      case MutationType.addExpense:
      case MutationType.updateExpense:
        final tripId = mutation.tripId ?? (mutation.payload['tripId'] as String?) ?? 'general';
        final expensePayload = Map<String, dynamic>.from(payload)
          ..['clientMutationId'] = mutation.clientMutationId
          ..['client_mutation_id'] = mutation.clientMutationId
          ..['idempotencyKey'] = mutation.clientMutationId;

        // Dynamic member ID self-healing: rewrite any merged or translated member IDs in payload
        final tripJson = _storage.getSavedTrips().where((t) => t['id'] == tripId).firstOrNull;
        if (tripJson != null) {
          final members = tripJson['members'] as List<dynamic>? ?? [];
          final translationMap = <String, String>{};
          for (final m in members) {
            if (m is Map) {
              final mergedInto = m['mergedIntoMemberId'] ?? m['merged_into_member_id'];
              final mId = m['id']?.toString();
              if (mergedInto != null && mId != null && mergedInto != mId) {
                translationMap[mId] = mergedInto.toString();
              }
            }
          }
          if (translationMap.isNotEmpty) {
            final oldPaidBy = expensePayload['paidById']?.toString() ?? expensePayload['paid_by_id']?.toString();
            if (oldPaidBy != null && translationMap.containsKey(oldPaidBy)) {
              expensePayload['paidById'] = translationMap[oldPaidBy];
            }
            if (expensePayload['splits'] is List) {
              final splitsList = (expensePayload['splits'] as List).map((s) {
                if (s is Map) {
                  final sMap = Map<String, dynamic>.from(s);
                  final mId = sMap['memberId']?.toString() ?? sMap['member_id']?.toString();
                  if (mId != null && translationMap.containsKey(mId)) {
                    sMap['memberId'] = translationMap[mId];
                  }
                  return sMap;
                }
                return s;
              }).toList();
              expensePayload['splits'] = splitsList;
            }
          }
        }

        if (mutation.type == MutationType.addExpense) {
          await apiClient.post('/trips/$tripId/expenses', body: expensePayload);
        } else {
          final expenseId =
              expensePayload['id'] as String? ?? expensePayload['expenseId'] as String? ?? mutation.id;
          await apiClient.put(
            '/trips/$tripId/expenses/$expenseId',
            body: expensePayload,
          );
        }
        break;

      case MutationType.transferExpenseCustody:
        final tripId = mutation.tripId ?? (mutation.payload['tripId'] as String?) ?? '';
        final expenseId =
            payload['expenseId']?.toString() ??
            payload['id']?.toString() ??
            '';
        final targetMemberId =
            payload['targetMemberId']?.toString() ??
            payload['newCustodianMemberId']?.toString() ??
            payload['remainingCustodianMemberId']?.toString() ??
            '';
        if (tripId.isNotEmpty && expenseId.isNotEmpty && targetMemberId.isNotEmpty) {
          await apiClient.patch(
            '/trips/$tripId/expenses/$expenseId/custody',
            body: {
              'targetMemberId': targetMemberId,
              'newCustodianMemberId': targetMemberId,
              'clientMutationId': mutation.clientMutationId,
              'client_mutation_id': mutation.clientMutationId,
            },
          );
        }
        break;

      case MutationType.recordExpensePartialPayment:
        final tripId = mutation.tripId ?? (mutation.payload['tripId'] as String?) ?? '';
        final expenseId = payload['expenseId']?.toString() ?? payload['expense_id']?.toString() ?? '';
        if (tripId.isNotEmpty && expenseId.isNotEmpty) {
          final body = Map<String, dynamic>.from(payload)
            ..remove('expenseUpdated')
            ..['clientMutationId'] = mutation.clientMutationId
            ..['client_mutation_id'] = mutation.clientMutationId
            ..['idempotencyKey'] = mutation.clientMutationId;
          await apiClient.post(
            '/trips/$tripId/expenses/$expenseId/partial-payments',
            body: body,
          );
        }
        break;

      case MutationType.deleteExpense:
        final tripId = mutation.tripId ?? (mutation.payload['tripId'] as String?) ?? 'general';
        final expenseId =
            payload['id'] as String? ?? payload['expenseId'] as String? ?? mutation.id;
        await apiClient.deleteWithOptions(
          '/trips/$tripId/expenses/$expenseId',
          body: {
            'clientMutationId': mutation.clientMutationId,
            'client_mutation_id': mutation.clientMutationId,
          },
          headers: {'X-Idempotency-Key': mutation.clientMutationId},
        );
        break;

      case MutationType.createPersonalExpense:
        await apiClient.post('/personal/expenses', body: payload);
        break;

      case MutationType.updatePersonalExpense:
        final expenseId =
            payload['id'] as String? ?? payload['expenseId'] as String;
        await apiClient.put('/personal/expenses/$expenseId', body: payload);
        break;

      case MutationType.deletePersonalExpense:
        final expenseId =
            payload['id'] as String? ?? payload['expenseId'] as String;
        await apiClient.delete('/personal/expenses/$expenseId');
        break;

      case MutationType.createPersonalDebt:
        await apiClient.post('/personal/debts', body: payload);
        break;

      case MutationType.updatePersonalDebt:
        final debtId = payload['debtId'] as String? ?? payload['id'] as String;
        await apiClient.put('/personal/debts/$debtId', body: payload);
        break;

      case MutationType.recordPersonalRepayment:
        final debtId = payload['debtId'] as String? ?? payload['id'] as String;
        await apiClient.post(
          '/personal/debts/$debtId/repayments',
          body: payload,
        );
        break;

      case MutationType.deletePersonalDebt:
        final debtId = payload['debtId'] as String? ?? payload['id'] as String;
        await apiClient.delete('/personal/debts/$debtId');
        break;

      case MutationType.setPersonalBudget:
        final category = payload['category'] as String;
        await apiClient.post('/personal/budgets/$category', body: payload);
        break;

      case MutationType.createJourneyMoment:
        final tripId = mutation.payload['tripId'] as String;
        final momentPayload = mutation.payload.containsKey('moment')
            ? mutation.payload['moment'] as Map<String, dynamic>
            : payload;
        await apiClient.post('/trips/$tripId/moments', body: momentPayload);
        break;

      case MutationType.deleteJourneyMoment:
        final tripId = mutation.payload['tripId'] as String;
        final momentId =
            payload['id'] as String? ?? payload['momentId'] as String;
        await apiClient.delete('/trips/$tripId/moments/$momentId');
        break;

      case MutationType.recordTripSettlement:
        final tripId = mutation.payload['tripId'] as String? ?? mutation.tripId;
        if (tripId != null && tripId.isNotEmpty) {
          final body = Map<String, dynamic>.from(payload)
            ..['clientMutationId'] = mutation.clientMutationId
            ..['client_mutation_id'] = mutation.clientMutationId
            ..['idempotencyKey'] = mutation.clientMutationId;
          await apiClient.post('/trips/$tripId/settlements', body: body);
        }
        break;

      case MutationType.confirmTripSettlement:
        final tripId = mutation.payload['tripId'] as String? ?? mutation.tripId;
        final settlementId =
            payload['id'] as String? ?? payload['settlementId'] as String?;
        if (tripId != null && tripId.isNotEmpty && settlementId != null && settlementId.isNotEmpty) {
          await apiClient.post(
            '/trips/$tripId/settlements/$settlementId/confirm',
            body: payload,
          );
        }
        break;

      case MutationType.disputeTripSettlement:
        final tripId = mutation.payload['tripId'] as String? ?? mutation.tripId;
        final settlementId =
            payload['id'] as String? ?? payload['settlementId'] as String?;
        if (tripId != null && tripId.isNotEmpty && settlementId != null && settlementId.isNotEmpty) {
          await apiClient.post(
            '/trips/$tripId/settlements/$settlementId/dispute',
            body: payload,
          );
        }
        break;

      case MutationType.submitSettlementProof:
        final tripId = mutation.payload['tripId'] as String? ?? mutation.tripId;
        final settlementId =
            payload['id'] as String? ?? payload['settlementId'] as String?;
        if (tripId != null && tripId.isNotEmpty && settlementId != null && settlementId.isNotEmpty) {
          await apiClient.post(
            '/trips/$tripId/settlements/$settlementId/proof',
            body: payload,
          );
        }
        break;
    }
  }

  /// Attaches a realtime client to automatically trigger local queue flush when sync is requested.
  void attachRealtimeClient(
    RealtimeClient realtimeClient, {
    ApiClient? apiClient,
  }) {
    _realtimeSubscription?.cancel();
    _realtimeSubscription = realtimeClient.events.listen((event) {
      if (event.type == 'trip_sync_requested') {
        if (apiClient != null && !isSyncPaused && !apiClient.isRateLimited) {
          flushQueue(apiClient, force: true);
        }
      }
    });
  }

  /// Checks real internet reachability, flushes all pending `mutation_outbox`
  /// records to the backend, pulls the latest trip/expense deltas, and persists
  /// `lastSyncedAt` in SharedPreferences on success.
  Future<TripSyncReport> syncNow({
    ApiClient? apiClient,
    bool retryQuarantined = true,
  }) async {
    final client = apiClient ?? _registeredApiClient;
    if (client != null) {
      _registeredApiClient = client;
    }

    if (_connectivityService != null) {
      final reachable = await _connectivityService!.ensureOnline(forceProbe: true);
      if (!reachable) {
        _setStatus(SyncStatus.offline);
        return TripSyncReport(
          tripId: 'all_trips',
          timestamp: DateTime.now(),
          sources: const [
            SyncSourceResult(
              name: 'Cloud PostgreSQL',
              type: SyncSourceType.cloud,
              status: 'offline',
              errorMessage: 'No internet connection',
              isSuccess: false,
            ),
          ],
          totalChangesSent: 0,
          totalChangesReceived: 0,
          pendingChangesCount: pendingCount,
          isFullySynced: false,
          errorMessage: 'No internet connection. Changes are saved locally.',
          outcome: SyncOperationOutcome.failed,
        );
      }
    }

    _setStatus(SyncStatus.syncing);
    final beforePending = pendingCount;
    try {
      if (client != null) {
        await flushOutbox(
          apiClient: client,
          force: true,
          retryQuarantined: retryQuarantined,
        );
      }

      final activeUser = _storage.getSavedUser();
      final accountId =
          activeUser?['accountId'] as String? ?? activeUser?['id'] as String?;

      TripSyncReport? cloudReport;
      if (!isSyncPaused &&
          !_isSessionExpired &&
          !(client?.isRateLimited ?? false)) {
        if (accountId != null && accountId.isNotEmpty && _cloudSync.isAvailable) {
          cloudReport = await reconcileWithCloud(accountId, apiClient: client);
        } else if (client != null) {
          final trips = _storage.getSavedTrips();
          for (final t in trips) {
            final tid = t['id']?.toString();
            if (tid != null && tid.isNotEmpty) {
              try {
                await pullTripDelta(tid, apiClient: client);
              } catch (_) {}
            }
          }
        }
      }

      final afterPending = pendingCount;
      final sent = (beforePending - afterPending).clamp(0, beforePending);
      final received = cloudReport?.totalChangesReceived ?? 0;

      if (afterPending == 0 &&
          !_isSessionExpired &&
          !_isAuthPaused &&
          _lastErrorMessage == null) {
        _requiresManualAuthRecovery = false;
        _setStatus(SyncStatus.synced);
        await _recordLastSyncSuccess();
      } else if (_isSessionExpired ||
          _isAuthPaused ||
          _requiresManualAuthRecovery ||
          isRateLimited) {
        _setStatus(SyncStatus.error);
      } else if (afterPending > 0) {
        _setStatus(SyncStatus.pending);
      }

      return TripSyncReport(
        tripId: 'all_trips',
        timestamp: DateTime.now(),
        sources: cloudReport?.sources ??
            [
              SyncSourceResult(
                name: 'Cloud PostgreSQL',
                type: SyncSourceType.cloud,
                status: (_isSessionExpired || _isAuthPaused) ? 'auth_required' : 'synced',
                isSuccess: afterPending == 0 && !_isSessionExpired && !_isAuthPaused,
                errorMessage: _lastErrorMessage,
              ),
            ],
        totalChangesSent: sent,
        totalChangesReceived: received,
        pendingChangesCount: afterPending,
        isFullySynced: afterPending == 0 &&
            !_isSessionExpired &&
            !_isAuthPaused &&
            _lastErrorMessage == null,
        errorMessage: _lastErrorMessage,
        outcome: (afterPending == 0 &&
                !_isSessionExpired &&
                !_isAuthPaused &&
                _lastErrorMessage == null)
            ? SyncOperationOutcome.success
            : (sent > 0
                ? SyncOperationOutcome.partial
                : SyncOperationOutcome.failed),
      );
    } catch (e) {
      _lastErrorMessage = e.toString();
      _setStatus(SyncStatus.error);
      return TripSyncReport(
        tripId: 'all_trips',
        timestamp: DateTime.now(),
        sources: [
          SyncSourceResult(
            name: 'Cloud PostgreSQL',
            type: SyncSourceType.cloud,
            status: 'failed',
            errorMessage: e.toString(),
            isSuccess: false,
          ),
        ],
        totalChangesSent: 0,
        totalChangesReceived: 0,
        pendingChangesCount: pendingCount,
        isFullySynced: false,
        errorMessage: e.toString(),
        outcome: SyncOperationOutcome.failed,
      );
    }
  }

  void dispose() {
    stopPeriodicSync();
    _backOnlineBannerTimer?.cancel();
    _statusDebounceTimer?.cancel();
    for (final timer in _postWriteTimers.values) {
      timer.cancel();
    }
    _postWriteTimers.clear();
    for (final completer in _postWriteCompleters.values) {
      if (!completer.isCompleted) completer.complete();
    }
    _postWriteCompleters.clear();
    if (_connectivityListener != null && _connectivityService != null) {
      _connectivityService!.removeListener(_connectivityListener!);
    }
    _authRestoredSub?.cancel();
    _realtimeSubscription?.cancel();
    _statusController.close();
    _backOnlineController.close();
    _nearbySyncController.close();
    _outboxCountController.close();
    _lastSyncController.close();
    _syncProgressController.close();
  }
}

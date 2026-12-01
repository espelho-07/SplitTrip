import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/events/app_event_bus.dart';
import '../../core/events/app_events.dart';
import '../../core/network/api_client.dart';
import '../../core/services/connectivity_service.dart';
import '../../domain/engine/deterministic_ledger_reconciler.dart';
import '../services/local_storage_service.dart';
import '../services/sync_service.dart';
import 'ble_gatt_sync_layer.dart';
import 'mutual_qr_reconciliation_service.dart';
import 'nearby_lan_auto_layer.dart';
import 'sync_cascade_stage.dart';
import 'trip_sync_security_guard.dart';

/// Central 4-layer participant-aware cascade offline sync orchestrator for Kith.
///
/// Automatically inspects joined trip participants via [TripSyncSecurityGuard]:
///
/// - **Solo / Virtual-Only trips (`hasOtherRealDevices == false`):**
///   All nearby peer layers (Layer 1 BLE, Layer 2 LAN/Nearby, Layer 3 Hotspot,
///   Layer 4 QR) are completely bypassed to preserve battery and eliminate noisy
///   P2P prompts. Changes route solely through Cloud Backup ([cloudBackupOnly]
///   when offline, [synced] when online).
///
/// - **Multi-Device Shared trips (`hasOtherRealDevices == true`, 2+ real devices):**
///   Full 4-layer cascade active:
///   1. **Layer 1 — BLE GATT mesh** (signed + sealed envelope)
///   2. **Layer 2 — mDNS/LAN auto** (8s timeout)
///   3. **Layer 3 — Guided hotspot** ([InlineNearbySyncCard] + signed HTTP/WS)
///   4. **Layer 4 — QR code fallback** ([OfflineQrSyncSheet] signed envelope)
///   5. **Parallel cloud flush** on connectivity restore.
class CascadeOfflineSyncOrchestrator extends ChangeNotifier {
  final BleGattSyncLayer _bleLayer;
  final NearbyLanAutoLayer _lanLayer;
  final SyncService _syncService;
  final ConnectivityService _connectivity;
  final LocalStorageService _storage;
  final AppEventBus? _eventBus;
  final MutualQrReconciliationService? _customMutualQrService;

  late final MutualQrReconciliationService mutualQrService =
      _customMutualQrService ??
      MutualQrReconciliationService(
        storage: _storage,
        syncService: _syncService,
        eventBus: _eventBus,
      );

  final StreamController<SyncCascadeStage> _stageController =
      StreamController<SyncCascadeStage>.broadcast();

  StreamSubscription<AppEvent>? _eventBusSub;

  SyncCascadeStage _stage = SyncCascadeStage.idle;
  String? _activeTripId;
  String? _activeUserId;
  String? _activeDeviceId;
  ApiClient? _activeApiClient;
  String? _lastSyncedPeer;
  String? _lastSyncMethod;
  String? _lastLedgerFingerprint;
  LedgerReconciliationSnapshot? _lastLedgerSnapshot;
  bool _isRunning = false;
  bool _hasOtherRealDevices = false;
  int _realJoinedMembersCount = 0;

  Timer? _retryTimer;

  SyncCascadeStage get stage => _stage;
  String? get lastSyncedPeer => _lastSyncedPeer;
  String? get lastSyncMethod => _lastSyncMethod;
  String? get lastLedgerFingerprint => _lastLedgerFingerprint;
  LedgerReconciliationSnapshot? get lastLedgerSnapshot => _lastLedgerSnapshot;
  Stream<SyncCascadeStage> get stageStream => _stageController.stream.distinct();
  bool get isActive => _isRunning;
  bool get hasOtherRealDevices => _hasOtherRealDevices;
  int get realJoinedMembersCount => _realJoinedMembersCount;
  bool get isCloudBackupOnly => !_hasOtherRealDevices;

  CascadeOfflineSyncOrchestrator({
    required BleGattSyncLayer bleLayer,
    required NearbyLanAutoLayer lanLayer,
    required SyncService syncService,
    required ConnectivityService connectivity,
    required LocalStorageService storage,
    AppEventBus? eventBus,
    MutualQrReconciliationService? mutualQrService,
  })  : _bleLayer = bleLayer,
        _lanLayer = lanLayer,
        _syncService = syncService,
        _connectivity = connectivity,
        _storage = storage,
        _eventBus = eventBus,
        _customMutualQrService = mutualQrService {
    _connectivity.addListener(_onConnectivityChanged);
    _subscribeToEventBus();
  }

  void _subscribeToEventBus() {
    if (_eventBus == null) return;
    _eventBusSub = _eventBus.on<AppEvent>().listen((event) {
      if (!_isRunning || _activeTripId == null) return;
      if (event is TripUpdatedEvent && event.trip.id == _activeTripId) {
        unawaited(refreshParticipants(updatedTripJson: event.trip.toJson()));
      } else if (event is TripJoinedEvent && event.trip.id == _activeTripId) {
        unawaited(refreshParticipants(updatedTripJson: event.trip.toJson()));
      } else if (event is MeshSyncCompletedEvent && event.tripId == _activeTripId) {
        refreshLedgerFingerprint(
          event.tripId,
          _lastSyncMethod ?? 'Nearby',
        );
      } else if ((event is ExpenseCreatedEvent && event.tripId == _activeTripId) ||
          (event is ExpenseUpdatedEvent && event.tripId == _activeTripId) ||
          (event is ExpenseDeletedEvent && event.tripId == _activeTripId) ||
          (event is SettlementRecordedEvent && event.tripId == _activeTripId)) {
        refreshLedgerFingerprint(_activeTripId);
      }
    });
  }

  // ── Public API ─────────────────────────────────────────────────────────────

  /// Starts participant-aware sync orchestration for [tripId].
  ///
  /// Rejects and remains idle if the current user is not an authenticated member
  /// of [tripId]. For solo/virtual-only trips (`hasOtherRealDevices == false`),
  /// bypasses BLE/LAN/Hotspot/QR completely and uses cloud backup only.
  Future<void> start({
    required String tripId,
    required String deviceId,
    required String userId,
    ApiClient? apiClient,
  }) async {
    if (_isRunning && _activeTripId == tripId) {
      await refreshParticipants();
      return;
    }

    final TripSyncCredentials creds;
    try {
      creds = TripSyncSecurityGuard.assertTripMembershipAndSecret(
        storage: _storage,
        tripId: tripId,
        userId: userId,
      );
    } on InvalidTripSyncSignatureException catch (e) {
      debugPrint('[CascadeSync] Aborted start for unauthorized trip: $e');
      _clearActiveSession();
      _setStage(SyncCascadeStage.idle);
      return;
    }

    _activeTripId = tripId;
    _activeUserId = creds.userId;
    _activeDeviceId = deviceId;
    _activeApiClient = apiClient;
    _isRunning = true;

    _updateParticipantCounts(creds.tripJson, currentUserId: creds.userId);
    refreshLedgerFingerprint(tripId);
    await _evaluateSyncMode();
  }

  /// Recomputes and publishes the latest canonical `LEDGER-XXXXXX` fingerprint
  /// and [LedgerReconciliationSnapshot] for [tripId] (defaults to active trip).
  String? refreshLedgerFingerprint([
    String? tripId,
    String? syncMethod,
    bool notify = true,
  ]) {
    final targetId = tripId ?? _activeTripId;
    if (targetId == null || targetId.isEmpty) return null;
    final snap = TripSyncSecurityGuard.computeTripLedgerSnapshot(
      storage: _storage,
      tripId: targetId,
    );
    final changed =
        _lastLedgerFingerprint != snap.fingerprint ||
        (syncMethod != null && _lastSyncMethod != syncMethod);
    _lastLedgerSnapshot = snap;
    _lastLedgerFingerprint = snap.fingerprint;
    if (syncMethod != null) {
      _lastSyncMethod = syncMethod;
    }
    if (notify && changed) {
      notifyListeners();
    }
    return snap.fingerprint;
  }

  /// Re-evaluates trip members (for example, when a second real user joins a
  /// previously solo/virtual trip) and automatically upgrades to the full
  /// 4-layer cascade when `realJoinedMembersCount >= 2`.
  Future<void> refreshParticipants({
    Map<String, dynamic>? updatedTripJson,
  }) async {
    if (!_isRunning || _activeTripId == null) return;

    Map<String, dynamic>? tripJson = updatedTripJson;
    if (tripJson == null) {
      final trips = _storage.getSavedTrips();
      final match = trips.firstWhere(
        (t) => t['id']?.toString() == _activeTripId,
        orElse: () => const <String, dynamic>{},
      );
      if (match.isNotEmpty) tripJson = match;
    }
    if (tripJson == null || tripJson.isEmpty) return;

    final prevHasOther = _hasOtherRealDevices;
    final prevCount = _realJoinedMembersCount;
    _updateParticipantCounts(tripJson, currentUserId: _activeUserId);

    final changed =
        prevHasOther != _hasOtherRealDevices || prevCount != _realJoinedMembersCount;
    if (changed) {
      debugPrint(
        '[CascadeSync] Participants updated ($_activeTripId): '
        'realMembers=$_realJoinedMembersCount, hasOtherRealDevices=$_hasOtherRealDevices',
      );
      notifyListeners();
      await _evaluateSyncMode(forceCascadeRestart: !prevHasOther && _hasOtherRealDevices);
    }
  }

  /// Stops the cascade (call from [TripDetailView.dispose]).
  void stop() {
    _clearActiveSession();
    _setStage(SyncCascadeStage.idle);
  }

  /// Triggers an immediate Mobile Hotspot gateway + `/24` subnet sweep
  /// with bidirectional HTTP ledger sync.
  Future<NearbyLanSyncResult> scanHotspotAndSync({
    String? tripId,
    int? overridePort,
    List<String>? overrideHosts,
    void Function(String status)? onProgress,
  }) async {
    final targetTrip = tripId ?? _activeTripId;
    if (targetTrip == null || targetTrip.isEmpty) {
      return const NearbyLanSyncResult(
        success: false,
        timedOut: false,
        errorMessage: 'No active trip selected for hotspot sync.',
      );
    }

    _setStage(SyncCascadeStage.layer2NearbyLan);
    final result = await _lanLayer.scanHotspotAndSync(
      targetTrip,
      userId: _activeUserId,
      overridePort: overridePort,
      overrideHosts: overrideHosts,
      onProgress: onProgress,
    );

    if (result.success) {
      refreshLedgerFingerprint(targetTrip, 'Hotspot', false);
      if (result.ledgerFingerprint != null) {
        _lastLedgerFingerprint = result.ledgerFingerprint;
      }
      _lastSyncMethod = 'Hotspot';
      _setStage(SyncCascadeStage.synced);
      _eventBus?.emit(
        MeshSyncCompletedEvent(
          tripId: targetTrip,
          appliedCount: result.mutationsReceived,
        ),
      );
      notifyListeners();
    } else {
      _setStage(SyncCascadeStage.needsLocalNetworkAction);
    }
    return result;
  }

  /// Explicitly triggers Layer 4 QR sync UI from Layer 3 link.
  /// No-op when active on a solo/virtual-only trip (`hasOtherRealDevices == false`).
  void triggerQrSync() {
    if (_activeTripId != null && !_hasOtherRealDevices) {
      debugPrint(
        '[CascadeSync] Bypassing QR sync — solo/virtual-only trip uses cloud backup.',
      );
      return;
    }
    _setStage(SyncCascadeStage.layer4Qr);
  }

  /// Imports an incoming Layer 1 BLE GATT packet after HMAC + membership check.
  Future<BleGattSyncResult> importGattPacket(
    List<int> rawBytes, {
    String? expectedTripId,
  }) async {
    final result = await _bleLayer.receiveGattPayload(
      rawBytes,
      expectedTripId: expectedTripId ?? _activeTripId,
      currentUserId: _activeUserId,
    );
    if (result.success) {
      refreshLedgerFingerprint(
        expectedTripId ?? _activeTripId,
        'BLE',
        false,
      );
      if (_lastLedgerFingerprint == null && result.ledgerFingerprint != null) {
        _lastLedgerFingerprint = result.ledgerFingerprint;
      }
      _lastSyncMethod = 'BLE';
      _setStage(SyncCascadeStage.synced);
      notifyListeners();
    }
    return result;
  }

  /// Imports an incoming Layer 2/3 LAN or Hotspot envelope after HMAC +
  /// membership check.
  Future<NearbyLanSyncResult> importLanEnvelope(
    Map<String, dynamic> rawEnvelope, {
    String? expectedTripId,
    String? expectedLayer,
  }) async {
    final result = await _lanLayer.receiveSignedEnvelope(
      rawEnvelope,
      expectedTripId: expectedTripId ?? _activeTripId,
      currentUserId: _activeUserId,
      expectedLayer: expectedLayer,
    );
    if (result.success) {
      final method = expectedLayer == TripSyncSecurityGuard.layerHotspot
          ? 'Hotspot'
          : 'Nearby LAN';
      refreshLedgerFingerprint(
        expectedTripId ?? _activeTripId,
        method,
        false,
      );
      if (_lastLedgerFingerprint == null && result.ledgerFingerprint != null) {
        _lastLedgerFingerprint = result.ledgerFingerprint;
      }
      _lastSyncMethod = method;
      _setStage(SyncCascadeStage.synced);
      notifyListeners();
    }
    return result;
  }

  /// Verifies and imports a Layer 4 QR payload idempotently.
  ///
  /// Drops unsigned, tampered, cross-trip, or non-member payloads immediately
  /// before modifying SQLite.
  Future<ImportQrResult> importQrPayload(
    String encoded, {
    String? expectedTripId,
    String? currentUserId,
  }) async {
    try {
      final normalized = MutualQrReconciliationService.normalizeQrRawCode(encoded);
      if (normalized.startsWith(MutualQrReconciliationService.envelopePrefix)) {
        final outcome = await mutualQrService.importAndReconcileQrPayload(
          normalized,
          expectedTripId: expectedTripId ?? _activeTripId,
          currentUserId: currentUserId ?? _activeUserId,
        );
        _lastSyncMethod = 'QR';
        _lastLedgerSnapshot = outcome.snapshot;
        _lastLedgerFingerprint = outcome.localFingerprint;
        _setStage(SyncCascadeStage.synced);
        notifyListeners();
        return ImportQrResult(
          success: true,
          imported: outcome.appliedCount,
          duplicates: 0,
          ledgerFingerprint: outcome.localFingerprint,
        );
      }

      final verified = TripSyncSecurityGuard.decodeAndVerifyQrPayload(
        storage: _storage,
        encoded: encoded,
        expectedTripId: expectedTripId,
        currentUserId: currentUserId ?? _activeUserId,
      );

      int imported = 0;
      int duplicates = 0;

      for (final mutation in verified.mutations) {
        final existing = _syncService.getAllMutations().any(
          (m) => m.clientMutationId == mutation.clientMutationId,
        );

        if (existing) {
          duplicates++;
          continue;
        }

        final applied =
            await _syncService.applyRemoteP2PMutation(mutation, _storage);
        if (applied) {
          imported++;
        } else {
          duplicates++;
        }
      }

      final fp = refreshLedgerFingerprint(
        verified.envelope.tripId,
        'QR',
        false,
      );
      _lastSyncMethod = 'QR';
      _lastLedgerFingerprint = fp;

      debugPrint(
        '[CascadeSync] QR import verified (${verified.envelope.tripId}): '
        '$imported new, $duplicates duplicates ($fp).',
      );

      if (imported > 0) {
        _setStage(SyncCascadeStage.synced);
      } else {
        notifyListeners();
      }

      return ImportQrResult(
        success: true,
        imported: imported,
        duplicates: duplicates,
        ledgerFingerprint: fp,
      );
    } on InvalidTripSyncSignatureException catch (e) {
      debugPrint('[CascadeSync] QR security rejection: $e');
      return ImportQrResult(
        success: false,
        isSecurityRejection: true,
        errorMessage: e.message,
      );
    } catch (e) {
      debugPrint('[CascadeSync] QR import error: $e');
      return ImportQrResult(success: false, errorMessage: e.toString());
    }
  }

  /// Builds an encrypted, HMAC-SHA256 signed QR payload for [tripId]'s pending
  /// mutations (`Base64(GZIP(SignedEnvelopeJSON))`).
  ///
  /// Throws [InvalidTripSyncSignatureException] if the current user is not an
  /// authenticated member of [tripId].
  String buildQrPayload(
    String tripId, {
    String? senderId,
    String? deviceId,
  }) {
    final pending = _syncService
        .getPendingMutations(includeQuarantined: false)
        .where((m) => m.tripId == tripId)
        .toList();

    return TripSyncSecurityGuard.encodeSignedQrPayload(
      storage: _storage,
      tripId: tripId,
      mutations: pending,
      senderId: senderId ?? _activeUserId,
      senderDeviceId: deviceId ?? _storage.getDeviceId(),
    );
  }

  // ── Internal mode evaluation & cascade ────────────────────────────────────

  void _updateParticipantCounts(
    Map<String, dynamic> tripJson, {
    String? currentUserId,
  }) {
    _realJoinedMembersCount = TripSyncSecurityGuard.countRealJoinedMembers(tripJson);
    _hasOtherRealDevices = TripSyncSecurityGuard.hasOtherRealDevices(
      tripJson,
      currentUserId: currentUserId,
    );
  }

  void _clearActiveSession() {
    _isRunning = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _activeTripId = null;
    _activeUserId = null;
    _activeDeviceId = null;
    _activeApiClient = null;
    _hasOtherRealDevices = false;
    _realJoinedMembersCount = 0;
    _lastSyncedPeer = null;
    _lastSyncMethod = null;
    _lastLedgerFingerprint = null;
    _lastLedgerSnapshot = null;
  }

  Future<void> _evaluateSyncMode({bool forceCascadeRestart = false}) async {
    if (!_isRunning || _activeTripId == null) return;

    // ── Solo / Virtual-Only Trip: bypass all nearby/P2P layers ─────────────
    if (!_hasOtherRealDevices) {
      _retryTimer?.cancel();
      _retryTimer = null;

      if (_connectivity.isOnline) {
        if (_syncService.isAuthPaused) {
          return;
        }
        if (_activeApiClient != null && _syncService.pendingCount > 0) {
          unawaited(_syncService.flushQueue(_activeApiClient!));
        }
        _setStage(SyncCascadeStage.synced);
      } else {
        _setStage(SyncCascadeStage.cloudBackupOnly);
      }
      return;
    }

    // ── Multi-Device Shared Trip: 4-Layer Cascade + Cloud Auto-Flush ────────
    if (_syncService.pendingCount == 0) {
      _setStage(SyncCascadeStage.idle);
      return;
    }

    if (_connectivity.isOnline) {
      if (_syncService.isAuthPaused) {
        return;
      }
      if (_activeApiClient != null && _syncService.pendingCount > 0) {
        unawaited(_syncService.flushQueue(_activeApiClient!));
      }
      _setStage(SyncCascadeStage.synced);
      return;
    }

    if (!forceCascadeRestart &&
        (_stage.isActive ||
            _stage == SyncCascadeStage.needsLocalNetworkAction ||
            _stage == SyncCascadeStage.layer4Qr)) {
      return;
    }

    await _runCascade(
      tripId: _activeTripId!,
      deviceId: _activeDeviceId ?? _storage.getDeviceId(),
      userId: _activeUserId ?? '',
    );
  }

  Future<void> _runCascade({
    required String tripId,
    required String deviceId,
    required String userId,
  }) async {
    if (!_isRunning || !_hasOtherRealDevices) return;

    // ── Layer 1: BLE GATT ──────────────────────────────────────────────────
    _setStage(SyncCascadeStage.layer1Ble);
    debugPrint('[CascadeSync] Layer 1: BLE GATT sync starting...');

    final bleResult = await _bleLayer.trySync(
      tripId: tripId,
      deviceId: deviceId,
      userId: userId,
    );

    if (!_isRunning || !_hasOtherRealDevices) return;

    if (bleResult.success) {
      _lastSyncedPeer = bleResult.peerDeviceId ?? 'BLE peer';
      refreshLedgerFingerprint(tripId, 'BLE', false);
      _lastLedgerFingerprint ??= bleResult.ledgerFingerprint;
      _lastSyncMethod = 'BLE';
      _setStage(SyncCascadeStage.synced);
      notifyListeners();
      debugPrint('[CascadeSync] Layer 1 success via BLE ($_lastLedgerFingerprint).');
      return;
    }

    if (!bleResult.shouldFallThrough) {
      debugPrint('[CascadeSync] Layer 1 halted cascade: ${bleResult.errorMessage}');
      _setStage(SyncCascadeStage.idle);
      return;
    }

    // ── Layer 2: mDNS/LAN auto ────────────────────────────────────────────
    _setStage(SyncCascadeStage.layer2NearbyLan);
    debugPrint('[CascadeSync] Layer 2: Nearby/LAN auto sync starting...');

    final lanResult = await _lanLayer.trySync(tripId, userId: userId);

    if (!_isRunning || !_hasOtherRealDevices) return;

    if (lanResult.success) {
      _lastSyncedPeer = lanResult.syncedPeerNames.isNotEmpty
          ? lanResult.syncedPeerNames.first
          : 'LAN peer';
      refreshLedgerFingerprint(tripId, 'Nearby LAN', false);
      _lastLedgerFingerprint ??= lanResult.ledgerFingerprint;
      _lastSyncMethod = 'Nearby LAN';
      _setStage(SyncCascadeStage.synced);
      notifyListeners();
      debugPrint('[CascadeSync] Layer 2 success via LAN/mDNS ($_lastLedgerFingerprint).');
      return;
    }

    // ── Layer 3: Show inline guidance card ───────────────────────────────
    debugPrint(
      '[CascadeSync] Layer 2 timed out — emitting needsLocalNetworkAction.',
    );
    _setStage(SyncCascadeStage.needsLocalNetworkAction);

    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(seconds: 60), () {
      if (_isRunning && _activeTripId != null && _hasOtherRealDevices) {
        unawaited(_runCascade(
          tripId: _activeTripId!,
          deviceId: deviceId,
          userId: userId,
        ));
      }
    });
  }

  void _setStage(SyncCascadeStage newStage) {
    if (_stage == newStage) return;
    _stage = newStage;
    if (!_stageController.isClosed) {
      _stageController.add(newStage);
    }
    notifyListeners();
  }

  void _onConnectivityChanged() {
    if (_isRunning && _activeTripId != null) {
      unawaited(_evaluateSyncMode());
      return;
    }
    if (_connectivity.isOnline &&
        !_syncService.isAuthPaused &&
        _syncService.pendingCount > 0) {
      debugPrint('[CascadeSync] Back online — stage → synced.');
      _setStage(SyncCascadeStage.synced);
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _eventBusSub?.cancel();
    _connectivity.removeListener(_onConnectivityChanged);
    _stageController.close();
    super.dispose();
  }
}

/// Result of a QR payload import operation.
class ImportQrResult {
  final bool success;
  final int imported;
  final int duplicates;
  final bool isSecurityRejection;
  final String? ledgerFingerprint;
  final String? errorMessage;

  const ImportQrResult({
    required this.success,
    this.imported = 0,
    this.duplicates = 0,
    this.isSecurityRejection = false,
    this.ledgerFingerprint,
    this.errorMessage,
  });
}

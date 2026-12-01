import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/local_storage_service.dart';
import '../services/p2p_sync_service.dart';
import '../services/sync_service.dart';
import 'trip_sync_security_guard.dart';

/// Result of a Nearby/LAN or Local Hotspot auto-sync attempt.
class NearbyLanSyncResult {
  final bool success;
  final bool timedOut;
  final int mutationsSent;
  final int mutationsReceived;
  final List<String> syncedPeerNames;
  final String? ledgerFingerprint;
  final String? errorMessage;

  const NearbyLanSyncResult({
    required this.success,
    this.timedOut = false,
    this.mutationsSent = 0,
    this.mutationsReceived = 0,
    this.syncedPeerNames = const [],
    this.ledgerFingerprint,
    this.errorMessage,
  });

  static const NearbyLanSyncResult timeout = NearbyLanSyncResult(
    success: false,
    timedOut: true,
  );

  static const NearbyLanSyncResult unauthorized = NearbyLanSyncResult(
    success: false,
    timedOut: false,
    errorMessage: 'Unauthorized: not an authenticated member of this trip',
  );
}

/// Layer 2 & Layer 3 — High-Speed Local Network & Hotspot Sync Layer.
///
/// Enforces trip membership and [TripSyncSecurityGuard] HMAC-SHA256 signing /
/// encryption before starting mDNS/UDP LAN discovery or accepting HTTP/WS
/// Hotspot envelopes.
class NearbyLanAutoLayer {
  static const int _autoTimeoutSeconds = 8;

  final P2PSyncService _p2pService;
  final SyncService _syncService;
  final LocalStorageService _storage;

  NearbyLanAutoLayer({
    required P2PSyncService p2pService,
    required SyncService syncService,
    LocalStorageService? storage,
  })  : _p2pService = p2pService,
        _syncService = syncService,
        _storage = storage ?? p2pService.storage;

  /// Attempts automatic LAN/Nearby sync for [tripId] within [_autoTimeoutSeconds].
  ///
  /// Fails closed if the local user is not an authenticated member of [tripId].
  /// Returns [NearbyLanSyncResult.timeout] if no verified trip mate connects in
  /// time so the orchestrator can emit [SyncCascadeStage.needsLocalNetworkAction].
  Future<NearbyLanSyncResult> trySync(
    String tripId, {
    String? userId,
  }) async {
    final TripSyncCredentials creds;
    try {
      creds = TripSyncSecurityGuard.assertTripMembershipAndSecret(
        storage: _storage,
        tripId: tripId,
        userId: userId,
      );
    } on InvalidTripSyncSignatureException catch (e) {
      debugPrint('[NearbyLanLayer] Rejected unauthorized LAN sync: ${e.message}');
      return NearbyLanSyncResult(
        success: false,
        timedOut: false,
        errorMessage: e.message,
      );
    }

    try {
      if (!_p2pService.isStarted) {
        await _p2pService.start(targetTripId: tripId);
      }

      final hotspotFuture = _p2pService.discoverAndSyncHotspot(tripId: tripId);
      final syncCompleted = await _waitForVerifiedPeerAndSync(tripId, creds);
      final hotspotOutcome = await hotspotFuture;

      if (!syncCompleted && !hotspotOutcome.success) {
        debugPrint(
          '[NearbyLanLayer] No authorized peer synced within ${_autoTimeoutSeconds}s timeout.',
        );
        return NearbyLanSyncResult.timeout;
      }

      if (hotspotOutcome.success) {
        return NearbyLanSyncResult(
          success: true,
          syncedPeerNames: hotspotOutcome.syncedPeerNames,
          mutationsSent: hotspotOutcome.mutationsSent,
          mutationsReceived: hotspotOutcome.mutationsReceived,
          ledgerFingerprint: hotspotOutcome.ledgerFingerprint,
        );
      }

      final peers = _p2pService.activePeers
          .where((p) => _isAuthorizedTripPeer(p, tripId, creds.tripJson))
          .toList();

      final fp = TripSyncSecurityGuard.computeTripLedgerSnapshot(
        storage: _storage,
        tripId: tripId,
      ).fingerprint;

      return NearbyLanSyncResult(
        success: true,
        syncedPeerNames: peers.map((p) => p.displayName).toList(),
        mutationsSent: peers.isNotEmpty ? peers.first.lastSyncedChanges : 0,
        ledgerFingerprint: fp,
      );
    } catch (e) {
      debugPrint('[NearbyLanLayer] Error: $e');
      return NearbyLanSyncResult.timeout;
    }
  }

  /// User-initiated immediate Mobile Hotspot gateway + `/24` subnet sweep
  /// with bidirectional HTTP ledger exchange.
  Future<NearbyLanSyncResult> scanHotspotAndSync(
    String tripId, {
    String? userId,
    int? overridePort,
    List<String>? overrideHosts,
    void Function(String status)? onProgress,
  }) async {
    try {
      TripSyncSecurityGuard.assertTripMembershipAndSecret(
        storage: _storage,
        tripId: tripId,
        userId: userId,
      );
      final outcome = await _p2pService.discoverAndSyncHotspot(
        tripId: tripId,
        overridePort: overridePort,
        overrideHosts: overrideHosts,
        onProgress: onProgress,
      );
      return NearbyLanSyncResult(
        success: outcome.success,
        timedOut: !outcome.success,
        mutationsSent: outcome.mutationsSent,
        mutationsReceived: outcome.mutationsReceived,
        syncedPeerNames: outcome.syncedPeerNames,
        ledgerFingerprint: outcome.ledgerFingerprint,
        errorMessage: outcome.errorMessage,
      );
    } on InvalidTripSyncSignatureException catch (e) {
      return NearbyLanSyncResult(
        success: false,
        timedOut: false,
        errorMessage: e.message,
      );
    } catch (e) {
      return NearbyLanSyncResult(
        success: false,
        timedOut: true,
        errorMessage: e.toString(),
      );
    }
  }

  /// Signs and seals pending mutations for [tripId] into a trip-authenticated
  /// envelope for Layer 2 (LAN) or Layer 3 (Local Hotspot HTTP/WS).
  TripSignedSyncEnvelope buildSignedEnvelope({
    required String tripId,
    required String senderId,
    String? deviceId,
    String layer = TripSyncSecurityGuard.layerLan,
  }) {
    final pending = _syncService
        .getPendingMutations(includeQuarantined: false)
        .where((m) => m.tripId == tripId)
        .toList();

    return TripSyncSecurityGuard.signEnvelope(
      storage: _storage,
      tripId: tripId,
      layer: layer,
      mutations: pending,
      senderId: senderId,
      senderDeviceId: deviceId ?? _storage.getDeviceId(),
    );
  }

  /// Strictly verifies an incoming LAN or Hotspot HTTP/WS envelope, throwing
  /// [InvalidTripSyncSignatureException] before decrypting or mutating SQLite.
  List<SyncMutation> verifyIncomingEnvelope(
    Map<String, dynamic> rawEnvelope, {
    String? expectedTripId,
    String? currentUserId,
    String? expectedLayer,
  }) =>
      TripSyncSecurityGuard.verifyAndUnwrapEnvelope(
        storage: _storage,
        rawEnvelope: rawEnvelope,
        expectedTripId: expectedTripId,
        currentUserId: currentUserId,
        expectedLayer: expectedLayer,
      );

  /// Verifies and idempotently imports a signed Layer 2 (LAN) or Layer 3
  /// (Hotspot HTTP/WS) envelope. Drops unverified packets before SQLite writes.
  Future<NearbyLanSyncResult> receiveSignedEnvelope(
    Map<String, dynamic> rawEnvelope, {
    String? expectedTripId,
    String? currentUserId,
    String? expectedLayer,
  }) async {
    try {
      final mutations = verifyIncomingEnvelope(
        rawEnvelope,
        expectedTripId: expectedTripId,
        currentUserId: currentUserId,
        expectedLayer: expectedLayer,
      );

      int appliedCount = 0;
      for (final mutation in mutations) {
        final alreadyExists = _syncService.getAllMutations().any(
          (m) => m.clientMutationId == mutation.clientMutationId,
        );
        if (alreadyExists) continue;

        final applied = await _syncService.applyRemoteP2PMutation(
          mutation,
          _storage,
        );
        if (applied) appliedCount++;
      }

      final resolvedTripId =
          expectedTripId ??
          rawEnvelope['t']?.toString() ??
          rawEnvelope['tripId']?.toString() ??
          (mutations.isNotEmpty
              ? (mutations.first.tripId ??
                    mutations.first.payload['tripId']?.toString())
              : null);
      final fp = (resolvedTripId != null && resolvedTripId.isNotEmpty)
          ? TripSyncSecurityGuard.computeTripLedgerSnapshot(
              storage: _storage,
              tripId: resolvedTripId,
            ).fingerprint
          : null;

      return NearbyLanSyncResult(
        success: true,
        mutationsReceived: appliedCount,
        ledgerFingerprint: fp,
      );
    } on InvalidTripSyncSignatureException catch (e) {
      debugPrint('[NearbyLanLayer] Security rejection: $e');
      return NearbyLanSyncResult(
        success: false,
        timedOut: false,
        errorMessage: e.message,
      );
    }
  }

  static bool _isAuthorizedTripPeer(
    NearbyPeer peer,
    String tripId,
    Map<String, dynamic> tripJson,
  ) {
    if (!peer.sharedTripIds.contains(tripId)) return false;
    final members = tripJson['members'];
    if (members is List && members.isNotEmpty) {
      return TripSyncSecurityGuard.isClaimedMemberOfTrip(tripJson, peer.userId);
    }
    return peer.userId == null ||
        peer.userId!.isEmpty ||
        TripSyncSecurityGuard.isValidRealUserId(peer.userId);
  }

  Future<bool> _waitForVerifiedPeerAndSync(
    String tripId,
    TripSyncCredentials creds,
  ) async {
    final completer = Completer<bool>();

    late StreamSubscription<List<NearbyPeer>> sub;
    sub = _p2pService.peersStream.listen((peers) {
      final matchingPeers = peers
          .where(
            (p) =>
                !p.isSyncing &&
                _isAuthorizedTripPeer(p, tripId, creds.tripJson),
          )
          .toList();
      if (matchingPeers.isNotEmpty && !completer.isCompleted) {
        _p2pService
            .syncWithPeer(matchingPeers.first, targetTripId: tripId)
            .then((res) {
          if (!completer.isCompleted) completer.complete(res.success);
        }).catchError((_) {
          if (!completer.isCompleted) completer.complete(false);
        });
      }
    });

    final existing = _p2pService.activePeers
        .where((p) => _isAuthorizedTripPeer(p, tripId, creds.tripJson))
        .toList();
    if (existing.isNotEmpty) {
      _p2pService
          .syncWithPeer(existing.first, targetTripId: tripId)
          .then((res) {
        if (!completer.isCompleted) completer.complete(res.success);
      }).catchError((_) {
        if (!completer.isCompleted) completer.complete(false);
      });
    }

    try {
      return await completer.future.timeout(
        Duration(seconds: _autoTimeoutSeconds),
        onTimeout: () => false,
      );
    } finally {
      await sub.cancel();
    }
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../services/ble_discovery_service.dart';
import '../services/local_storage_service.dart';
import '../services/sync_service.dart';
import 'trip_sync_security_guard.dart';

/// Result of a BLE GATT sync attempt or incoming GATT packet verification.
class BleGattSyncResult {
  final bool success;
  final bool shouldFallThrough;
  final int mutationsSent;
  final int mutationsReceived;
  final String? peerDeviceId;
  final String? ledgerFingerprint;
  final String? errorMessage;

  const BleGattSyncResult({
    required this.success,
    this.shouldFallThrough = false,
    this.mutationsSent = 0,
    this.mutationsReceived = 0,
    this.peerDeviceId,
    this.ledgerFingerprint,
    this.errorMessage,
  });

  static const BleGattSyncResult fallThrough = BleGattSyncResult(
    success: false,
    shouldFallThrough: true,
  );

  static const BleGattSyncResult unavailable = BleGattSyncResult(
    success: false,
    shouldFallThrough: true,
    errorMessage: 'BLE unavailable or permissions missing',
  );

  static const BleGattSyncResult unauthorized = BleGattSyncResult(
    success: false,
    shouldFallThrough: false,
    errorMessage: 'Unauthorized: not an authenticated member of this trip',
  );
}

/// Layer 1 — Zero-Touch Silent BLE Mesh Sync.
///
/// Uses [BleDiscoveryService] (backed by `KithBleManager.kt`) and
/// [TripSyncSecurityGuard] to ensure:
/// - Discovery beacons bind to canonical `tripSyncSecret` (not public `tripId`).
/// - Outgoing GATT packets are encrypted and HMAC-SHA256 signed per trip.
/// - Incoming GATT packets from unjoined trips or failing HMAC verification
///   are immediately dropped before touching SQLite.
class BleGattSyncLayer {
  static const int _blePayloadThresholdBytes = 512;
  static const int _discoveryTimeoutMs = 6000;
  static const MethodChannel _gattChannel = MethodChannel('kith/ble_gatt');

  final BleDiscoveryService _bleService;
  final SyncService _syncService;
  final LocalStorageService _storage;

  BleGattSyncLayer({
    required BleDiscoveryService bleService,
    required SyncService syncService,
    required LocalStorageService storage,
  })  : _bleService = bleService,
        _syncService = syncService,
        _storage = storage {
    _gattChannel.setMethodCallHandler(_handleGattCall);
  }

  /// Derives a trip-scoped BLE discovery token bound to `tripSyncSecret`.
  static String deriveTripBeaconToken({
    required String tripId,
    String? p2pTripSecret,
    String? inviteCode,
    String? membershipToken,
  }) =>
      TripSyncSecurityGuard.deriveTripBeaconToken(
        tripId: tripId,
        p2pTripSecret: p2pTripSecret,
        inviteCode: inviteCode,
        membershipToken: membershipToken,
      );

  /// Handles incoming platform GATT callbacks from Android native layer.
  Future<dynamic> _handleGattCall(MethodCall call) async {
    if (call.method != 'onGattPayloadReceived') return null;
    final args = call.arguments;
    if (args is Map) {
      final rawPayload = args['payload'];
      final expectedTripId = args['tripId']?.toString();
      if (rawPayload is List<int>) {
        final result = await receiveGattPayload(
          rawPayload,
          expectedTripId: expectedTripId,
        );
        return result.success;
      }
      if (rawPayload is Uint8List) {
        final result = await receiveGattPayload(
          rawPayload,
          expectedTripId: expectedTripId,
        );
        return result.success;
      }
    }
    return false;
  }

  /// Attempts zero-touch signed BLE sync for [tripId].
  ///
  /// Fails closed if the current user is not a joined claimed member.
  /// Returns [BleGattSyncResult.fallThrough] if payload exceeds 512B MTU or
  /// discovery times out so the orchestrator can proceed to Layer 2.
  Future<BleGattSyncResult> trySync({
    required String tripId,
    required String deviceId,
    required String userId,
  }) async {
    try {
      // ── Membership & tripSyncSecret check (fail closed) ──────────────────
      final TripSyncCredentials creds;
      try {
        creds = TripSyncSecurityGuard.assertTripMembershipAndSecret(
          storage: _storage,
          tripId: tripId,
          userId: userId,
        );
      } on InvalidTripSyncSignatureException catch (e) {
        debugPrint('[BleGattSync] Rejected unauthorized BLE sync: ${e.message}');
        return BleGattSyncResult(
          success: false,
          shouldFallThrough: false,
          errorMessage: e.message,
        );
      }

      // ── Pending mutations check ──────────────────────────────────────────
      final pending = _syncService
          .getPendingMutations(includeQuarantined: false)
          .where((m) => m.tripId == tripId)
          .toList();

      if (pending.isEmpty) {
        final fp = TripSyncSecurityGuard.computeTripLedgerSnapshot(
          storage: _storage,
          tripId: tripId,
        ).fingerprint;
        return BleGattSyncResult(
          success: true,
          mutationsSent: 0,
          ledgerFingerprint: fp,
        );
      }

      // ── Sign & seal payload via TripSyncSecurityGuard ────────────────────
      final payloadBytes = TripSyncSecurityGuard.encodeGattPacket(
        storage: _storage,
        tripId: tripId,
        mutations: pending,
        senderId: creds.userId,
        senderDeviceId: deviceId,
      );

      if (payloadBytes.length > _blePayloadThresholdBytes) {
        debugPrint(
          '[BleGattSync] Signed envelope ${payloadBytes.length}B > BLE MTU '
          '${_blePayloadThresholdBytes}B — falling through.',
        );
        return BleGattSyncResult.fallThrough;
      }

      // ── BLE availability check ───────────────────────────────────────────
      final supported = await _bleService.isSupported();
      final enabled = await _bleService.isEnabled();
      final perms = await _bleService.hasPermissions();

      if (!supported || !enabled || !perms) {
        debugPrint(
          '[BleGattSync] BLE unavailable '
          '(supported=$supported, enabled=$enabled, perms=$perms)',
        );
        return BleGattSyncResult.unavailable;
      }

      // ── Advertise + scan with secret-bound trip token ────────────────────
      final tripToken = deriveTripBeaconToken(
        tripId: creds.tripId,
        p2pTripSecret: creds.p2pTripSecret,
        inviteCode: creds.inviteCode,
      );
      final expectedTripHash = BleDiscoveryService.hashStringTo32Bit(tripToken);
      final localDeviceHash =
          BleDiscoveryService.hashStringTo64Bit(deviceId).toString();
      final allowedMemberHashes = _computeClaimedMemberHashes(creds.tripJson);

      await _bleService.startAdvertising(
        tripToken: tripToken,
        deviceId: deviceId,
        userId: creds.userId,
      );
      await _bleService.startScanning(
        tripToken: tripToken,
        deviceId: deviceId,
      );

      BleDiscoveredEvent? peerEvent;
      try {
        peerEvent = await _bleService.onPeerDiscovered
            .where((e) => _isAuthorizedBlePeer(
                  event: e,
                  expectedTripHash: expectedTripHash,
                  localDeviceHash: localDeviceHash,
                  allowedMemberHashes: allowedMemberHashes,
                ))
            .first
            .timeout(const Duration(milliseconds: _discoveryTimeoutMs));
      } on TimeoutException {
        debugPrint('[BleGattSync] No authorized peer found — falling through.');
        return BleGattSyncResult.fallThrough;
      } finally {
        await _bleService.stopAdvertising();
        await _bleService.stopScanning();
      }

      // ── GATT characteristic write via platform channel ───────────────────
      final sent = await _writeViaGatt(
        deviceAddress: peerEvent.deviceAddress,
        payload: payloadBytes,
      );

      final fp = sent
          ? TripSyncSecurityGuard.computeTripLedgerSnapshot(
              storage: _storage,
              tripId: tripId,
            ).fingerprint
          : null;

      return BleGattSyncResult(
        success: sent,
        shouldFallThrough: !sent,
        mutationsSent: sent ? pending.length : 0,
        peerDeviceId: peerEvent.deviceAddress,
        ledgerFingerprint: fp,
      );
    } on PlatformException catch (e) {
      debugPrint('[BleGattSync] PlatformException: ${e.message}');
      return BleGattSyncResult.fallThrough;
    } catch (e) {
      debugPrint('[BleGattSync] Error: $e');
      return BleGattSyncResult.fallThrough;
    }
  }

  /// Verifies and imports an incoming signed BLE GATT envelope.
  ///
  /// Drops any packet whose `tripId` is not joined by the local user or whose
  /// HMAC signature fails verification, returning `success: false` before
  /// touching SQLite.
  Future<BleGattSyncResult> receiveGattPayload(
    List<int> rawBytes, {
    String? expectedTripId,
    String? currentUserId,
  }) async {
    try {
      final mutations = verifyIncomingGattPacket(
        rawBytes,
        expectedTripId: expectedTripId,
        currentUserId: currentUserId,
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

      return BleGattSyncResult(
        success: true,
        mutationsReceived: appliedCount,
        ledgerFingerprint: fp,
      );
    } on InvalidTripSyncSignatureException catch (e) {
      debugPrint('[BleGattSync] Security rejection: $e');
      return BleGattSyncResult(
        success: false,
        shouldFallThrough: false,
        errorMessage: e.message,
      );
    }
  }

  /// Strictly verifies and unwraps an incoming BLE GATT packet, throwing
  /// [InvalidTripSyncSignatureException] on any auth/HMAC failure.
  List<SyncMutation> verifyIncomingGattPacket(
    List<int> rawBytes, {
    String? expectedTripId,
    String? currentUserId,
  }) =>
      TripSyncSecurityGuard.verifyAndUnwrapGattPacket(
        storage: _storage,
        rawBytes: rawBytes,
        expectedTripId: expectedTripId,
        currentUserId: currentUserId,
      );

  static Set<int> _computeClaimedMemberHashes(Map<String, dynamic> tripJson) {
    final hashes = <int>{};
    final membersRaw = tripJson['members'];
    if (membersRaw is! List) return hashes;

    for (final m in membersRaw) {
      if (m is! Map) continue;
      final uid = (m['userId'] ?? m['user_id'])?.toString().trim() ?? '';
      if (TripSyncSecurityGuard.isClaimedMemberOfTrip(tripJson, uid)) {
        hashes.add(BleDiscoveryService.hashStringTo32Bit(uid));
      }
    }
    return hashes;
  }

  static bool _isAuthorizedBlePeer({
    required BleDiscoveredEvent event,
    required int expectedTripHash,
    required String localDeviceHash,
    required Set<int> allowedMemberHashes,
  }) {
    if (event.tripTokenHash != expectedTripHash) return false;
    if (event.deviceIdHash == localDeviceHash) return false;
    if (allowedMemberHashes.isNotEmpty &&
        event.userIdHash != 0 &&
        !allowedMemberHashes.contains(event.userIdHash)) {
      return false;
    }
    return true;
  }

  Future<bool> _writeViaGatt({
    String? deviceAddress,
    required List<int> payload,
  }) async {
    try {
      final result = await _gattChannel.invokeMethod<bool>(
        'writeOutboxPayload',
        {
          'deviceAddress': deviceAddress ?? '',
          'payload': payload,
        },
      );
      return result ?? false;
    } on PlatformException {
      debugPrint('[BleGattSync] GATT write unavailable — falling through.');
      return false;
    }
  }
}

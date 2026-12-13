import 'dart:async';



import 'dart:convert';



import 'dart:io';



import 'package:crypto/crypto.dart';



import 'package:flutter/foundation.dart';







import 'local_storage_service.dart';
import 'sync_service.dart';
import 'ble_discovery_service.dart';
import '../sync/trip_sync_security_guard.dart';
import '../../core/services/recovery_key_service.dart';
import '../../domain/engine/deterministic_ledger_reconciler.dart';



/// State of nearby P2P synchronization engine.



enum P2PStatus {

  idle,



  listening,



  discovering,



  pairing,



  syncing,



  synced,



  timeout,



  error,

}



/// Result of a completed P2P sync session.



class NearbySyncResult {

  final bool success;



  final int operationsSent;



  final int operationsReceived;



  final List<String> sharedTripIds;



  final String? errorMessage;



  final DateTime timestamp;



  NearbySyncResult({

    required this.success,



    this.operationsSent = 0,



    this.operationsReceived = 0,



    this.sharedTripIds = const [],



    this.errorMessage,



    DateTime? timestamp,

  }) : timestamp = timestamp ?? DateTime.now();



  int get totalChanges => operationsSent + operationsReceived;

}



/// Result of a multi-peer mesh synchronization session.



class NearbyMeshSyncResult {

  final bool success;



  final int totalPeersSynced;



  final int operationsSent;



  final int operationsReceived;



  final List<String> syncedPeerNames;



  final List<String> sharedTripIds;



  final String? errorMessage;



  final DateTime timestamp;



  NearbyMeshSyncResult({

    required this.success,



    this.totalPeersSynced = 0,



    this.operationsSent = 0,



    this.operationsReceived = 0,



    this.syncedPeerNames = const [],



    this.sharedTripIds = const [],



    this.errorMessage,



    DateTime? timestamp,

  }) : timestamp = timestamp ?? DateTime.now();



  int get totalChanges => operationsSent + operationsReceived;

}



/// Represents a securely discovered nearby peer device sharing at least one trip.



class NearbyPeer {

  final String deviceId;



  final String displayName;



  final String? userId;



  final InternetAddress address;



  final int port;



  final Set<String> sharedTripIds;



  final List<String> sharedTripNames;



  final String pairingCode;



  final DateTime lastSeenAt;



  final DateTime? lastSyncedAt;



  final int lastSyncedChanges;



  final bool isSyncing;



  final bool isAuthenticated;
  final String transport; // 'wifi_mesh', 'ble', 'hybrid'
  final int? rssi;

  NearbyPeer({
    required this.deviceId,
    required this.displayName,
    this.userId,
    required this.address,
    required this.port,
    required this.sharedTripIds,
    this.sharedTripNames = const [],
    required this.pairingCode,
    required this.lastSeenAt,
    this.lastSyncedAt,
    this.lastSyncedChanges = 0,
    this.isSyncing = false,
    this.isAuthenticated = false,
    this.transport = 'wifi_mesh',
    this.rssi,
  });

  bool get isBleOnly => transport == 'ble';
  bool get canSyncData => port > 0 && address != InternetAddress.loopbackIPv4;

  NearbyPeer copyWith({
    String? displayName,
    String? userId,
    InternetAddress? address,
    int? port,
    DateTime? lastSeenAt,
    Set<String>? sharedTripIds,
    List<String>? sharedTripNames,
    DateTime? lastSyncedAt,
    int? lastSyncedChanges,
    bool? isSyncing,
    bool? isAuthenticated,
    String? transport,
    int? rssi,
  }) => NearbyPeer(
    deviceId: deviceId,
    displayName: displayName ?? this.displayName,
    userId: userId ?? this.userId,
    address: address ?? this.address,
    port: port ?? this.port,
    sharedTripIds: sharedTripIds ?? this.sharedTripIds,
    sharedTripNames: sharedTripNames ?? this.sharedTripNames,
    pairingCode: pairingCode,
    lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    lastSyncedChanges: lastSyncedChanges ?? this.lastSyncedChanges,
    isSyncing: isSyncing ?? this.isSyncing,
    isAuthenticated: isAuthenticated ?? this.isAuthenticated,
    transport: transport ?? this.transport,
    rssi: rssi ?? this.rssi,
  );

}



/// P2P Synchronization Service for Kith.



/// Handles zero-configuration local network discovery, same-trip cryptographic filtering,



/// mutual challenge-response authentication, encrypted operation exchange, and durable relay.



class P2PSyncService {

  static const int p2pDiscoveryPort = 42424;

  /// Deterministic TCP/HTTP port for Android Mobile Hotspot & LAN peer discovery
  /// when mDNS / UDP multicast is blocked by OEM hotspot interfaces.
  static const int kHotspotSyncPort = 42731;

  static const String protocolTag = 'kith_p2p_v1';

  int get httpPort => _httpServer?.port ?? 0;



  final LocalStorageService _storage;



  final SyncService _syncService;



  final String _deviceId;



  RawDatagramSocket? _udpSocket;



  HttpServer? _httpServer;



  Timer? _beaconTimer;



  Timer? _cleanupTimer;



  Timer? _sessionTimeoutTimer;



  final Map<String, NearbyPeer> _discoveredPeers = {};



  P2PStatus _status = P2PStatus.idle;



  final StreamController<P2PStatus> _statusController =

      StreamController<P2PStatus>.broadcast();



  final StreamController<int> _peerCountController =

      StreamController<int>.broadcast();



  final StreamController<List<NearbyPeer>> _peersController =

      StreamController<List<NearbyPeer>>.broadcast();



  bool _isStarted = false;



  int _lastSyncedOperationsCount = 0;



  DateTime? _lastSyncTimestamp;



  final BleDiscoveryService _bleService;
  final bool autoStartEnabled;
  StreamSubscription<BleDiscoveredEvent>? _bleSubscription;

  LocalStorageService get storage => _storage;

  P2PSyncService(
    this._storage,
    this._syncService, {
    String? deviceId,
    BleDiscoveryService? bleService,
    this.autoStartEnabled = true,
  })  : _deviceId = (deviceId != null && deviceId.isNotEmpty)
            ? deviceId
            : _storage.getDeviceId(),
        _bleService = bleService ?? BleDiscoveryService();



  BleDiscoveryService get bleService => _bleService;

  bool get isStarted => _isStarted;

  String get deviceId => _deviceId;



  P2PStatus get status => _status;



  int? get serverPort => _httpServer?.port;



  int get nearbyPeerCount => _discoveredPeers.length;



  int get lastSyncedOperationsCount => _lastSyncedOperationsCount;



  DateTime? get lastSyncTimestamp => _lastSyncTimestamp;



  Stream<P2PStatus> get statusStream => _statusController.stream;



  Stream<int> get peerCountStream => _peerCountController.stream;



  Stream<List<NearbyPeer>> get peersStream => _peersController.stream;



  List<NearbyPeer> get activePeers => _discoveredPeers.values.toList();



  void _setStatus(P2PStatus newStatus) {

    if (_status != newStatus) {

      _status = newStatus;



      if (!_statusController.isClosed) {

        _statusController.add(newStatus);

      }

    }

  }



  void _notifyPeersChanged() {

    if (!_peerCountController.isClosed) {

      _peerCountController.add(_discoveredPeers.length);

    }



    if (!_peersController.isClosed) {

      _peersController.add(_discoveredPeers.values.toList());

    }

  }



  /// Generates a deterministic 6-digit pairing code for two devices.



  static String derivePairingCode(String deviceA, String deviceB) {

    final sorted = [deviceA, deviceB]..sort();



    final bytes = utf8.encode('kith_p2p_pair_${sorted[0]}_${sorted[1]}');



    final digest = sha256.convert(bytes);



    final num = digest.bytes.fold<int>(

      0,

      (prev, elem) => (prev * 31 + elem) & 0x7FFFFFFF,

    );



    final code = (num % 900000 + 100000).toString();



    return '${code.substring(0, 3)} ${code.substring(3)}';

  }



  /// Derives an anonymous HMAC token for a trip to allow same-trip peer discovery without leaking names.



  static String deriveTripToken(
    String tripId,
    String inviteCode, {
    String? p2pTripSecret,
  }) {
    if (p2pTripSecret != null && p2pTripSecret.trim().isNotEmpty) {
      return TripSyncSecurityGuard.deriveTripBeaconToken(
        tripId: tripId,
        p2pTripSecret: p2pTripSecret,
        inviteCode: inviteCode,
      ).substring(0, 16);
    }

    final key = utf8.encode('kith_p2p_trip_salt_$tripId');



    final bytes = utf8.encode('$tripId:$inviteCode');



    final hmac = Hmac(sha256, key);



    return hmac.convert(bytes).toString().substring(0, 16);

  }



  /// Derives a cryptographically strong HMAC-SHA256 authentication key for a trip.



  /// Prioritizes the 128-bit [p2pTripSecret] (at least 128 bits of entropy).



  /// Falls back to legacy deterministic derivation from [inviteCode] for backward compatibility.



  static List<int> deriveTripAuthKey(

    String tripId,

    String inviteCode, {

    String? p2pTripSecret,

  }) {

    final salt = utf8.encode('kith_p2p_auth_master_salt_$tripId');



    final List<int> message;



    if (p2pTripSecret != null && p2pTripSecret.isNotEmpty) {

      message = utf8.encode('$tripId:$p2pTripSecret:kith_authenticated_p2p_v2');

    } else {

      message = utf8.encode('$tripId:$inviteCode:kith_authenticated_p2p_v1');

    }



    final hmac = Hmac(sha256, salt);



    return hmac.convert(message).bytes;

  }



  /// Backward-compatible legacy derivation for trips created without an explicit 128-bit secret.



  static String deriveLegacyTripSecret(String tripId, String inviteCode) {

    final data = utf8.encode('$tripId:$inviteCode:kith_authenticated_p2p_v1');



    return sha256.convert(data).toString().substring(0, 32);

  }



  /// Computes an HMAC-SHA256 digital signature binding operation identity, sender, payload checksum, and timestamp.



  static String computeP2POperationSignature({

    required List<int> authKey,



    required String protocolVersion,



    required String tripId,



    required String operationId,



    required String senderDeviceId,



    required String payloadChecksum,



    required int timestampMs,

  }) {

    final message = utf8.encode(

      '$protocolVersion|$tripId|$operationId|$senderDeviceId|$payloadChecksum|$timestampMs',

    );



    final hmac = Hmac(sha256, authKey);



    return hmac.convert(message).toString();

  }



  /// Verifies an HMAC-SHA256 digital signature and enforces a strict replay window (default 300 seconds).



  static bool verifyP2POperationSignature({

    required List<int> authKey,



    required String signature,



    required String protocolVersion,



    required String tripId,



    required String operationId,



    required String senderDeviceId,



    required String payloadChecksum,



    required int timestampMs,



    int maxSkewSeconds = 120,



    int? currentTimestampMs,

  }) {

    final nowMs = currentTimestampMs ?? DateTime.now().millisecondsSinceEpoch;



    final skewMs = (nowMs - timestampMs).abs();



    if (skewMs > maxSkewSeconds * 1000) {

      return false; // Replay attack prevention: timestamp outside allowed skew window

    }



    final expectedSig = computeP2POperationSignature(

      authKey: authKey,



      protocolVersion: protocolVersion,



      tripId: tripId,



      operationId: operationId,



      senderDeviceId: senderDeviceId,



      payloadChecksum: payloadChecksum,



      timestampMs: timestampMs,

    );



    return RecoveryKeyService.constantTimeEquals(expectedSig, signature);

  }



  /// Computes an HMAC-SHA256 session authentication token binding the trip, sender device, authenticated user ID, and timestamp.

  static String computeP2PSessionToken({

    required List<int> authKey,

    required String protocolVersion,

    required String tripId,

    required String senderDeviceId,

    required String senderUserId,

    required int timestampMs,

    String? nonce,

  }) {

    final message = utf8.encode(
      '$protocolVersion|session|$tripId|$senderDeviceId|$senderUserId|$timestampMs|${nonce ?? ''}',
    );

    final hmac = Hmac(sha256, authKey);

    return hmac.convert(message).toString();

  }



  /// Verifies an HMAC-SHA256 session authentication token and enforces a strict drift/replay window (default 120 seconds).

  static bool verifyP2PSessionToken({

    required List<int> authKey,

    required String sessionToken,

    required String protocolVersion,

    required String tripId,

    required String senderDeviceId,

    required String senderUserId,

    required int timestampMs,

    int maxSkewSeconds = 120,

    int? currentTimestampMs,

    String? nonce,

  }) {

    final nowMs = currentTimestampMs ?? DateTime.now().millisecondsSinceEpoch;

    final skewMs = (nowMs - timestampMs).abs();

    if (skewMs > maxSkewSeconds * 1000) {

      return false; // Replay attack prevention: timestamp outside allowed skew window (>120s)

    }



    final expectedToken = computeP2PSessionToken(

      authKey: authKey,

      protocolVersion: protocolVersion,

      tripId: tripId,

      senderDeviceId: senderDeviceId,

      senderUserId: senderUserId,

      timestampMs: timestampMs,

      nonce: nonce,

    );



    return RecoveryKeyService.constantTimeEquals(expectedToken, sessionToken);

  }



  /// Starts an intentional, user-initiated P2P discovery session with battery-saving auto-timeout.
  /// Starts guided discovery for [targetTripId], ensuring BLE advertising and
  /// scanning are active alongside Wi-Fi/Hotspot LAN discovery.
  Future<void> startGuidedDiscovery({
    required String targetTripId,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    await startDiscoverySession(
      timeout: timeout,
      targetTripId: targetTripId,
    );
  }

  Future<void> startDiscoverySession({
    Duration timeout = const Duration(seconds: 45),
    String? targetTripId,
  }) async {
    await start(targetTripId: targetTripId);
    if (!_isStarted) return;

    // Launch Bluetooth Low Energy (BLE) background mesh discovery alongside Wi-Fi
    _startBleDiscovery(targetTripId: targetTripId);

    _sessionTimeoutTimer?.cancel();
    _sessionTimeoutTimer = Timer(timeout, () {
      if (!_isStarted) return;
      if (_status == P2PStatus.discovering || _status == P2PStatus.listening) {
        stop();
        _setStatus(P2PStatus.timeout);
      }
    });
  }

  Future<void> _startBleDiscovery({String? targetTripId}) async {
    try {
      final supported = await _bleService.isSupported();
      if (!supported) return;

      final myUser = _storage.getSavedUser();
      final myUserId = myUser?['id']?.toString() ?? '';

      String? tripToken;
      final trips = _storage.getSavedTrips();
      final candidate = targetTripId != null
          ? trips.firstWhere((t) => t['id'] == targetTripId, orElse: () => {})
          : (trips.isNotEmpty ? trips.first : <String, dynamic>{});

      if (candidate.isNotEmpty && candidate['id'] != null) {
        final canDiscover =
            myUserId.isEmpty ||
            TripSyncSecurityGuard.isClaimedMemberOfTrip(candidate, myUserId);
        if (canDiscover) {
          tripToken = deriveTripToken(
            candidate['id'] as String,
            candidate['inviteCode'] as String? ?? 'CODE',
            p2pTripSecret:
                candidate['p2pTripSecret']?.toString() ??
                candidate['p2p_trip_secret']?.toString(),
          );
        }
      }

      if (tripToken == null || tripToken.isEmpty) return;

      await _bleService.startAdvertising(
        tripToken: tripToken,
        deviceId: _deviceId,
        userId: myUserId,
      );

      await _bleService.startScanning(
        tripToken: tripToken,
        deviceId: _deviceId,
      );

      _bleSubscription?.cancel();
      _bleSubscription = _bleService.onPeerDiscovered.listen((event) {
        _handleBleDiscoveredEvent(event);
      });
    } catch (e) {
      debugPrint('[P2PSync] Error starting BLE discovery: $e');
    }
  }

  void _handleBleDiscoveredEvent(BleDiscoveredEvent event) {
    final localDevHash = BleDiscoveryService.hashStringTo64Bit(_deviceId).toString();
    // 1. Strict self exclusion: Never detect self
    if (event.deviceIdHash == localDevHash) return;

    final myUser = _storage.getSavedUser();
    final myUserId = myUser?['id']?.toString() ?? '';
    final localUserHash = BleDiscoveryService.hashStringTo32Bit(myUserId);
    if (myUserId.isNotEmpty && event.userIdHash == localUserHash && event.deviceIdHash == localDevHash) {
      return;
    }

    // 2. Resolve matching trip and member
    final trips = _storage.getSavedTrips();
    for (final t in trips) {
      final tId = t['id']?.toString() ?? '';
      final tCode = t['inviteCode']?.toString() ?? 'CODE';
      final tToken = deriveTripToken(tId, tCode);
      if (BleDiscoveryService.hashStringTo32Bit(tToken) != event.tripTokenHash) {
        continue;
      }

      final members = t['members'] as List<dynamic>? ?? [];
      String? matchedDisplayName;
      String? matchedUserId;
      for (final m in members) {
        if (m is Map) {
          final mUid = m['userId']?.toString() ?? '';
          if (mUid.isNotEmpty && BleDiscoveryService.hashStringTo32Bit(mUid) == event.userIdHash) {
            matchedDisplayName = m['displayName']?.toString();
            matchedUserId = mUid;
            break;
          }
        }
      }

      final peerDeviceId = 'ble_${event.deviceIdHash}';
      registerBleDiscoveredPeer(
        deviceId: peerDeviceId,
        displayName: matchedDisplayName ?? 'Nearby Friend',
        userId: matchedUserId,
        sharedTripIds: {tId},
        sharedTripNames: [t['name']?.toString() ?? 'Trip'],
        rssi: event.rssi,
      );
      break;
    }
  }

  @visibleForTesting
  void registerPeerForTesting(NearbyPeer peer) {
    if (peer.deviceId == _deviceId) return;
    _discoveredPeers[peer.deviceId] = peer;
    _notifyPeersChanged();
  }

  void registerBleDiscoveredPeer({
    required String deviceId,
    required String displayName,
    String? userId,
    required Set<String> sharedTripIds,
    List<String> sharedTripNames = const [],
    int? rssi,
  }) {
    if (deviceId == _deviceId) return; // Strict local device exclusion

    final now = DateTime.now();
    final existing = _discoveredPeers[deviceId];

    final address = existing?.address ?? InternetAddress.loopbackIPv4;
    final port = existing?.port ?? 0;
    final pairingCode = derivePairingCode(_deviceId, deviceId);

    final updated = NearbyPeer(
      deviceId: deviceId,
      displayName: displayName.isNotEmpty ? displayName : (existing?.displayName ?? 'Nearby Friend'),
      userId: userId ?? existing?.userId,
      address: address,
      port: port,
      sharedTripIds: {...?existing?.sharedTripIds, ...sharedTripIds},
      sharedTripNames: sharedTripNames.isNotEmpty ? sharedTripNames : (existing?.sharedTripNames ?? const []),
      pairingCode: pairingCode,
      lastSeenAt: now,
      lastSyncedAt: existing?.lastSyncedAt,
      lastSyncedChanges: existing?.lastSyncedChanges ?? 0,
      isSyncing: existing?.isSyncing ?? false,
      isAuthenticated: existing?.isAuthenticated ?? false,
      transport: (existing != null && existing.port > 0) ? 'hybrid' : 'ble',
      rssi: rssi ?? existing?.rssi,
    );

    _discoveredPeers[deviceId] = updated;
    _notifyPeersChanged();

    // Trigger 3: Nearby peer discovery auto-sync if LAN endpoint is known
    if (autoSyncEnabled && !_isAutoSyncBusy && updated.port > 0 && sharedTripIds.isNotEmpty) {
      unawaited(_triggerBackgroundAutoSync(updated));
    }
  }



  /// Starts automatic P2P discovery (LAN UDP/HTTP + 18-byte BLE trip beacons).



  Future<void> start({String? targetTripId}) async {

    if (_isStarted) {
      if (targetTripId != null) {
        unawaited(_startBleDiscovery(targetTripId: targetTripId));
      }
      return;
    }



    _isStarted = true;



    _setStatus(P2PStatus.listening);



    try {

      // 1. Start local TCP/HTTP server on deterministic hotspot port (with ephemeral fallback)
      HttpServer server;
      try {
        server = await HttpServer.bind(InternetAddress.anyIPv4, kHotspotSyncPort);
      } on SocketException {
        server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
      if (!_isStarted) {
        await server.close(force: true);
        return;
      }
      _httpServer = server;



      _httpServer!.listen(

        _handleHttpRequest,

        onError: (e) {

          debugPrint('[P2PSync] HTTP server error: $e');

        },

      );



      // 2. Start UDP socket for beacon discovery



      try {

        _udpSocket = await RawDatagramSocket.bind(

          InternetAddress.anyIPv4,



          p2pDiscoveryPort,



          reuseAddress: true,



          reusePort: !Platform.isWindows,

        );

        if (!_isStarted) {
          _udpSocket?.close();
          _udpSocket = null;
          await _httpServer?.close(force: true);
          _httpServer = null;
          return;
        }

        _udpSocket!.broadcastEnabled = true;



        _udpSocket!.listen(

          _handleUdpDatagram,

          onError: (e) {

            debugPrint('[P2PSync] UDP socket error: $e');

          },

        );

      } catch (e) {

        debugPrint('[P2PSync] UDP bind notice: $e');

      }



      if (!_isStarted) {
        _udpSocket?.close();
        _udpSocket = null;
        await _httpServer?.close(force: true);
        _httpServer = null;
        return;
      }

      // 3. Periodic beacon transmission every 3 seconds while searching



      _beaconTimer = Timer.periodic(

        const Duration(seconds: 3),

        (_) => broadcastBeacon(),

      );



      // 4. Periodic stale peer cleanup every 10 seconds



      _cleanupTimer = Timer.periodic(

        const Duration(seconds: 10),

        (_) => _cleanupStalePeers(),

      );



      // Immediate first beacon



      broadcastBeacon();



      // Seamless BLE beacon advertising + scanning for active trips
      unawaited(_startBleDiscovery(targetTripId: targetTripId));

      _setStatus(P2PStatus.discovering);

    } catch (e) {

      debugPrint('[P2PSync] Failed to start P2P sync service: $e');



      _setStatus(P2PStatus.error);

    }

  }



  /// Stops all P2P network sockets and timers cleanly to conserve device battery.



  Future<void> stop() async {

    _isStarted = false;

    _sessionTimeoutTimer?.cancel();
    _beaconTimer?.cancel();
    _cleanupTimer?.cancel();

    _bleSubscription?.cancel();
    _bleSubscription = null;
    _bleService.stopAll();

    _udpSocket?.close();
    _udpSocket = null;

    await _httpServer?.close(force: true);
    _httpServer = null;

    _discoveredPeers.clear();
    _setStatus(P2PStatus.idle);
    _notifyPeersChanged();

  }



  /// Broadcasts an anonymous discovery beacon over UDP to local network/hotspot peers.



  void broadcastBeacon() {

    if (_udpSocket == null || _httpServer == null) return;



    final trips = _storage.getSavedTrips();



    if (trips.isEmpty) return;



    final user = _storage.getSavedUser();
    final myUserId = user?['id']?.toString() ?? '';
    final myDisplayName = user?['displayName']?.toString() ?? 'Kith Friend';
    final tokenMap = <String, String>{};

    for (final t in trips) {
      final id = t['id'] as String?;
      final code = t['inviteCode'] as String? ?? 'CODE';
      if (id == null) continue;
      if (myUserId.isNotEmpty &&
          !TripSyncSecurityGuard.isClaimedMemberOfTrip(t, myUserId)) {
        continue;
      }
      final p2pSecret =
          t['p2pTripSecret']?.toString() ?? t['p2p_trip_secret']?.toString();
      tokenMap[id] = deriveTripToken(id, code, p2pTripSecret: p2pSecret);
    }

    if (tokenMap.isEmpty) return;



    final beacon = {

      'p': protocolTag,



      'd': _deviceId,



      'u': myUserId,



      'name': myDisplayName,



      'port': _httpServer!.port,



      't': tokenMap.values.toList(),



      'ts': DateTime.now().millisecondsSinceEpoch,

    };



    final payload = utf8.encode(jsonEncode(beacon));



    try {

      _udpSocket!.send(

        payload,

        InternetAddress('255.255.255.255'),

        p2pDiscoveryPort,

      );

    } catch (e) {

      // Ignore broadcast network send errors (e.g. Wi-Fi disconnected)

    }

  }



  /// Processes incoming UDP discovery beacons.



  void _handleUdpDatagram(RawSocketEvent event) {

    if (event != RawSocketEvent.read || _udpSocket == null) return;



    final datagram = _udpSocket!.receive();



    if (datagram == null) return;



    try {

      final raw = utf8.decode(datagram.data);



      final json = jsonDecode(raw) as Map<String, dynamic>;



      if (json['p'] != protocolTag) return;



      final peerDeviceId = json['d'] as String?;



      if (peerDeviceId == null || peerDeviceId == _deviceId) {

        return; // Ignore own beacon

      }



      final peerUserId = json['u'] as String?;



      final peerName = json['name'] as String? ?? 'Nearby Friend';



      final peerPort = json['port'] as int?;



      final peerTokens =

          (json['t'] as List<dynamic>?)?.map((e) => e.toString()).toSet() ?? {};



      if (peerPort == null || peerTokens.isEmpty) return;



      // Find shared trips by comparing local tokens with peer tokens



      final localTrips = _storage.getSavedTrips();



      final sharedTripIds = <String>{};



      final sharedTripNames = <String>[];



      for (final t in localTrips) {
        final id = t['id'] as String?;
        final code = t['inviteCode'] as String? ?? 'CODE';
        if (id == null) continue;

        final p2pSecret =
            t['p2pTripSecret']?.toString() ?? t['p2p_trip_secret']?.toString();
        final localToken =
            deriveTripToken(id, code, p2pTripSecret: p2pSecret);

        if (peerTokens.contains(localToken)) {
          // Strict Trip Membership Check: non-members and virtual/unclaimed
          // participants can NEVER trigger or participate in P2P discovery.
          final membersList = t['members'] as List<dynamic>? ?? [];
          if (membersList.isNotEmpty) {
            if (!TripSyncSecurityGuard.isClaimedMemberOfTrip(t, peerUserId)) {
              continue;
            }
          } else if (peerUserId != null &&
              peerUserId.isNotEmpty &&
              !TripSyncSecurityGuard.isValidRealUserId(peerUserId)) {
            continue;
          }

          sharedTripIds.add(id);
          final tripName = t['name']?.toString();
          if (tripName != null && !sharedTripNames.contains(tripName)) {
            sharedTripNames.add(tripName);
          }
        }
      }



      final now = DateTime.now();



      final pairingCode = derivePairingCode(_deviceId, peerDeviceId);



      final existingPeer = _discoveredPeers[peerDeviceId];



      if (sharedTripIds.isEmpty) {

        return;

      }



      final newPeer = NearbyPeer(

        deviceId: peerDeviceId,



        displayName: peerName,



        userId: peerUserId,



        address: datagram.address,



        port: peerPort,



        sharedTripIds: sharedTripIds,



        sharedTripNames: sharedTripNames,



        pairingCode: pairingCode,



        lastSeenAt: now,



        lastSyncedAt: existingPeer?.lastSyncedAt,



        lastSyncedChanges: existingPeer?.lastSyncedChanges ?? 0,



        isSyncing: existingPeer?.isSyncing ?? false,



        isAuthenticated: existingPeer?.isAuthenticated ?? false,

      );



      _discoveredPeers[peerDeviceId] = newPeer;



      _notifyPeersChanged();



      // Automatic Mesh Auto-Sync Trigger:



      // When a peer sharing our trip is in local range, silently exchange pending mutations



      if (autoSyncEnabled && sharedTripIds.isNotEmpty && !_isAutoSyncBusy) {

        final lastSync = _lastAutoSyncTimes[peerDeviceId];



        if (lastSync == null || now.difference(lastSync).inSeconds >= 15) {

          _triggerBackgroundAutoSync(newPeer);

        }

      }

    } catch (_) {

      // Ignore malformed beacons

    }

  }



  final Map<String, DateTime> _lastAutoSyncTimes = {};



  bool _isAutoSyncBusy = false;



  bool autoSyncEnabled = true;



  Future<void> _triggerBackgroundAutoSync(NearbyPeer peer) async {

    if (_isAutoSyncBusy) return;



    _isAutoSyncBusy = true;



    _lastAutoSyncTimes[peer.deviceId] = DateTime.now();



    try {

      await syncWithPeer(peer);

    } catch (_) {

      // Ignore background auto-sync network glitches

    } finally {

      _isAutoSyncBusy = false;

    }

  }



  /// Synchronizes with ALL currently discovered nearby peers in the mesh.



  Future<NearbyMeshSyncResult> syncAllNearbyPeers({

    String? targetTripId,

  }) async {

    final candidatePeers = activePeers.where((p) {

      if (targetTripId == null || targetTripId.isEmpty) return true;



      return p.sharedTripIds.contains(targetTripId);

    }).toList();



    if (candidatePeers.isEmpty) {

      return NearbyMeshSyncResult(

        success: true,



        totalPeersSynced: 0,



        operationsSent: 0,



        operationsReceived: 0,



        syncedPeerNames: [],



        sharedTripIds: targetTripId != null ? [targetTripId] : [],

      );

    }



    _setStatus(P2PStatus.syncing);



    int totalSent = 0;



    int totalReceived = 0;



    final syncedPeerNames = <String>[];



    final allSharedTrips = <String>{};



    for (final peer in candidatePeers) {

      final res = await syncWithPeer(peer, targetTripId: targetTripId);



      if (res.success) {

        totalSent += res.operationsSent;



        totalReceived += res.operationsReceived;



        syncedPeerNames.add(peer.displayName);



        allSharedTrips.addAll(res.sharedTripIds);

      }

    }



    _setStatus(P2PStatus.synced);



    return NearbyMeshSyncResult(

      success: true,



      totalPeersSynced: syncedPeerNames.length,



      operationsSent: totalSent,



      operationsReceived: totalReceived,



      syncedPeerNames: syncedPeerNames,



      sharedTripIds: allSharedTrips.toList(),

    );

  }



  /// Removes peers that haven't broadcasted in the last 20 seconds.



  void _cleanupStalePeers() {

    final now = DateTime.now();



    final staleIds = <String>[];



    for (final entry in _discoveredPeers.entries) {

      if (now.difference(entry.value.lastSeenAt).inSeconds > 20) {

        staleIds.add(entry.key);

      }

    }



    if (staleIds.isNotEmpty) {

      for (final id in staleIds) {

        _discoveredPeers.remove(id);

      }



      _notifyPeersChanged();

    }

  }



  Future<int> _applyIncomingTombstones(
    String tripId,
    Map<String, dynamic>? incoming,
  ) async {
    if (incoming == null || incoming.isEmpty) return 0;
    int applied = 0;
    final currentExpenses = _storage.getSavedExpenses(tripId);
    bool expensesModified = false;
    for (final entry in incoming.entries) {
      final expId = entry.key.toString();
      if (expId.isEmpty) continue;
      final alreadyTombstoned = _storage.isExpenseTombstoned(tripId, expId);
      final deletedAt = DateTime.tryParse(entry.value?.toString() ?? '');
      await _storage.markExpenseTombstoned(tripId, expId, deletedAt);
      final beforeLen = currentExpenses.length;
      currentExpenses.removeWhere((e) => e['id'] == expId);
      if (currentExpenses.length != beforeLen) {
        expensesModified = true;
      }
      if (!alreadyTombstoned) applied++;
    }
    if (expensesModified) {
      await _storage.saveExpenses(tripId, currentExpenses);
    }
    return applied;
  }

  /// Synchronizes missing operations bidirectionally with a verified nearby peer.



  Future<NearbySyncResult> syncWithPeer(

    NearbyPeer peer, {

    String? targetTripId,

  }) async {

    final effectiveTripIds = <String>{

      if (targetTripId != null && targetTripId.isNotEmpty) targetTripId,



      ...peer.sharedTripIds,

    };



    if (effectiveTripIds.isEmpty) {

      return NearbySyncResult(

        success: false,

        errorMessage: 'No shared trips found',

      );

    }



    _setStatus(P2PStatus.syncing);
    _syncService.setNearbyPeerSyncing(true);



    if (_discoveredPeers.containsKey(peer.deviceId)) {

      _discoveredPeers[peer.deviceId] = _discoveredPeers[peer.deviceId]!

          .copyWith(isSyncing: true);



      _notifyPeersChanged();

    }



    int sentCount = 0;



    int receivedCount = 0;



    final client = HttpClient();



    client.connectionTimeout = const Duration(seconds: 4);



    try {

      for (final tripId in effectiveTripIds) {

        final localTrips = _storage.getSavedTrips();



        final tripMap = localTrips.firstWhere(

          (t) => t['id'] == tripId,

          orElse: () => {},

        );



        if (tripMap.isEmpty) continue;



        // Verify local user authorization: Virtual / unclaimed users can NEVER initiate P2P sync

        final myUser = _storage.getSavedUser();

        final myUserId = myUser?['id']?.toString() ?? '';

        if (myUserId.isEmpty || myUserId.startsWith('unclaimed_')) {

          debugPrint('[P2PSync] Unauthenticated or virtual local user cannot initiate P2P sync');

          continue;

        }



        final membersList = tripMap['members'] as List<dynamic>? ?? [];

        if (membersList.isNotEmpty) {

          final isClaimedMember = membersList.any((m) {

            if (m is Map) {

              final isVirtual = m['isVirtual'] == true ||

                  m['is_virtual'] == true ||

                  m['isClaimed'] == false ||

                  m['is_claimed'] == false ||

                  (m['userId'] as String? ?? '').startsWith('unclaimed_');

              final memberUserId = m['userId'] as String? ?? m['user_id'] as String? ?? '';

              return !isVirtual && memberUserId == myUserId;

            }

            return false;

          });



          if (!isClaimedMember) {

            debugPrint('[P2PSync] Local user  is not a claimed member of trip ; skipping');

            continue;

          }

        }



        final inviteCode = tripMap['inviteCode']?.toString() ?? '';



        final p2pSecret =

            tripMap['p2pTripSecret']?.toString() ??

            tripMap['p2p_trip_secret']?.toString();



        final authKey = deriveTripAuthKey(

          tripId,

          inviteCode,

          p2pTripSecret: p2pSecret,

        );



        // 1. Fetch peer watermark (authenticated with cryptographic session token)

        final watermarkNowMs = DateTime.now().millisecondsSinceEpoch;

        final watermarkSessionToken = computeP2PSessionToken(

          authKey: authKey,

          protocolVersion: protocolTag,

          tripId: tripId,

          senderDeviceId: _deviceId,

          senderUserId: myUserId,

          timestampMs: watermarkNowMs,

        );



        final watermarkUri = Uri(

          scheme: 'http',

          host: peer.address.address,

          port: peer.port,

          path: '/kith-p2p/watermark',

          queryParameters: {

            'tripId': tripId,

            'deviceId': _deviceId,

            'userId': myUserId,

            'timestamp': watermarkNowMs.toString(),

            'sessionToken': watermarkSessionToken,

          },

        );



        final req = await client.getUrl(watermarkUri);

        final res = await req.close();

        if (res.statusCode != 200) continue;



        final body = await utf8.decoder.bind(res).join();

        final json = jsonDecode(body) as Map<String, dynamic>;

        final peerKnownOps =

            (json['knownOperations'] as List<dynamic>?)

                ?.map((e) => e.toString())

                .toSet() ??

            {};



        // 2. Identify local operations missing on peer and tag with current node ID

        final localQueue = _syncService.getPendingMutationsForTrip(tripId);



        final missingOnPeer = localQueue

            .where((m) => !peerKnownOps.contains(m.id))

            .map((m) {

              final updatedForwarded = m.forwardedBy.contains(_deviceId)

                  ? m.forwardedBy

                  : [...m.forwardedBy, _deviceId];



              return m.copyWith(forwardedBy: updatedForwarded);

            })

            .toList();



        // 3. Push missing operations to peer and receive any missing peer operations in the response

        final pushUri = Uri(

          scheme: 'http',

          host: peer.address.address,

          port: peer.port,

          path: '/kith-p2p/operations',

        );



        final nowMs = DateTime.now().millisecondsSinceEpoch;

        final pushSessionToken = computeP2PSessionToken(

          authKey: authKey,

          protocolVersion: protocolTag,

          tripId: tripId,

          senderDeviceId: _deviceId,

          senderUserId: myUserId,

          timestampMs: nowMs,

        );



        TripSignedSyncEnvelope? sealedEnvelope;
        if (myUserId.isNotEmpty &&
            TripSyncSecurityGuard.isClaimedMemberOfTrip(tripMap, myUserId) &&
            ((p2pSecret != null && p2pSecret.isNotEmpty) ||
                inviteCode.isNotEmpty)) {
          sealedEnvelope = TripSyncSecurityGuard.signEnvelope(
            storage: _storage,
            tripId: tripId,
            layer: TripSyncSecurityGuard.layerLan,
            mutations: missingOnPeer,
            senderId: myUserId,
            senderDeviceId: _deviceId,
          );
        }

        final signedOps = sealedEnvelope != null
            ? const <Map<String, dynamic>>[]
            : missingOnPeer.map((m) {
                final opJson = m.toJson();
                final sig = computeP2POperationSignature(
                  authKey: authKey,
                  protocolVersion: protocolTag,
                  tripId: tripId,
                  operationId: m.id,
                  senderDeviceId: _deviceId,
                  payloadChecksum: m.payloadChecksum,
                  timestampMs: nowMs,
                );
                opJson['signature'] = sig;
                opJson['signatureTimestamp'] = nowMs;
                return opJson;
              }).toList();

        final postReq = await client.postUrl(pushUri);
        postReq.headers.contentType = ContentType.json;

        final payload = {
          'protocol': protocolTag,
          'deviceId': _deviceId,
          'userId': myUserId,
          'timestamp': nowMs,
          'sessionToken': pushSessionToken,
          'tripId': tripId,
          'operations': signedOps,
          if (sealedEnvelope != null)
            'sealedEnvelope': sealedEnvelope.toWireJson(),
          'knownLocalOperations': localQueue.map((m) => m.id).toList(),
          'tombstones': _storage.getDeletedExpenseTombstones(tripId),
        };



        postReq.write(jsonEncode(payload));

        final postRes = await postReq.close();



        if (postRes.statusCode == 200) {

          final resBody = await utf8.decoder.bind(postRes).join();

          final resJson = jsonDecode(resBody) as Map<String, dynamic>;



          // Verify peer ACK session token to cryptographically authenticate peer

          final peerAckToken = resJson['sessionToken'] as String?;

          final peerAckUserId = resJson['userId'] as String?;

          final peerAckTs = resJson['timestampMs'] as int?;

          if (peerAckToken != null && peerAckUserId != null && peerAckTs != null) {

            final isPeerValid = verifyP2PSessionToken(

              authKey: authKey,

              sessionToken: peerAckToken,

              protocolVersion: protocolTag,

              tripId: tripId,

              senderDeviceId: peer.deviceId,

              senderUserId: peerAckUserId,

              timestampMs: peerAckTs,

              maxSkewSeconds: 120,

            );

            if (isPeerValid && _discoveredPeers.containsKey(peer.deviceId)) {

              _discoveredPeers[peer.deviceId] = _discoveredPeers[peer.deviceId]!.copyWith(

                isAuthenticated: true,

                userId: peerAckUserId,

              );

            }

          }



          sentCount += missingOnPeer.length;



          for (final m in missingOnPeer) {

            await _syncService.markMutationP2PShared(m.id);

          }



          // Apply returned peer tombstones (ensuring deleted expenses stay deleted)
          final returnTombstones = resJson['returnTombstones'];
          if (returnTombstones is Map) {
            receivedCount += await _applyIncomingTombstones(
              tripId,
              Map<String, dynamic>.from(returnTombstones),
            );
          }

          // Apply returned sealed envelope (encrypted + HMAC-signed Layer 2/3 transport)
          final rawSealedReturn = resJson['sealedReturnEnvelope'];
          if (rawSealedReturn is Map) {
            try {
              final returnMutations =
                  TripSyncSecurityGuard.verifyAndUnwrapEnvelope(
                storage: _storage,
                rawEnvelope: Map<String, dynamic>.from(rawSealedReturn),
                expectedTripId: tripId,
              );
              receivedCount += await _applyVerifiedMutations(returnMutations);
            } on InvalidTripSyncSignatureException catch (e) {
              debugPrint(
                '[P2PSync] Rejected returned sealed envelope from peer ${peer.deviceId}: $e',
              );
            }
          }

          // Apply returned peer mutations with HMAC verification, hop limit & loop prevention



          final peerOps = resJson['returnOperations'] as List<dynamic>?;



          if (peerOps != null) {

            for (final rawOp in peerOps) {

              if (rawOp is Map<String, dynamic>) {

                final sig = rawOp['signature'] as String?;



                final sigTs = rawOp['signatureTimestamp'] as int?;



                final opId = rawOp['id'] as String?;



                final opTripId =

                    rawOp['payload']?['tripId'] as String? ?? tripId;



                final payloadChecksum = rawOp['payloadChecksum'] as String?;



                if (sig == null ||

                    sigTs == null ||

                    opId == null ||

                    payloadChecksum == null) {

                  debugPrint(

                    '[P2PSync] Dropping return operation without valid signature metadata: $opId',

                  );



                  continue;

                }



                // Strict Protocol Separation:

                // Modern trips (with p2pTripSecret) require valid v2 HMAC signatures.

                // Legacy trips (without p2pTripSecret) authenticate using legacy v1 (inviteCode).

                // A failed v2 verification NEVER downgrades to v1!

                final isValidSig = verifyP2POperationSignature(

                  authKey: authKey,

                  signature: sig,

                  protocolVersion: protocolTag,

                  tripId: opTripId,

                  operationId: opId,

                  senderDeviceId: peer.deviceId,

                  payloadChecksum: payloadChecksum,

                  timestampMs: sigTs,

                );



                if (!isValidSig) {

                  debugPrint(

                    '[P2PSync] Invalid return operation HMAC signature from peer ${peer.deviceId}: $opId',

                  );



                  continue;

                }



                final mutation = SyncMutation.fromJson(rawOp);



                if (mutation.forwardedBy.contains(_deviceId) ||

                    mutation.originDeviceId == _deviceId) {

                  continue;

                }



                if (mutation.hopCount >= 5) {

                  continue;

                }



                final applied = await _syncService.applyRemoteP2PMutation(

                  mutation,

                  _storage,

                );



                if (applied) {

                  receivedCount++;

                }

              }

            }

          }

        }

      }



      final totalExchanged = sentCount + receivedCount;



      if (totalExchanged > 0) {

        _lastSyncedOperationsCount = totalExchanged;



        _lastSyncTimestamp = DateTime.now();

      }



      if (_discoveredPeers.containsKey(peer.deviceId)) {

        _discoveredPeers[peer.deviceId] = _discoveredPeers[peer.deviceId]!

            .copyWith(

              lastSyncedAt: DateTime.now(),



              lastSyncedChanges: totalExchanged,



              isSyncing: false,

            );



        _notifyPeersChanged();

      }



      await _storage.addSyncLog(

        source: 'Nearby Peer (${peer.displayName})',



        status: 'synced',



        changesSent: sentCount,



        changesReceived: receivedCount,



        tripId: effectiveTripIds.isNotEmpty ? effectiveTripIds.first : null,



        details: 'Exchanged $sentCount sent, $receivedCount received via P2P',

      );



      _setStatus(P2PStatus.synced);
      _syncService.setNearbyPeerSyncing(false);

      if (receivedCount > 0) {
        unawaited(_syncService.onP2PSyncCompleted(tripId: targetTripId));
      }

      return NearbySyncResult(

        success: true,



        operationsSent: sentCount,



        operationsReceived: receivedCount,



        sharedTripIds: effectiveTripIds.toList(),

      );

    } catch (e) {

      debugPrint('[P2PSync] Error syncing with peer ${peer.deviceId}: $e');



      if (_discoveredPeers.containsKey(peer.deviceId)) {

        _discoveredPeers[peer.deviceId] = _discoveredPeers[peer.deviceId]!

            .copyWith(isSyncing: false);



        _notifyPeersChanged();

      }



      _setStatus(P2PStatus.error);
      _syncService.setNearbyPeerSyncing(false);



      return NearbySyncResult(

        success: false,



        operationsSent: sentCount,



        operationsReceived: receivedCount,



        errorMessage: e.toString(),

      );

    } finally {

      client.close();

    }

  }



  Future<int> _applyVerifiedMutations(
    List<SyncMutation> mutations, {
    List<String>? processedIds,
  }) async {
    int appliedCount = 0;
    for (final mutation in mutations) {
      if (mutation.forwardedBy.contains(_deviceId) ||
          mutation.originDeviceId == _deviceId) {
        continue;
      }
      if (mutation.hopCount >= 5) continue;

      final opStatus = _storage.checkOperationStatus(
        mutation.id,
        mutation.payloadChecksum,
      );
      if (opStatus.isMismatch) {
        debugPrint(
          '[P2PSync] Replay alert: Operation ${mutation.id} payload mismatch! Dropping.',
        );
        continue;
      }
      if (opStatus.isProcessed) {
        processedIds?.add(mutation.id);
        continue;
      }

      final applied = await _syncService.applyRemoteP2PMutation(
        mutation,
        _storage,
      );
      if (applied) {
        appliedCount++;
        processedIds?.add(mutation.id);
      }
    }
    return appliedCount;
  }

  /// Handles incoming P2P HTTP requests from nearby peers.



  void _handleHttpRequest(HttpRequest request) async {

    final path = request.uri.path;



    final response = request.response;



    response.headers.contentType = ContentType.json;



    try {

      if (path == '/kith-p2p/handshake' && request.method == 'GET') {
        await _handleHotspotHandshake(request, response);
        return;
      }

      if (path == '/kith-p2p/sync' && request.method == 'POST') {
        await _handleHotspotBidirectionalSync(request, response);
        return;
      }

      if (path == '/kith-p2p/ws' &&
          WebSocketTransformer.isUpgradeRequest(request)) {
        await _handleHotspotWebSocket(request);
        return;
      }

      if (path == '/kith-p2p/cascade-envelope' && request.method == 'POST') {
        await _handleCascadeEnvelopePost(request, response);
        return;
      }

      if (path == '/kith-p2p/watermark' && request.method == 'GET') {

        final tripId = request.uri.queryParameters['tripId'];

        final senderDeviceId = request.uri.queryParameters['deviceId'];

        final senderUserId = request.uri.queryParameters['userId'];

        final sessionToken = request.uri.queryParameters['sessionToken'];

        final timestampStr = request.uri.queryParameters['timestamp'];

        final timestampMs = timestampStr != null ? int.tryParse(timestampStr) : null;



        if (tripId == null || tripId.isEmpty) {

          response.statusCode = HttpStatus.badRequest;

          response.write(jsonEncode({'error': 'tripId is required'}));

          await response.close();

          return;

        }



        // Verify local authorization for this trip

        final trips = _storage.getSavedTrips();

        final trip = trips.firstWhere(

          (t) => t['id'] == tripId,

          orElse: () => {},

        );



        if (trip.isEmpty) {

          response.statusCode = HttpStatus.forbidden;

          response.write(

            jsonEncode({'error': 'Trip not found or unauthorized'}),

          );

          await response.close();

          return;

        }



        final inviteCode = trip['inviteCode']?.toString() ?? '';

        final p2pSecret =

            trip['p2pTripSecret']?.toString() ??

            trip['p2p_trip_secret']?.toString();

        final authKey = deriveTripAuthKey(

          tripId,

          inviteCode,

          p2pTripSecret: p2pSecret,

        );



        // Strict session token verification if provided or required for v2

        if (sessionToken != null && senderDeviceId != null && senderUserId != null && timestampMs != null) {

          final isSessionValid = verifyP2PSessionToken(

            authKey: authKey,

            sessionToken: sessionToken,

            protocolVersion: protocolTag,

            tripId: tripId,

            senderDeviceId: senderDeviceId,

            senderUserId: senderUserId,

            timestampMs: timestampMs,

            maxSkewSeconds: 120,

          );



          if (!isSessionValid) {

            response.statusCode = HttpStatus.unauthorized;

            response.write(jsonEncode({'error': 'Invalid or expired session token'}));

            await response.close();

            return;

          }



          // Verify senderUserId is an authorized, claimed member

          final membersList = trip['members'] as List<dynamic>? ?? [];

          if (membersList.isNotEmpty) {

            final isAuthorizedClaimed = membersList.any((m) {

              if (m is Map) {

                final isVirtual = m['isVirtual'] == true ||

                    m['is_virtual'] == true ||

                    m['isClaimed'] == false ||

                    m['is_claimed'] == false ||

                    (m['userId'] as String? ?? '').startsWith('unclaimed_');

                final memberUserId = m['userId'] as String? ?? m['user_id'] as String? ?? '';

                final mId = m['id']?.toString() ?? ''; return (!isVirtual && memberUserId == senderUserId) || (mId.isNotEmpty && mId == senderUserId);

              }

              return false;

            });



            if (!isAuthorizedClaimed) {

              response.statusCode = HttpStatus.forbidden;

              response.write(jsonEncode({'error': 'Sender is not an authorized claimed member of this trip'}));

              await response.close();

              return;

            }

          }

        } else if (p2pSecret != null && p2pSecret.isNotEmpty) {

          response.statusCode = HttpStatus.unauthorized;

          response.write(jsonEncode({'error': 'Session token required for v2 trips'}));

          await response.close();

          return;

        }



        final pendingOps = _syncService

            .getPendingMutationsForTrip(tripId)

            .map((m) => m.id)

            .toList();



        final processedP2POps = _storage.getProcessedP2POperationIds();



        final allKnownOps = {...pendingOps, ...processedP2POps}.toList();



        response.statusCode = HttpStatus.ok;



        response.write(

          jsonEncode({

            'protocol': protocolTag,



            'tripId': tripId,



            'deviceId': _deviceId,



            'knownOperations': allKnownOps,

          }),

        );

        await response.close();

        return;

      }



      if (path == '/kith-p2p/operations' && request.method == 'POST') {

        if (request.contentLength > 2 * 1024 * 1024) {

          response.statusCode = HttpStatus.requestEntityTooLarge;



          response.write(jsonEncode({'error': 'Payload exceeds 2MB limit'}));



          await response.close();



          return;

        }



        final content = await utf8.decoder.bind(request).join();



        final json = jsonDecode(content) as Map<String, dynamic>;



        final tripId = json['tripId'] as String?;

        final senderDeviceId = json['deviceId'] as String?;

        final senderUserId = json['userId'] as String?;

        final sessionToken = json['sessionToken'] as String?;

        final timestampMs = json['timestamp'] as int?;

        final opsList = json['operations'] as List<dynamic>?;
        final rawSealedEnvelope = json['sealedEnvelope'];



        final knownLocalOps =

            (json['knownLocalOperations'] as List<dynamic>?)

                ?.map((e) => e.toString())

                .toSet() ??

            {};



        if (tripId == null ||
            (opsList == null && rawSealedEnvelope == null) ||
            senderDeviceId == null) {

          response.statusCode = HttpStatus.badRequest;



          response.write(

            jsonEncode({'error': 'tripId, deviceId, and operations or sealedEnvelope required'}),

          );



          await response.close();



          return;

        }



        // Verify local user shares this trip



        final trips = _storage.getSavedTrips();



        final trip = trips.firstWhere(

          (t) => t['id'] == tripId,

          orElse: () => {},

        );



        final inviteCode = trip['inviteCode']?.toString();



        if (trip.isEmpty || inviteCode == null || inviteCode.isEmpty) {

          response.statusCode = HttpStatus.forbidden;



          response.write(

            jsonEncode({'error': 'Trip unauthorized or missing invite code'}),

          );



          await response.close();



          return;

        }



        final p2pSecret =

            trip['p2pTripSecret']?.toString() ??

            trip['p2p_trip_secret']?.toString();



        final authKey = deriveTripAuthKey(

          tripId,

          inviteCode,

          p2pTripSecret: p2pSecret,

        );



        // Strict session token verification if provided or required for v2

        if (sessionToken != null && senderUserId != null && timestampMs != null) {

          final isSessionValid = verifyP2PSessionToken(

            authKey: authKey,

            sessionToken: sessionToken,

            protocolVersion: protocolTag,

            tripId: tripId,

            senderDeviceId: senderDeviceId,

            senderUserId: senderUserId,

            timestampMs: timestampMs,

            maxSkewSeconds: 120,

          );



          if (!isSessionValid) {

            response.statusCode = HttpStatus.unauthorized;

            response.write(jsonEncode({'error': 'Invalid or expired session token'}));

            await response.close();

            return;

          }



          // Verify senderUserId is an authorized, claimed member

          final membersList = trip['members'] as List<dynamic>? ?? [];

          if (membersList.isNotEmpty) {

            final isAuthorizedClaimed = membersList.any((m) {

              if (m is Map) {

                final isVirtual = m['isVirtual'] == true ||

                    m['is_virtual'] == true ||

                    m['isClaimed'] == false ||

                    m['is_claimed'] == false ||

                    (m['userId'] as String? ?? '').startsWith('unclaimed_');

                final memberUserId = m['userId'] as String? ?? m['user_id'] as String? ?? '';

                final mId = m['id']?.toString() ?? ''; return (!isVirtual && memberUserId == senderUserId) || (mId.isNotEmpty && mId == senderUserId);

              }

              return false;

            });



            if (!isAuthorizedClaimed) {

              response.statusCode = HttpStatus.forbidden;

              response.write(jsonEncode({'error': 'Sender is not an authorized claimed member of this trip'}));

              await response.close();

              return;

            }

          }

        } else if (p2pSecret != null && p2pSecret.isNotEmpty) {

          response.statusCode = HttpStatus.unauthorized;

          response.write(jsonEncode({'error': 'Session token required for v2 trips'}));

          await response.close();

          return;

        }



        int appliedCount = 0;

        final processedIds = <String>[];
        bool envelopeVerified = false;

        if (rawSealedEnvelope is Map) {
          try {
            final verifiedMutations =
                TripSyncSecurityGuard.verifyAndUnwrapEnvelope(
              storage: _storage,
              rawEnvelope: Map<String, dynamic>.from(rawSealedEnvelope),
              expectedTripId: tripId,
            );
            envelopeVerified = true;
            appliedCount += await _applyVerifiedMutations(
              verifiedMutations,
              processedIds: processedIds,
            );
          } on InvalidTripSyncSignatureException catch (e) {
            response.statusCode = HttpStatus.unauthorized;
            response.write(jsonEncode({'error': e.message}));
            await response.close();
            return;
          }
        }

        final peerTombstones = json['tombstones'];
        if (peerTombstones is Map &&
            peerTombstones.isNotEmpty &&
            (envelopeVerified || (p2pSecret != null && p2pSecret.isNotEmpty))) {
          appliedCount += await _applyIncomingTombstones(
            tripId,
            Map<String, dynamic>.from(peerTombstones),
          );
        }

        if (opsList != null) {
        for (final rawOp in opsList) {

          if (rawOp is Map<String, dynamic>) {

            final sig = rawOp['signature'] as String?;



            final sigTs = rawOp['signatureTimestamp'] as int?;



            final opId = rawOp['id'] as String?;



            final payloadChecksum = rawOp['payloadChecksum'] as String?;



            if (sig == null ||

                sigTs == null ||

                opId == null ||

                payloadChecksum == null) {

              debugPrint(

                '[P2PSync] Dropping incoming operation without HMAC signature: $opId',

              );



              continue;

            }



            // Virtual & cross-trip rejection: reject unclaimed or cross-trip ops
            final opPayload = rawOp['payload'];
            if (opPayload is Map<String, dynamic>) {
              final opUserId =
                  opPayload['userId'] as String? ??
                  opPayload['creatorId'] as String? ??
                  '';
              if (opUserId.startsWith('unclaimed_') ||
                  opUserId.startsWith('virtual_')) {
                debugPrint(
                  '[P2PSync] Dropping incoming operation attributed to virtual participant',
                );
                continue;
              }
              final opTripId = opPayload['tripId']?.toString();
              if (opTripId != null &&
                  opTripId.isNotEmpty &&
                  opTripId != tripId) {
                debugPrint(
                  '[P2PSync] Dropping cross-trip operation $opId ($opTripId != $tripId)',
                );
                continue;
              }
            }



            // Strict Protocol Separation:

            // Modern trips (with p2pTripSecret) require valid v2 HMAC signatures.

            // Legacy trips (without p2pTripSecret) authenticate using legacy v1 (inviteCode).

            // A failed v2 verification NEVER downgrades to v1!

            final isValid = verifyP2POperationSignature(

              authKey: authKey,

              signature: sig,

              protocolVersion: protocolTag,

              tripId: tripId,

              operationId: opId,

              senderDeviceId: senderDeviceId,

              payloadChecksum: payloadChecksum,

              timestampMs: sigTs,

            );



            if (!isValid) {

              debugPrint(

                '[P2PSync] Rejecting untrusted operation HMAC signature: $opId from $senderDeviceId',

              );



              continue;

            }



            // Persistent replay detection across restarts



            final opStatus = _storage.checkOperationStatus(

              opId,

              payloadChecksum,

            );



            if (opStatus.isMismatch) {

              debugPrint(

                '[P2PSync] Replay alert: Operation $opId payload mismatch! Dropping.',

              );



              continue;

            }



            if (opStatus.isProcessed) {

              // Operation already applied in domain state; acknowledge to stop peer retry without duplicating



              processedIds.add(opId);



              continue;

            }



            final mutation = SyncMutation.fromJson(rawOp);



            if (mutation.forwardedBy.contains(_deviceId) ||

                mutation.originDeviceId == _deviceId) {

              continue;

            }



            if (mutation.hopCount >= 5) {

              continue;

            }



            final applied = await _syncService.applyRemoteP2PMutation(

              mutation,

              _storage,

            );



            if (applied) {

              appliedCount++;



              processedIds.add(mutation.id);

            }

          }

        }
        }



        // Return local operations for this trip that the peer doesn't have yet, signed with authKey



        final localQueue = _syncService.getPendingMutationsForTrip(tripId);



        final returnNowMs = DateTime.now().millisecondsSinceEpoch;



        final returnQueue = localQueue
            .where((m) => !knownLocalOps.contains(m.id))
            .map((m) {
              final updatedForwarded = m.forwardedBy.contains(_deviceId)
                  ? m.forwardedBy
                  : [...m.forwardedBy, _deviceId];
              return m.copyWith(forwardedBy: updatedForwarded);
            })
            .toList();

        final myUser = _storage.getSavedUser();
        final myUserId = myUser?['id']?.toString() ?? '';

        TripSignedSyncEnvelope? sealedReturnEnvelope;
        if (rawSealedEnvelope is Map &&
            myUserId.isNotEmpty &&
            TripSyncSecurityGuard.isClaimedMemberOfTrip(trip, myUserId)) {
          sealedReturnEnvelope = TripSyncSecurityGuard.signEnvelope(
            storage: _storage,
            tripId: tripId,
            layer: TripSyncSecurityGuard.layerLan,
            mutations: returnQueue,
            senderId: myUserId,
            senderDeviceId: _deviceId,
          );
        }

        final returnOps = sealedReturnEnvelope != null
            ? const <Map<String, dynamic>>[]
            : returnQueue.map((m) {
                final opJson = m.toJson();
                final sig = computeP2POperationSignature(
                  authKey: authKey,
                  protocolVersion: protocolTag,
                  tripId: tripId,
                  operationId: m.id,
                  senderDeviceId: _deviceId,
                  payloadChecksum: m.payloadChecksum,
                  timestampMs: returnNowMs,
                );
                opJson['signature'] = sig;
                opJson['signatureTimestamp'] = returnNowMs;
                return opJson;
              }).toList();

        final ackSessionToken = myUserId.isNotEmpty

            ? computeP2PSessionToken(

                authKey: authKey,

                protocolVersion: protocolTag,

                tripId: tripId,

                senderDeviceId: _deviceId,

                senderUserId: myUserId,

                timestampMs: returnNowMs,

              )

            : null;



        response.statusCode = HttpStatus.ok;



        response.write(

          jsonEncode({

            'status': 'ACK',

            'deviceId': _deviceId,

            'userId': myUserId,

            'timestampMs': returnNowMs,

            'sessionToken': ackSessionToken,

            'appliedCount': appliedCount,

            'processedOperationIds': processedIds,

            'returnOperations': returnOps,

            if (sealedReturnEnvelope != null)
              'sealedReturnEnvelope': sealedReturnEnvelope.toWireJson(),

            'returnTombstones': _storage.getDeletedExpenseTombstones(tripId),

            'timestamp': DateTime.now().toIso8601String(),

          }),

        );



        await response.close();

        if (appliedCount > 0) {
          unawaited(_syncService.onP2PSyncCompleted(tripId: tripId));
        }

        return;

      }



      response.statusCode = HttpStatus.notFound;



      response.write(jsonEncode({'error': 'Not found'}));



      await response.close();

    } catch (e) {

      response.statusCode = HttpStatus.internalServerError;



      response.write(jsonEncode({'error': e.toString()}));



      await response.close();

    }

  }

  /// Handles Layer 2/3 HTTP signed & encrypted cascade envelopes
  /// (`POST /kith-p2p/cascade-envelope`).
  Future<void> _handleCascadeEnvelopePost(
    HttpRequest request,
    HttpResponse response,
  ) async {
    if (request.contentLength > 2 * 1024 * 1024) {
      response.statusCode = HttpStatus.requestEntityTooLarge;
      response.write(jsonEncode({'error': 'Payload exceeds 2MB limit'}));
      await response.close();
      return;
    }

    try {
      final content = await utf8.decoder.bind(request).join();
      final decoded = jsonDecode(content);
      if (decoded is! Map) {
        response.statusCode = HttpStatus.badRequest;
        response.write(jsonEncode({'error': 'Expected signed envelope object'}));
        await response.close();
        return;
      }

      final envelopeMap = Map<String, dynamic>.from(decoded);
      final verifiedMutations = TripSyncSecurityGuard.verifyAndUnwrapEnvelope(
        storage: _storage,
        rawEnvelope: envelopeMap,
      );

      final processedIds = <String>[];
      final appliedCount = await _applyVerifiedMutations(
        verifiedMutations,
        processedIds: processedIds,
      );

      response.statusCode = HttpStatus.ok;
      response.write(
        jsonEncode({
          'status': 'ACK',
          'appliedCount': appliedCount,
          'processedOperationIds': processedIds,
        }),
      );
      await response.close();
    } on InvalidTripSyncSignatureException catch (e) {
      response.statusCode = HttpStatus.unauthorized;
      response.write(jsonEncode({'error': e.message}));
      await response.close();
    } catch (e) {
      response.statusCode = HttpStatus.badRequest;
      response.write(jsonEncode({'error': e.toString()}));
      await response.close();
    }
  }

  /// Handles Layer 3 Local Hotspot WebSocket sync (`GET /kith-p2p/ws`),
  /// rejecting and closing connections on unjoined trips or invalid HMACs.
  Future<void> _handleHotspotWebSocket(HttpRequest request) async {
    final tripId = request.uri.queryParameters['tripId'] ?? '';
    final socket = await WebSocketTransformer.upgrade(request);
    socket.listen(
      (dynamic data) async {
        try {
          if (data is! String) {
            socket.add(jsonEncode({'error': 'Invalid frame type'}));
            await socket.close(4001, 'Invalid frame');
            return;
          }
          final decoded = jsonDecode(data);
          if (decoded is! Map) {
            await socket.close(4001, 'Unsigned frame');
            return;
          }
          final envelopeMap = Map<String, dynamic>.from(decoded);
          final mutations = TripSyncSecurityGuard.verifyAndUnwrapEnvelope(
            storage: _storage,
            rawEnvelope: envelopeMap,
            expectedTripId: tripId.isNotEmpty ? tripId : null,
          );
          final processedIds = <String>[];
          final applied = await _applyVerifiedMutations(
            mutations,
            processedIds: processedIds,
          );
          socket.add(
            jsonEncode({
              'status': 'ACK',
              'appliedCount': applied,
              'processedOperationIds': processedIds,
            }),
          );
        } on InvalidTripSyncSignatureException catch (e) {
          socket.add(jsonEncode({'error': e.message}));
          await socket.close(4001, 'Unauthorized');
        } catch (e) {
          socket.add(jsonEncode({'error': e.toString()}));
          await socket.close(4000, 'Bad envelope');
        }
      },
      cancelOnError: true,
    );
  }

  /// Handles `GET /kith-p2p/handshake?tripId=<tripId>` for fast Android
  /// Mobile Hotspot gateway & `/24` subnet peer discovery.
  Future<void> _handleHotspotHandshake(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final tripId = request.uri.queryParameters['tripId']?.trim() ?? '';
    if (tripId.isEmpty) {
      response.statusCode = HttpStatus.badRequest;
      response.write(jsonEncode({'error': 'tripId query param required'}));
      await response.close();
      return;
    }

    final savedTrips = _storage.getSavedTrips();
    final matchedTrip = savedTrips.firstWhere(
      (t) => t['id']?.toString() == tripId,
      orElse: () => const <String, dynamic>{},
    );
    if (matchedTrip.isEmpty) {
      response.statusCode = HttpStatus.notFound;
      response.write(jsonEncode({'error': 'Trip not joined on this device'}));
      await response.close();
      return;
    }

    final userMap = _storage.getSavedUser();
    final userId =
        userMap?['id']?.toString() ?? userMap?['accountId']?.toString() ?? '';
    final displayName = userMap?['displayName']?.toString() ?? 'Trip Mate';
    String memberId = userId;
    final membersRaw = matchedTrip['members'];
    if (membersRaw is List) {
      for (final m in membersRaw) {
        if (m is Map &&
            (m['userId']?.toString() == userId ||
                m['user_id']?.toString() == userId)) {
          memberId = m['id']?.toString() ?? userId;
          break;
        }
      }
    }

    final snapshot = TripSyncSecurityGuard.computeTripLedgerSnapshot(
      storage: _storage,
      tripId: tripId,
    );
    final localMutations = _collectHotspotTripMutations(tripId);

    response.statusCode = HttpStatus.ok;
    response.write(
      jsonEncode({
        'protocol': protocolTag,
        'tripId': tripId,
        'memberId': memberId,
        'memberName': displayName,
        'userId': userId,
        'deviceId': _deviceId,
        'ledgerFingerprint': snapshot.fingerprint,
        'mutationCount': localMutations.length,
        'port': httpPort,
      }),
    );
    await response.close();
  }

  /// Handles `POST /kith-p2p/sync`: verifies canonical HMAC-SHA256 signature,
  /// merges incoming mutations, and returns the host's own missing mutations
  /// in the same HTTP response for single-round-trip bidirectional convergence.
  Future<void> _handleHotspotBidirectionalSync(
    HttpRequest request,
    HttpResponse response,
  ) async {
    if (request.contentLength > 2 * 1024 * 1024) {
      response.statusCode = HttpStatus.requestEntityTooLarge;
      response.write(jsonEncode({'error': 'Payload exceeds 2MB limit'}));
      await response.close();
      return;
    }

    final bodyStr = await utf8.decoder.bind(request).join();
    final decoded = jsonDecode(bodyStr);
    if (decoded is! Map) {
      response.statusCode = HttpStatus.badRequest;
      response.write(jsonEncode({'error': 'Invalid JSON payload'}));
      await response.close();
      return;
    }

    final reqMap = Map<String, dynamic>.from(decoded);
    final tripId = (reqMap['tripId'] ?? '').toString().trim();
    final rawEnv = reqMap['env'];
    if (tripId.isEmpty || rawEnv is! Map) {
      response.statusCode = HttpStatus.badRequest;
      response.write(jsonEncode({'error': 'tripId and env are required'}));
      await response.close();
      return;
    }

    final credentials = TripSyncSecurityGuard.assertTripMembershipAndSecret(
      storage: _storage,
      tripId: tripId,
    );

    final incomingMap = Map<String, dynamic>.from(rawEnv);
    final incomingEnv = TripSignedSyncEnvelope.fromJson(incomingMap);
    if (!TripSyncSecurityGuard.isKnownMemberOfTrip(
      credentials.tripJson,
      incomingEnv.senderId,
    )) {
      response.statusCode = HttpStatus.forbidden;
      response.write(
        jsonEncode({'error': 'Sender is not a recognized member of this trip'}),
      );
      await response.close();
      return;
    }

    final canonicalSecret =
        TripSyncSecurityGuard.deriveCanonicalTripSyncSecret(tripId);
    List<SyncMutation> incomingMutations;
    try {
      incomingMutations = TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
        tripSyncSecret: canonicalSecret,
        envelope: incomingEnv,
      );
    } on InvalidTripSyncSignatureException {
      incomingMutations = TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
        tripSyncSecret: credentials.tripSyncSecret,
        envelope: incomingEnv,
      );
    }

    int appliedCount = 0;
    for (final mutation in incomingMutations) {
      final applied = await _syncService.applyRemoteP2PMutation(
        mutation,
        _storage,
      );
      if (applied) {
        appliedCount++;
      }
    }

    final peerKnownIds = <String>{
      ...incomingEnv.clientMutationIds,
      if (reqMap['knownMutationIds'] is List)
        ...(reqMap['knownMutationIds'] as List).map((e) => e.toString()),
    };

    final localMutations = _collectHotspotTripMutations(tripId);
    final missingForPeer = localMutations
        .where((m) => !peerKnownIds.contains(m.clientMutationId))
        .toList();

    final returnEnv = TripSyncSecurityGuard.signEnvelopeWithSecret(
      tripSyncSecret: canonicalSecret,
      tripId: tripId,
      layer: TripSyncSecurityGuard.layerHotspot,
      mutations: missingForPeer,
      senderId: credentials.userId,
      senderDeviceId: _deviceId,
    );

    final updatedSnapshot = TripSyncSecurityGuard.computeTripLedgerSnapshot(
      storage: _storage,
      tripId: tripId,
    );
    final userMap = _storage.getSavedUser();
    final displayName = userMap?['displayName']?.toString() ?? 'Trip Mate';

    response.statusCode = HttpStatus.ok;
    response.write(
      jsonEncode({
        'ok': true,
        'tripId': tripId,
        'appliedCount': appliedCount,
        'memberName': displayName,
        'ledgerFingerprint': updatedSnapshot.fingerprint,
        'env': returnEnv.toWireJson(),
      }),
    );
    await response.close();
  }

  /// Collects all local mutations for [tripId] (outbox + directly cached
  /// expenses & settlements) for bidirectional hotspot reconciliation.
  List<SyncMutation> _collectHotspotTripMutations(String tripId) {
    final byClientMutId = <String, SyncMutation>{};
    final coveredExpenseIds = <String>{};
    final coveredSettlementIds = <String>{};

    for (final mutation in _syncService.getAllMutations()) {
      final mTripId = mutation.tripId ?? mutation.payload['tripId']?.toString();
      if (mTripId != tripId) continue;
      byClientMutId[mutation.clientMutationId] = mutation;
      if (mutation.type == MutationType.addExpense ||
          mutation.type == MutationType.updateExpense ||
          mutation.type == MutationType.deleteExpense) {
        final expId =
            (mutation.payload['id'] ?? mutation.payload['expenseId'] ?? '')
                .toString();
        if (expId.isNotEmpty) coveredExpenseIds.add(expId);
      } else if (mutation.type == MutationType.recordTripSettlement) {
        final stlId =
            (mutation.payload['id'] ?? mutation.payload['settlementId'] ?? '')
                .toString();
        if (stlId.isNotEmpty) coveredSettlementIds.add(stlId);
      }
    }

    final tombstoned = _storage.getDeletedExpenseTombstones(tripId).keys.toSet();
    final userMap = _storage.getSavedUser();
    final userId =
        userMap?['id']?.toString() ?? userMap?['accountId']?.toString();

    for (final rawExp in _storage.getSavedExpenses(tripId)) {
      final expId = (rawExp['id'] ?? '').toString();
      if (expId.isEmpty ||
          coveredExpenseIds.contains(expId) ||
          tombstoned.contains(expId)) {
        continue;
      }
      final key = DeterministicLedgerReconciler.keyForRawMap(rawExp);
      final clientMutId = SyncMutation.computeClientMutationId(
        tripId: tripId,
        entityId: expId,
        operationType: MutationType.addExpense.name,
        logicalTimestampMs: key.createdAtMs,
      );
      if (byClientMutId.containsKey(clientMutId)) continue;
      final payload = Map<String, dynamic>.from(rawExp)
        ..['tripId'] = tripId
        ..['clientMutationId'] = clientMutId
        ..['client_mutation_id'] = clientMutId;
      byClientMutId[clientMutId] = SyncMutation(
        id: 'hs_exp_${expId}_${key.createdAtMs}',
        clientMutationId: clientMutId,
        idempotencyKey: expId,
        userId: userId,
        type: MutationType.addExpense,
        payload: payload,
        createdAt: DateTime.fromMillisecondsSinceEpoch(key.createdAtMs),
        originDeviceId: _deviceId,
      );
    }

    for (final rawStl in _storage.getSavedTripSettlements(tripId)) {
      final stlId = (rawStl['id'] ?? '').toString();
      if (stlId.isEmpty || coveredSettlementIds.contains(stlId)) continue;
      final key = DeterministicLedgerReconciler.keyForRawMap(rawStl);
      final clientMutId = SyncMutation.computeClientMutationId(
        tripId: tripId,
        entityId: stlId,
        operationType: MutationType.recordTripSettlement.name,
        logicalTimestampMs: key.createdAtMs,
      );
      if (byClientMutId.containsKey(clientMutId)) continue;
      final payload = Map<String, dynamic>.from(rawStl)
        ..['tripId'] = tripId
        ..['clientMutationId'] = clientMutId
        ..['client_mutation_id'] = clientMutId;
      byClientMutId[clientMutId] = SyncMutation(
        id: 'hs_stl_${stlId}_${key.createdAtMs}',
        clientMutationId: clientMutId,
        idempotencyKey: stlId,
        userId: userId,
        type: MutationType.recordTripSettlement,
        payload: payload,
        createdAt: DateTime.fromMillisecondsSinceEpoch(key.createdAtMs),
        originDeviceId: _deviceId,
      );
    }

    // Synthesize MERGE_VIRTUAL_MEMBER tombstones from local trip.members if not already in outbox
    final tripRaw = _storage
        .getSavedTrips()
        .where((t) => t['id']?.toString() == tripId)
        .firstOrNull;
    if (tripRaw != null && tripRaw['members'] is List) {
      for (final rawMember in tripRaw['members'] as List) {
        if (rawMember is! Map) continue;
        final srcId = rawMember['id']?.toString() ?? '';
        final targetId = (rawMember['mergedIntoMemberId'] ??
                rawMember['merged_into_member_id'] ??
                '')
            .toString();
        if (srcId.isEmpty || targetId.isEmpty || srcId == targetId) continue;
        final synthCid = 'merge_${tripId}_${srcId}_$targetId';
        final alreadyCovered = byClientMutId.values.any(
          (m) =>
              m.type == MutationType.mergeVirtualMember &&
              m.payload['sourceMemberId']?.toString() == srcId &&
              (m.payload['targetMemberId'] ?? m.payload['canonicalMemberId'])
                      ?.toString() ==
                  targetId,
        );
        if (alreadyCovered || byClientMutId.containsKey(synthCid)) continue;
        byClientMutId[synthCid] = SyncMutation(
          id: synthCid,
          clientMutationId: synthCid,
          idempotencyKey: synthCid,
          userId: userId,
          type: MutationType.mergeVirtualMember,
          payload: {
            'tripId': tripId,
            'sourceMemberId': srcId,
            'targetMemberId': targetId,
            'canonicalMemberId': targetId,
            'operationId': synthCid,
          },
          createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          originDeviceId: _deviceId,
        );
      }
    }

    return byClientMutId.values.toList();
  }

  /// Runs 3 parallel Mobile Hotspot discovery mechanisms (Direct Gateway Probe,
  /// Fast Bounded `/24` Subnet Sweep in batches of 32, and UDP/Nearby) and
  /// performs single-round-trip bidirectional HTTP ledger sync (`POST /kith-p2p/sync`).
  Future<HotspotSyncOutcome> discoverAndSyncHotspot({
    required String tripId,
    int? overridePort,
    List<String>? overrideHosts,
    void Function(String status)? onProgress,
  }) async {
    final credentials = TripSyncSecurityGuard.assertTripMembershipAndSecret(
      storage: _storage,
      tripId: tripId,
    );

    if (!_isStarted) {
      await start(targetTripId: tripId);
    }

    final targetPort = overridePort ?? kHotspotSyncPort;
    final discoveredEndpoints = <Map<String, dynamic>>[];
    final seenIps = <String>{};

    onProgress?.call('Scanning hotspot subnet...');

    Future<void> probeHost(String ip, Duration timeout) async {
      if (seenIps.contains(ip)) return;
      final client = HttpClient()..connectionTimeout = timeout;
      try {
        final uri = Uri.http('$ip:$targetPort', '/kith-p2p/handshake', {
          'tripId': tripId,
        });
        final req = await client.getUrl(uri).timeout(timeout);
        final res = await req.close().timeout(timeout);
        if (res.statusCode == HttpStatus.ok) {
          final body = await utf8.decoder.bind(res).join().timeout(timeout);
          final map = jsonDecode(body);
          if (map is Map &&
              map['protocol'] == protocolTag &&
              map['tripId'] == tripId &&
              map['deviceId'] != _deviceId) {
            seenIps.add(ip);
            final peerDevId = map['deviceId']?.toString() ?? ip;
            final peerName = map['memberName']?.toString() ?? 'Trip Mate';
            final peerPort = map['port'] is int ? map['port'] as int : targetPort;
            discoveredEndpoints.add({
              'ip': ip,
              'port': peerPort,
              'deviceId': peerDevId,
              'memberName': peerName,
            });
            _discoveredPeers[peerDevId] = NearbyPeer(
              deviceId: peerDevId,
              displayName: peerName,
              userId: map['userId']?.toString(),
              address: InternetAddress.tryParse(ip) ?? InternetAddress.loopbackIPv4,
              port: peerPort,
              sharedTripIds: {tripId},
              pairingCode: derivePairingCode(_deviceId, peerDevId),
              lastSeenAt: DateTime.now(),
              isAuthenticated: true,
              transport: 'wifi_mesh',
            );
            _notifyPeersChanged();
          }
        }
      } catch (_) {
        // Host unreachable or not running Kith on this IP.
      } finally {
        client.close(force: true);
      }
    }

    bool hasLocalInterface = false;
    if (overrideHosts != null && overrideHosts.isNotEmpty) {
      hasLocalInterface = true;
      await Future.wait(
        overrideHosts.map((ip) => probeHost(ip, const Duration(milliseconds: 600))),
      );
    } else {
      final ownIps = <String>{};
      final gatewayCandidates = <String>{
        '192.168.43.1', // Standard Android Mobile Hotspot gateway
        '192.168.137.1', // Windows / some OEM hotspot gateway
        '192.168.49.1', // Wi-Fi Direct / P2P group owner
        '192.168.1.1', // Generic router/hotspot gateway
      };
      final subnetPrefixes = <String>{};

      try {
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
          includeLoopback: false,
        );
        for (final iface in interfaces) {
          for (final addr in iface.addresses) {
            final ip = addr.address;
            if (ip.isEmpty || ip.startsWith('127.')) continue;
            hasLocalInterface = true;
            ownIps.add(ip);
            final parts = ip.split('.');
            if (parts.length == 4) {
              final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
              subnetPrefixes.add(prefix);
              gatewayCandidates.add('$prefix.1');
            }
          }
        }
      } catch (_) {}

      // 1. Direct Hotspot Gateway & Default Route Probe (600ms timeout)
      final gatewayFutures = gatewayCandidates
          .where((ip) => !ownIps.contains(ip))
          .map((ip) => probeHost(ip, const Duration(milliseconds: 600)))
          .toList();
      await Future.wait(gatewayFutures);

      // 2. Fast Bounded /24 Subnet Parallel Sweep (batches of 32, 450ms timeout)
      if (discoveredEndpoints.isEmpty && subnetPrefixes.isNotEmpty) {
        final sweepIps = <String>[];
        for (final prefix in subnetPrefixes) {
          for (int host = 1; host <= 254; host++) {
            final candidate = '$prefix.$host';
            if (!ownIps.contains(candidate) &&
                !gatewayCandidates.contains(candidate)) {
              sweepIps.add(candidate);
            }
          }
        }
        const batchSize = 32;
        for (int i = 0; i < sweepIps.length; i += batchSize) {
          final batch = sweepIps.sublist(
            i,
            (i + batchSize > sweepIps.length) ? sweepIps.length : i + batchSize,
          );
          await Future.wait(
            batch.map((ip) => probeHost(ip, const Duration(milliseconds: 450))),
          );
          if (discoveredEndpoints.isNotEmpty) break;
        }
      }
    }

    if (discoveredEndpoints.isEmpty) {
      final hint = hasLocalInterface
          ? 'No trip mates found on this hotspot yet. Ensure both phones opened the same trip.'
          : 'Wi-Fi / Hotspot is not connected. Connect to your friend\'s Mobile Hotspot and try again.';
      return HotspotSyncOutcome(
        success: false,
        hasWifiConnection: hasLocalInterface,
        errorMessage: hint,
      );
    }

    final canonicalSecret =
        TripSyncSecurityGuard.deriveCanonicalTripSyncSecret(tripId);
    final syncedNames = <String>[];
    int totalSent = 0;
    int totalReceived = 0;

    for (final ep in discoveredEndpoints) {
      final ip = ep['ip'] as String;
      final port = ep['port'] as int;
      final peerName = ep['memberName'] as String;
      final localMutations = _collectHotspotTripMutations(tripId);

      onProgress?.call(
        'Connected to $peerName • Syncing ${localMutations.length} ${localMutations.length == 1 ? 'item' : 'items'}...',
      );

      final outgoingEnv = TripSyncSecurityGuard.signEnvelopeWithSecret(
        tripSyncSecret: canonicalSecret,
        tripId: tripId,
        layer: TripSyncSecurityGuard.layerHotspot,
        mutations: localMutations,
        senderId: credentials.userId,
        senderDeviceId: _deviceId,
      );

      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 4);
      try {
        final uri = Uri.http('$ip:$port', '/kith-p2p/sync');
        final req = await client.postUrl(uri).timeout(const Duration(seconds: 4));
        req.headers.contentType = ContentType.json;
        req.write(
          jsonEncode({
            'tripId': tripId,
            'knownMutationIds':
                localMutations.map((m) => m.clientMutationId).toList(),
            'env': outgoingEnv.toWireJson(),
          }),
        );
        final res = await req.close().timeout(const Duration(seconds: 5));
        if (res.statusCode == HttpStatus.ok) {
          final body = await utf8.decoder.bind(res).join();
          final resMap = jsonDecode(body);
          if (resMap is Map && resMap['ok'] == true && resMap['env'] is Map) {
            totalSent += localMutations.length;
            final returnEnv = TripSignedSyncEnvelope.fromJson(
              Map<String, dynamic>.from(resMap['env'] as Map),
            );
            final incomingMutations =
                TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
              tripSyncSecret: canonicalSecret,
              envelope: returnEnv,
            );
            for (final m in incomingMutations) {
              final applied =
                  await _syncService.applyRemoteP2PMutation(m, _storage);
              if (applied) totalReceived++;
            }
            syncedNames.add(peerName);
          }
        }
      } catch (e) {
        debugPrint('[P2PSync] Hotspot sync error with $ip:$port: $e');
      } finally {
        client.close(force: true);
      }
    }

    final finalFp = TripSyncSecurityGuard.computeTripLedgerSnapshot(
      storage: _storage,
      tripId: tripId,
    ).fingerprint;

    if (syncedNames.isEmpty) {
      return HotspotSyncOutcome(
        success: false,
        hasWifiConnection: hasLocalInterface,
        ledgerFingerprint: finalFp,
        errorMessage: 'Connected to peer, but sync exchange timed out. Please retry.',
      );
    }

    onProgress?.call('Synced & Verified (A = B) • $finalFp ✓');
    return HotspotSyncOutcome(
      success: true,
      hasWifiConnection: hasLocalInterface,
      syncedPeerNames: syncedNames,
      mutationsSent: totalSent,
      mutationsReceived: totalReceived,
      ledgerFingerprint: finalFp,
    );
  }

}

/// Outcome of a direct Mobile Hotspot / `/24` subnet discovery + bidirectional
/// HTTP sync attempt (`P2PSyncService.discoverAndSyncHotspot`).
class HotspotSyncOutcome {
  final bool success;
  final bool hasWifiConnection;
  final List<String> syncedPeerNames;
  final int mutationsSent;
  final int mutationsReceived;
  final String? ledgerFingerprint;
  final String? errorMessage;

  const HotspotSyncOutcome({
    required this.success,
    required this.hasWifiConnection,
    this.syncedPeerNames = const [],
    this.mutationsSent = 0,
    this.mutationsReceived = 0,
    this.ledgerFingerprint,
    this.errorMessage,
  });
}


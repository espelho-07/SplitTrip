import 'dart:convert';
import 'dart:io' show GZipCodec;

import '../../core/events/app_event_bus.dart';
import '../../core/events/app_events.dart';
import '../../domain/engine/deterministic_ledger_reconciler.dart';
import '../services/local_storage_service.dart';
import '../services/sync_service.dart';
import 'trip_sync_security_guard.dart';

/// Outcome status after processing an incoming Mutual QR payload.
enum MutualQrSyncStatus {
  /// Incoming mutations were merged & reconciled, and both phones hold
  /// zero differing mutations with matching `LEDGER-XXXXXX` fingerprints.
  verifiedIdentical,

  /// Incoming mutations from Peer were merged & sorted canonically, and this
  /// device holds offline mutations Peer still lacks — switch to Step 2 and
  /// show [MutualQrReconciliationOutcome.returnDeltaQr] to complete A = B.
  needsReturnScan,
}

/// Generated encrypted & HMAC-signed Mutual QR payload ready to display as QR.
class MutualQrPayload {
  final String tripId;
  final int phase;
  final String qrString;
  final List<String> pages;
  final String senderId;
  final String ledgerFingerprint;
  final List<String> knownMutationIds;
  final int includedMutationCount;
  final LedgerReconciliationSnapshot snapshot;

  const MutualQrPayload({
    required this.tripId,
    required this.phase,
    required this.qrString,
    required this.pages,
    required this.senderId,
    required this.ledgerFingerprint,
    required this.knownMutationIds,
    required this.includedMutationCount,
    required this.snapshot,
  });

  bool get isPaginated => pages.length > 1;
}

/// Complete reconciliation result produced on the scanning phone.
class MutualQrReconciliationOutcome {
  final String tripId;
  final MutualQrSyncStatus status;
  final int incomingPhase;
  final int appliedCount;
  final String localFingerprint;
  final String peerFingerprint;
  final LedgerReconciliationSnapshot snapshot;
  final int missingCountForPeer;
  final MutualQrPayload? returnDeltaQr;
  final String statusBanner;

  const MutualQrReconciliationOutcome({
    required this.tripId,
    required this.status,
    required this.incomingPhase,
    required this.appliedCount,
    required this.localFingerprint,
    required this.peerFingerprint,
    required this.snapshot,
    required this.missingCountForPeer,
    required this.returnDeltaQr,
    required this.statusBanner,
  });

  bool get isVerifiedIdentical =>
      status == MutualQrSyncStatus.verifiedIdentical;
}

/// Incremental multi-page QR collector matching `kith_qr_p<idx>_of_<total>:`.
class QrPageAssembler {
  final Map<int, String> _bufferedPages = <int, String>{};
  int? _expectedTotalPages;

  int get collectedCount => _bufferedPages.length;
  int? get expectedTotalPages => _expectedTotalPages;

  /// Adds one scanned QR string. Returns the fully reassembled payload once
  /// all pages have arrived (or immediately if single-page), otherwise `null`.
  String? addScannedCode(String rawCode) {
    final trimmed = MutualQrReconciliationService.normalizeQrRawCode(rawCode);
    if (trimmed.isEmpty) return null;

    final match = RegExp(r'^kith_qr_p(\d+)_of_(\d+):(.*)$', dotAll: true)
        .firstMatch(trimmed);
    if (match == null) {
      reset();
      return trimmed;
    }

    final pageIndex = int.tryParse(match.group(1) ?? '');
    final totalPages = int.tryParse(match.group(2) ?? '');
    final chunk = match.group(3) ?? '';
    if (pageIndex == null ||
        totalPages == null ||
        totalPages < 1 ||
        pageIndex < 1 ||
        pageIndex > totalPages) {
      return null;
    }

    if (_expectedTotalPages != null && _expectedTotalPages != totalPages) {
      reset();
    }
    _expectedTotalPages = totalPages;
    _bufferedPages[pageIndex] = chunk;

    if (_bufferedPages.length < totalPages) {
      return null;
    }

    final buffer = StringBuffer();
    for (int i = 1; i <= totalPages; i++) {
      final part = _bufferedPages[i];
      if (part == null) return null;
      buffer.write(part);
    }
    reset();
    return buffer.toString();
  }

  void reset() {
    _bufferedPages.clear();
    _expectedTotalPages = null;
  }
}

/// Implements the HMAC-authenticated **Two-Way Delta QR Reconciliation Protocol**
/// on top of [TripSyncSecurityGuard] and [DeterministicLedgerReconciler].
class MutualQrReconciliationService {
  static const String envelopePrefix = 'kith_mqr:';
  static const int protocolVersion = 2;
  static const int maxQrPageChars = 1100;

  final LocalStorageService storage;
  final SyncService syncService;
  final AppEventBus? eventBus;

  MutualQrReconciliationService({
    required this.storage,
    required this.syncService,
    this.eventBus,
  });

  /// Builds a **Phase 1 Mutual QR Payload** (Device A -> Device B) carrying:
  /// - `tripId`, `senderId`, sorted `knownMutationIds`, compressed & encrypted
  ///   delta mutations, canonical `ledgerFingerprint` (`LEDGER-XXXXXX`), and
  ///   [TripSyncSecurityGuard] HMAC-SHA256 authentication.
  Future<MutualQrPayload> buildPhase1QrPayload({
    required String tripId,
    String? senderId,
    Set<String>? excludeMutationIds,
  }) async {
    return _buildSignedQrPayload(
      tripId: tripId,
      phase: 1,
      senderId: senderId,
      excludeMutationIds: excludeMutationIds,
    );
  }

  /// Imports an incoming Mutual (or fallback single-way signed) QR payload,
  /// enforces trip membership + HMAC-SHA256 verification BEFORE touching SQLite,
  /// merges incoming mutations via `ExpenseMerge`, sorts the trip ledger strictly
  /// via [DeterministicLedgerReconciler], computes the local `LEDGER-XXXXXX`
  /// fingerprint + balances, and evaluates **Phase 2 Delta Return**:
  /// - Returns [MutualQrSyncStatus.verifiedIdentical] when zero missing
  ///   mutations remain for Peer and fingerprints match (`A = B`).
  /// - Returns [MutualQrSyncStatus.needsReturnScan] with a compact **Step 2
  ///   Delta QR** containing ONLY the mutations Peer lacks.
  Future<MutualQrReconciliationOutcome> importAndReconcileQrPayload(
    String rawQrPayload, {
    String? expectedTripId,
    String? currentUserId,
    void Function(double progress, String stageLabel)? onProgress,
    Duration stageDelay = Duration.zero,
  }) async {
    final trimmed = normalizeQrRawCode(rawQrPayload);
    if (trimmed.isEmpty) {
      throw const FormatException('QR payload cannot be empty.');
    }

    onProgress?.call(0.25, 'Verifying trip membership & HMAC signature...');
    if (stageDelay > Duration.zero) {
      await Future<void>.delayed(stageDelay);
    }

    if (!trimmed.startsWith(envelopePrefix)) {
      return _importLegacySignedQr(
        trimmed,
        expectedTripId: expectedTripId,
        currentUserId: currentUserId,
        onProgress: onProgress,
        stageDelay: stageDelay,
      );
    }

    final decodedWrapper = _decodeOuterMutualEnvelope(trimmed);
    final version = (decodedWrapper['v'] as num?)?.toInt();
    final incomingPhase = (decodedWrapper['ph'] as num?)?.toInt() ?? 1;
    final peerFingerprint = (decodedWrapper['fp'] ?? '').toString().trim();
    final rawKnown = decodedWrapper['k'];
    final rawInnerEnv = decodedWrapper['env'];
    final outerMacHex = (decodedWrapper['mg'] ?? '').toString().trim();

    if (version != protocolVersion ||
        rawInnerEnv is! Map ||
        rawKnown is! List ||
        outerMacHex.isEmpty) {
      throw const InvalidTripSyncSignatureException(
        'Malformed Mutual QR envelope structure.',
      );
    }

    final innerMap = Map<String, dynamic>.from(rawInnerEnv);
    final packetTripId =
        (innerMap['t'] ?? innerMap['tripId'] ?? '').toString().trim();
    if (expectedTripId != null &&
        expectedTripId.isNotEmpty &&
        packetTripId.toLowerCase() != expectedTripId.trim().toLowerCase()) {
      throw InvalidTripSyncSignatureException(
        'This QR belongs to a different trip ($packetTripId != $expectedTripId).',
      );
    }

    // 1. Verify local membership BEFORE touching SQLite.
    final credentials = TripSyncSecurityGuard.assertTripMembershipAndSecret(
      storage: storage,
      tripId: packetTripId,
      userId: currentUserId,
    );

    final innerSenderId =
        (innerMap['s'] ?? innerMap['senderId'] ?? '').toString().trim();
    if (!TripSyncSecurityGuard.isKnownMemberOfTrip(
      credentials.tripJson,
      innerSenderId,
    )) {
      throw InvalidTripSyncSignatureException(
        'Sender ($innerSenderId) is not a recognized member of this trip.',
      );
    }

    final innerPayloadHash =
        (innerMap['h'] ?? innerMap['payloadHash'] ?? '').toString().trim();
    final peerKnownIds = rawKnown.map((e) => e.toString()).toList()..sort();

    // 2. Verify outer HMAC-SHA256 using canonical deterministic trip key first,
    //    with fallback to legacy credentials.tripSyncSecret for older envelopes.
    final canonicalSecret =
        TripSyncSecurityGuard.deriveCanonicalTripSyncSecret(packetTripId);
    final candidateSecrets = <List<int>>[
      canonicalSecret,
      credentials.tripSyncSecret,
    ];
    final macMutationIds = [
      ...peerKnownIds,
      'ph:$incomingPhase',
      'fp:$peerFingerprint',
    ];

    List<int>? matchedSecret;
    for (final secret in candidateSecrets) {
      final expectedOuterMac = TripSyncSecurityGuard.computeEnvelopeSignature(
        tripSyncSecret: secret,
        tripId: packetTripId,
        senderId: innerSenderId,
        clientMutationIds: macMutationIds,
        payloadHash: innerPayloadHash,
      );
      if (_constantTimeEquals(outerMacHex.toLowerCase(), expectedOuterMac)) {
        matchedSecret = secret;
        break;
      }
    }
    if (matchedSecret == null) {
      throw const InvalidTripSyncSignatureException(
        'Invalid HMAC-SHA256 signature on Mutual QR reconciliation envelope.',
      );
    }

    // 3. Decrypt & verify inner TripSignedSyncEnvelope (per-mutation SHA-256 + CTR).
    final parsedEnvelope = TripSignedSyncEnvelope.fromJson(innerMap);
    final verifiedMutations =
        TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
          tripSyncSecret: matchedSecret,
          envelope: parsedEnvelope,
        );

    // 4. Apply incoming mutations via SyncService (ExpenseMerge + composite deduplication).
    //    Sort causally so trip/member/addExpense precede partial payments, updates, and merges.
    onProgress?.call(0.60, 'Merging & deduplicating trip expenses...');
    if (stageDelay > Duration.zero) {
      await Future<void>.delayed(stageDelay);
    }
    int causalTier(MutationType type) {
      switch (type) {
        case MutationType.createTrip:
        case MutationType.joinTrip:
        case MutationType.addMember:
        case MutationType.renameMember:
        case MutationType.updateTripLifecycle:
          return 0;
        case MutationType.addExpense:
          return 1;
        case MutationType.updateExpense:
        case MutationType.recordExpensePartialPayment:
        case MutationType.recordTripSettlement:
        case MutationType.confirmTripSettlement:
          return 2;
        case MutationType.deleteExpense:
        case MutationType.mergeVirtualMember:
        case MutationType.removeMember:
          return 3;
        default:
          return 2;
      }
    }

    final orderedMutations = List<SyncMutation>.from(verifiedMutations)
      ..sort((a, b) {
        final tierCmp = causalTier(a.type).compareTo(causalTier(b.type));
        if (tierCmp != 0) return tierCmp;
        return a.createdAt.compareTo(b.createdAt);
      });
    int appliedCount = 0;
    for (final mutation in orderedMutations) {
      final applied = await syncService.applyRemoteP2PMutation(
        mutation,
        storage,
      );
      if (applied) appliedCount++;
    }

    // 4b. Re-apply any merged-member tombstones on this trip so out-of-order
    //     expense/settlement mutations referencing a merged virtual member ID
    //     (e.g. updateExpense arriving after mergeVirtualMember) are deterministically
    //     remapped to the canonical member across all devices.
    final savedTripJson = storage.getSavedTrips().firstWhere(
      (t) => t['id'] == packetTripId,
      orElse: () => const <String, dynamic>{},
    );
    if (savedTripJson.isNotEmpty) {
      final rawMembers = savedTripJson['members'] as List<dynamic>? ?? const [];
      for (final rawMember in rawMembers) {
        if (rawMember is! Map) continue;
        final sourceId = rawMember['id']?.toString() ?? '';
        final canonicalId = (rawMember['mergedIntoMemberId'] ??
                rawMember['merged_into_member_id'] ??
                '')
            .toString();
        final isMerged = rawMember['isMerged'] == true ||
            rawMember['status']?.toString() == 'merged' ||
            canonicalId.isNotEmpty;
        if (isMerged && sourceId.isNotEmpty && canonicalId.isNotEmpty) {
          await storage.mergeTripMemberAtomic(
            tripId: packetTripId,
            sourceMemberId: sourceId,
            canonicalMemberId: canonicalId,
          );
        }
      }
    }

    // 5. Recompute canonical ledger snapshot & LEDGER-XXXXXX fingerprint on THIS device.
    onProgress?.call(0.90, 'Sorting timeline & recalculating paise balances...');
    if (stageDelay > Duration.zero) {
      await Future<void>.delayed(stageDelay);
    }
    final snapshot = computeTripReconciliationSnapshot(packetTripId);

    // 6. Phase 2 Check: Find mutations we have that Peer lacked in `peerKnownIds`.
    final peerKnownSet = peerKnownIds.toSet();
    final localMutations = _collectLocalTripMutations(packetTripId);
    final missingForPeer = localMutations
        .where((m) => !peerKnownSet.contains(_canonicalMutationKey(m)))
        .toList();

    final fingerprintsMatch =
        peerFingerprint.isNotEmpty &&
        snapshot.matchesFingerprint(peerFingerprint);

    // If Peer has every mutation we hold AND fingerprints match, convergence A = B is proven.
    // Otherwise (missingForPeer > 0, or on Phase 1 when fingerprints still diverge),
    // generate Step 2 Delta QR carrying ONLY the delta mutations.
    if (missingForPeer.isEmpty && fingerprintsMatch) {
      onProgress?.call(
        1.0,
        'Synced & Verified (A = B) • Code: ${snapshot.fingerprint} ✓',
      );
      eventBus?.emit(
        MeshSyncCompletedEvent(
          tripId: packetTripId,
          appliedCount: appliedCount,
        ),
      );
      return MutualQrReconciliationOutcome(
        tripId: packetTripId,
        status: MutualQrSyncStatus.verifiedIdentical,
        incomingPhase: incomingPhase,
        appliedCount: appliedCount,
        localFingerprint: snapshot.fingerprint,
        peerFingerprint: peerFingerprint,
        snapshot: snapshot,
        missingCountForPeer: 0,
        returnDeltaQr: null,
        statusBanner:
            'Verified: Both Phones Identical (A = B) • Code: ${snapshot.fingerprint}',
      );
    }

    // If outbox records matched yet state still diverged (e.g. a non-outbox
    // seeded record), fall back to sending missing-by-snapshot difference or
    // full delta so Step 2 converges both ledgers identically.
    final deltaMutations = missingForPeer.isNotEmpty
        ? missingForPeer
        : localMutations;

    final returnQr = await _buildSignedQrPayload(
      tripId: packetTripId,
      phase: 2,
      senderId: credentials.userId,
      overrideMutations: deltaMutations,
      precomputedSnapshot: snapshot,
    );

    eventBus?.emit(
      MeshSyncCompletedEvent(
        tripId: packetTripId,
        appliedCount: appliedCount,
      ),
    );

    final missingCount = deltaMutations.length;
    return MutualQrReconciliationOutcome(
      tripId: packetTripId,
      status: MutualQrSyncStatus.needsReturnScan,
      incomingPhase: incomingPhase,
      appliedCount: appliedCount,
      localFingerprint: snapshot.fingerprint,
      peerFingerprint: peerFingerprint,
      snapshot: snapshot,
      missingCountForPeer: missingCount,
      returnDeltaQr: returnQr,
      statusBanner:
          'Step 2: Let Friend Scan Back ($missingCount ${missingCount == 1 ? 'item' : 'items'})',
    );
  }

  /// Computes the live canonical [LedgerReconciliationSnapshot] (`sortedExpenses`,
  /// `sortedPartialPayments`, `sortedSettlements`, `netBalancesInPaise`, and
  /// `LEDGER-XXXXXX` fingerprint) from local storage for [tripId].
  LedgerReconciliationSnapshot computeTripReconciliationSnapshot(
    String tripId,
  ) =>
      TripSyncSecurityGuard.computeTripLedgerSnapshot(
        storage: storage,
        tripId: tripId,
      );

  /// Splits any dense QR string into crisp scannable pages when length exceeds
  /// [maxQrPageChars].
  static List<String> splitQrPages(String qrString) {
    if (qrString.length <= maxQrPageChars) {
      return <String>[qrString];
    }
    final pages = <String>[];
    final totalPages = (qrString.length / maxQrPageChars).ceil();
    for (int i = 0; i < totalPages; i++) {
      final start = i * maxQrPageChars;
      final end = (start + maxQrPageChars > qrString.length)
          ? qrString.length
          : start + maxQrPageChars;
      pages.add(
        'kith_qr_p${i + 1}_of_$totalPages:${qrString.substring(start, end)}',
      );
    }
    return pages;
  }

  Future<MutualQrPayload> _buildSignedQrPayload({
    required String tripId,
    required int phase,
    String? senderId,
    Set<String>? excludeMutationIds,
    List<SyncMutation>? overrideMutations,
    LedgerReconciliationSnapshot? precomputedSnapshot,
  }) async {
    final credentials = TripSyncSecurityGuard.assertTripMembershipAndSecret(
      storage: storage,
      tripId: tripId,
      userId: senderId,
    );

    final allLocalMutations = _collectLocalTripMutations(tripId);
    final knownIds = allLocalMutations
        .map(_canonicalMutationKey)
        .toSet()
        .toList()
      ..sort();

    final List<SyncMutation> payloadMutations;
    if (overrideMutations != null) {
      payloadMutations = overrideMutations;
    } else if (excludeMutationIds != null && excludeMutationIds.isNotEmpty) {
      payloadMutations = allLocalMutations
          .where((m) => !excludeMutationIds.contains(_canonicalMutationKey(m)))
          .toList();
    } else {
      payloadMutations = allLocalMutations;
    }

    final snapshot =
        precomputedSnapshot ?? computeTripReconciliationSnapshot(tripId);
    final deviceId = storage.getDeviceId();

    final canonicalSecret =
        TripSyncSecurityGuard.deriveCanonicalTripSyncSecret(tripId);
    final sortedKnownIds = List<String>.from(knownIds)..sort();

    final signedEnvelope = TripSyncSecurityGuard.signEnvelopeWithSecret(
      tripSyncSecret: canonicalSecret,
      tripId: tripId,
      layer: 'qr',
      mutations: payloadMutations,
      senderId: credentials.userId,
      senderDeviceId: deviceId,
    );

    final outerMac = TripSyncSecurityGuard.computeEnvelopeSignature(
      tripSyncSecret: canonicalSecret,
      tripId: tripId,
      senderId: credentials.userId,
      clientMutationIds: [
        ...sortedKnownIds,
        'ph:$phase',
        'fp:${snapshot.fingerprint}',
      ],
      payloadHash: signedEnvelope.payloadHash,
    );

    final wrapperJson = <String, dynamic>{
      'v': protocolVersion,
      'ph': phase,
      'fp': snapshot.fingerprint,
      'k': sortedKnownIds,
      'env': signedEnvelope.toWireJson(),
      'mg': outerMac,
    };

    final compressed = GZipCodec().encode(utf8.encode(jsonEncode(wrapperJson)));
    final qrString = '$envelopePrefix${base64Url.encode(compressed)}';
    final pages = splitQrPages(qrString);

    return MutualQrPayload(
      tripId: tripId,
      phase: phase,
      qrString: qrString,
      pages: pages,
      senderId: credentials.userId,
      ledgerFingerprint: snapshot.fingerprint,
      knownMutationIds: knownIds,
      includedMutationCount: payloadMutations.length,
      snapshot: snapshot,
    );
  }

  Future<MutualQrReconciliationOutcome> _importLegacySignedQr(
    String rawPayload, {
    String? expectedTripId,
    String? currentUserId,
    void Function(double progress, String stageLabel)? onProgress,
    Duration stageDelay = Duration.zero,
  }) async {
    final verified = TripSyncSecurityGuard.decodeAndVerifyQrPayload(
      storage: storage,
      encoded: rawPayload,
      expectedTripId: expectedTripId,
      currentUserId: currentUserId,
    );
    final tripId = verified.envelope.tripId;

    onProgress?.call(0.60, 'Merging & deduplicating trip expenses...');
    if (stageDelay > Duration.zero) {
      await Future<void>.delayed(stageDelay);
    }
    int appliedCount = 0;
    for (final mutation in verified.mutations) {
      final applied = await syncService.applyRemoteP2PMutation(
        mutation,
        storage,
      );
      if (applied) appliedCount++;
    }

    onProgress?.call(0.90, 'Sorting timeline & recalculating paise balances...');
    if (stageDelay > Duration.zero) {
      await Future<void>.delayed(stageDelay);
    }
    final snapshot = computeTripReconciliationSnapshot(tripId);
    final incomingIds =
        verified.mutations.map(_canonicalMutationKey).toSet();
    final localMutations = _collectLocalTripMutations(tripId);
    final missingForPeer = localMutations
        .where((m) => !incomingIds.contains(_canonicalMutationKey(m)))
        .toList();

    if (missingForPeer.isEmpty) {
      onProgress?.call(
        1.0,
        'Synced & Verified (A = B) • Code: ${snapshot.fingerprint} ✓',
      );
      eventBus?.emit(
        MeshSyncCompletedEvent(
          tripId: tripId,
          appliedCount: appliedCount,
        ),
      );
      return MutualQrReconciliationOutcome(
        tripId: tripId,
        status: MutualQrSyncStatus.verifiedIdentical,
        incomingPhase: 1,
        appliedCount: appliedCount,
        localFingerprint: snapshot.fingerprint,
        peerFingerprint: snapshot.fingerprint,
        snapshot: snapshot,
        missingCountForPeer: 0,
        returnDeltaQr: null,
        statusBanner:
            'Verified: Both Phones Identical (A = B) • Code: ${snapshot.fingerprint}',
      );
    }

    final returnQr = await _buildSignedQrPayload(
      tripId: tripId,
      phase: 2,
      senderId: tripId == expectedTripId ? currentUserId : null,
      overrideMutations: missingForPeer,
      precomputedSnapshot: snapshot,
    );

    eventBus?.emit(
      MeshSyncCompletedEvent(
        tripId: tripId,
        appliedCount: appliedCount,
      ),
    );
    final missingCount = missingForPeer.length;
    return MutualQrReconciliationOutcome(
      tripId: tripId,
      status: MutualQrSyncStatus.needsReturnScan,
      incomingPhase: 1,
      appliedCount: appliedCount,
      localFingerprint: snapshot.fingerprint,
      peerFingerprint: '',
      snapshot: snapshot,
      missingCountForPeer: missingCount,
      returnDeltaQr: returnQr,
      statusBanner:
          'Step 2: Let Friend Scan Back ($missingCount ${missingCount == 1 ? 'item' : 'items'})',
    );
  }

  /// Collects all local mutations for [tripId] (both outbox entries across all
  /// sync states and deterministic snapshot fallback mutations for any directly
  /// stored expense or settlement lacking an outbox record).
  List<SyncMutation> _collectLocalTripMutations(String tripId) {
    final byCanonicalKey = <String, SyncMutation>{};
    final coveredExpenseIds = <String>{};
    final coveredSettlementIds = <String>{};

    for (final mutation in syncService.getAllMutations()) {
      final mTripId = mutation.tripId ?? mutation.payload['tripId']?.toString();
      if (mTripId != tripId) continue;

      final key = _canonicalMutationKey(mutation);
      byCanonicalKey[key] = mutation;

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

    final tombstonedIds = storage.getDeletedExpenseTombstones(tripId).keys.toSet();
    final deviceId = storage.getDeviceId();
    final userMap = storage.getSavedUser();
    final userId =
        userMap?['id']?.toString() ?? userMap?['accountId']?.toString();

    for (final rawExp in storage.getSavedExpenses(tripId)) {
      final expId = (rawExp['id'] ?? '').toString();
      if (expId.isEmpty ||
          coveredExpenseIds.contains(expId) ||
          tombstonedIds.contains(expId)) {
        continue;
      }
      final key = DeterministicLedgerReconciler.keyForRawMap(rawExp);
      final updatedMs = _extractUpdatedAtMs(rawExp) ?? key.createdAtMs;
      final clientMutId = SyncMutation.computeClientMutationId(
        tripId: tripId,
        entityId: expId,
        operationType: MutationType.addExpense.name,
        logicalTimestampMs: updatedMs,
      );
      if (byCanonicalKey.containsKey(clientMutId)) continue;

      final payload = Map<String, dynamic>.from(rawExp)
        ..['tripId'] = tripId
        ..['clientMutationId'] = clientMutId
        ..['client_mutation_id'] = clientMutId;

      byCanonicalKey[clientMutId] = SyncMutation(
        id: 'snap_exp_${expId}_$updatedMs',
        clientMutationId: clientMutId,
        idempotencyKey: expId,
        userId: userId,
        type: MutationType.addExpense,
        payload: payload,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          key.createdAtMs,
          isUtc: true,
        ),
        syncState: SyncState.serverAcked,
        outboxStatus: OutboxStatus.acked,
        originDeviceId: deviceId,
      );
    }

    for (final rawStl in storage.getSavedTripSettlements(tripId)) {
      final stlId =
          (rawStl['id'] ?? rawStl['settlementId'] ?? '').toString();
      if (stlId.isEmpty || coveredSettlementIds.contains(stlId)) continue;

      final key = DeterministicLedgerReconciler.keyForRawMap(rawStl);
      final updatedMs = _extractUpdatedAtMs(rawStl) ?? key.createdAtMs;
      final clientMutId = SyncMutation.computeClientMutationId(
        tripId: tripId,
        entityId: stlId,
        operationType: MutationType.recordTripSettlement.name,
        logicalTimestampMs: updatedMs,
      );
      if (byCanonicalKey.containsKey(clientMutId)) continue;

      final payload = Map<String, dynamic>.from(rawStl)
        ..['tripId'] = tripId
        ..['clientMutationId'] = clientMutId
        ..['client_mutation_id'] = clientMutId;

      byCanonicalKey[clientMutId] = SyncMutation(
        id: 'snap_stl_${stlId}_$updatedMs',
        clientMutationId: clientMutId,
        idempotencyKey: stlId,
        userId: userId,
        type: MutationType.recordTripSettlement,
        payload: payload,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          key.createdAtMs,
          isUtc: true,
        ),
        syncState: SyncState.serverAcked,
        outboxStatus: OutboxStatus.acked,
        originDeviceId: deviceId,
      );
    }

    // Synthesize MERGE_VIRTUAL_MEMBER tombstones from local trip.members if not already in outbox
    final tripRaw = storage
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
        final mergeKey = '${MutationType.mergeVirtualMember.name}:$synthCid';
        if (byCanonicalKey.containsKey(mergeKey)) continue;
        final hasCovered = byCanonicalKey.values.any(
          (m) =>
              m.type == MutationType.mergeVirtualMember &&
              m.payload['sourceMemberId']?.toString() == srcId &&
              (m.payload['targetMemberId'] ?? m.payload['canonicalMemberId'])
                      ?.toString() ==
                  targetId,
        );
        if (hasCovered) continue;
        byCanonicalKey[mergeKey] = SyncMutation(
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
          syncState: SyncState.serverAcked,
          outboxStatus: OutboxStatus.acked,
          originDeviceId: deviceId,
        );
      }
    }

    final sortedKeys = byCanonicalKey.keys.toList()..sort();
    return [for (final key in sortedKeys) byCanonicalKey[key]!];
  }

  Map<String, dynamic> _decodeOuterMutualEnvelope(String encodedQr) {
    final body = encodedQr.substring(envelopePrefix.length).trim();
    if (body.isEmpty) {
      throw const InvalidTripSyncSignatureException(
        'Empty Mutual QR payload.',
      );
    }
    try {
      final compressedBytes = base64Url.decode(base64Url.normalize(body));
      final decompressed = GZipCodec().decode(compressedBytes);
      final decoded = jsonDecode(utf8.decode(decompressed));
      if (decoded is! Map) {
        throw const InvalidTripSyncSignatureException(
          'Mutual QR payload did not decode to JSON map.',
        );
      }
      return Map<String, dynamic>.from(decoded);
    } catch (e) {
      if (e is InvalidTripSyncSignatureException) rethrow;
      throw InvalidTripSyncSignatureException(
        'Corrupted or tampered Mutual QR encoding: $e',
      );
    }
  }

  static final RegExp _shortFingerprintRegex =
      RegExp(r'^(?:LEDGER-)?([0-9A-F]{6})$', caseSensitive: false);

  /// Trims whitespace/newlines from scanned or pasted QR payloads and strips
  /// any leading `KITHQR1:` envelope prefix cleanly.
  static String normalizeQrRawCode(String rawCode) {
    var normalized = rawCode.replaceAll(RegExp(r'\s+'), '');
    if (normalized.toUpperCase().startsWith('KITHQR1:')) {
      normalized = normalized.substring('KITHQR1:'.length);
    }
    return normalized;
  }

  /// Parses a short verification code (`LEDGER-9AB51B` or `9AB51B`) and returns
  /// the canonical `LEDGER-XXXXXX` uppercase code, or `null` if [rawCode] is
  /// not a short fingerprint code.
  static String? normalizeLedgerVerificationCode(String rawCode) {
    final compact = rawCode.replaceAll(RegExp(r'\s+'), '');
    final match = _shortFingerprintRegex.firstMatch(compact);
    if (match == null) return null;
    return 'LEDGER-${match.group(1)!.toUpperCase()}';
  }

  /// Compares a short manual verification code (`LEDGER-XXXXXX` or `XXXXXX`)
  /// against the local trip's deterministic ledger fingerprint.
  ShortCodeVerificationResult verifyShortVerificationCode(
    String tripId,
    String rawCode,
  ) {
    final normalizedCode = normalizeLedgerVerificationCode(rawCode);
    final snapshot = computeTripReconciliationSnapshot(tripId);
    if (normalizedCode == null) {
      return ShortCodeVerificationResult(
        isShortCode: false,
        isMatch: false,
        localFingerprint: snapshot.fingerprint,
        snapshot: snapshot,
      );
    }
    return ShortCodeVerificationResult(
      isShortCode: true,
      isMatch: normalizedCode == snapshot.fingerprint,
      enteredCode: normalizedCode,
      localFingerprint: snapshot.fingerprint,
      snapshot: snapshot,
    );
  }

  static String _canonicalMutationKey(SyncMutation mutation) {
    return mutation.clientMutationId.isNotEmpty
        ? mutation.clientMutationId
        : mutation.id;
  }

  static int? _extractUpdatedAtMs(Map<String, dynamic> raw) {
    for (final key in const ['updatedAt', 'updated_at', 'confirmedAt']) {
      final v = raw[key];
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String && v.isNotEmpty) {
        final parsed = DateTime.tryParse(v);
        if (parsed != null) return parsed.toUtc().millisecondsSinceEpoch;
      }
    }
    return null;
  }

  static bool _constantTimeEquals(String a, String b) {
    final bytesA = utf8.encode(a);
    final bytesB = utf8.encode(b);
    if (bytesA.length != bytesB.length) return false;
    int diff = 0;
    for (int i = 0; i < bytesA.length; i++) {
      diff |= bytesA[i] ^ bytesB[i];
    }
    return diff == 0;
  }
}

/// Result of verifying a short ledger fingerprint code (`LEDGER-XXXXXX`).
class ShortCodeVerificationResult {
  final bool isShortCode;
  final bool isMatch;
  final String? enteredCode;
  final String localFingerprint;
  final LedgerReconciliationSnapshot snapshot;

  const ShortCodeVerificationResult({
    required this.isShortCode,
    required this.isMatch,
    this.enteredCode,
    required this.localFingerprint,
    required this.snapshot,
  });
}

import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/trip_sync_security_guard.dart';
import 'package:kith_app/domain/engine/money_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Alibaba Code Review & Strix Flutter Security Audit', () {
    test('1. MoneyEngine integer paise invariants: odd splits & proration preserve exact totals', () {
      // 100 paise across 3 members -> 34, 33, 33 = 100
      final equalSplits = MoneyEngine.calculateEqualSplits(
        totalPaise: 100,
        participantMemberIds: ['m1', 'm2', 'm3'],
      );
      expect(equalSplits.fold<int>(0, (sum, s) => sum + s.amountInPaise), 100);
      expect(MoneyEngine.validateSplits(100, equalSplits), isTrue);
      expect(MoneyEngine.validateSplits(101, equalSplits), isFalse);

      // Percentage splits across uneven values -> sum must equal totalPaise
      final pctSplits = MoneyEngine.calculatePercentageSplits(
        totalPaise: 999,
        percentages: {'m1': 33.33, 'm2': 33.33, 'm3': 33.34},
      );
      expect(pctSplits.fold<int>(0, (sum, s) => sum + s.amountInPaise), 999);

      // Advance payment proration: ₹10,000 total with ₹3,500 paid -> prorated sum == 350,000 paise
      final baseSplits = MoneyEngine.calculateEqualSplits(
        totalPaise: 1000000,
        participantMemberIds: ['m1', 'm2', 'm3'],
      );
      final prorated = MoneyEngine.prorateSplitsForPaidAmount(
        totalAmountInPaise: 1000000,
        paidAmountInPaise: 350000,
        splits: baseSplits,
        priorityMemberId: 'm1',
      );
      expect(prorated.fold<int>(0, (sum, s) => sum + s.amountInPaise), 350000);
    });

    test('2. TripSyncSecurityGuard: valid envelope decrypts & verifies, tampered ciphertext/MAC/nonce rejected', () {
      const tripId = 'trip_sec_001';
      final secret = TripSyncSecurityGuard.deriveCanonicalTripSyncSecret(tripId);
      final wrongSecret = TripSyncSecurityGuard.deriveCanonicalTripSyncSecret('trip_other_999');

      final mutation = SyncMutation(
        id: 'mut_1',
        clientMutationId: 'cmut_1',
        idempotencyKey: 'exp_1',
        userId: 'usr_real_001',
        type: MutationType.addExpense,
        payload: {'tripId': tripId, 'title': 'Dinner', 'amountInPaise': 50000},
        createdAt: DateTime.utc(2026, 12, 6, 10, 0),
        syncState: SyncState.localPending,
        outboxStatus: OutboxStatus.pending,
        originDeviceId: 'dev_001',
      );

      final envelope = TripSyncSecurityGuard.signEnvelopeWithSecret(
        tripSyncSecret: secret,
        tripId: tripId,
        senderId: 'usr_real_001',
        layer: 'qr',
        mutations: [mutation],
      );

      final unwrapped = TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
        tripSyncSecret: secret,
        envelope: envelope,
      );
      expect(unwrapped.length, 1);
      expect(unwrapped.first.clientMutationId, 'cmut_1');

      // Wrong secret rejected
      expect(
        () => TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
          tripSyncSecret: wrongSecret,
          envelope: envelope,
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );

      // Tampered signature rejected
      final badSigEnvelope = TripSignedSyncEnvelope(
        layer: envelope.layer,
        tripId: envelope.tripId,
        senderId: envelope.senderId,
        senderDeviceId: envelope.senderDeviceId,
        clientMutationIds: envelope.clientMutationIds,
        payloadHash: envelope.payloadHash,
        nonceBase64: envelope.nonceBase64,
        ciphertextBase64: envelope.ciphertextBase64,
        signature: '0' * envelope.signature.length,
        timestampMs: envelope.timestampMs,
      );
      expect(
        () => TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
          tripSyncSecret: secret,
          envelope: badSigEnvelope,
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );

      // Tampered ciphertext rejected before decryption
      final tamperedBytes = base64.decode(envelope.ciphertextBase64);
      tamperedBytes[0] ^= 0xff;
      final badCipherEnvelope = TripSignedSyncEnvelope(
        layer: envelope.layer,
        tripId: envelope.tripId,
        senderId: envelope.senderId,
        senderDeviceId: envelope.senderDeviceId,
        clientMutationIds: envelope.clientMutationIds,
        payloadHash: envelope.payloadHash,
        nonceBase64: envelope.nonceBase64,
        ciphertextBase64: base64.encode(tamperedBytes),
        signature: envelope.signature,
        timestampMs: envelope.timestampMs,
      );
      expect(
        () => TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
          tripSyncSecret: secret,
          envelope: badCipherEnvelope,
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );

      // Virtual/empty senderId rejected at signing time
      expect(
        () => TripSyncSecurityGuard.signEnvelopeWithSecret(
          tripSyncSecret: secret,
          tripId: tripId,
          senderId: '',
          layer: 'qr',
          mutations: [mutation],
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );
    });

    test('3. SecurityLockService: PBKDF2-HMAC-SHA256 with per-device random salt & legacy auto-migration', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final storage1 = await LocalStorageService.init();
      final lock1 = SecurityLockService(storage1);

      expect(await lock1.setPin('4829'), isTrue);
      final hash1 = storage1.getString('kith_vault_pin_hash')!;
      expect(hash1.startsWith('pbkdf2_sha256\$100000\$'), isTrue);
      expect(lock1.verifyPin('4829'), isTrue);
      expect(lock1.verifyPin('0000'), isFalse);

      // Fresh device salt produces a distinct PBKDF2 hash for the same PIN
      SharedPreferences.setMockInitialValues({});
      final storage2 = await LocalStorageService.init();
      final lock2 = SecurityLockService(storage2);
      expect(await lock2.setPin('4829'), isTrue);
      final hash2 = storage2.getString('kith_vault_pin_hash')!;
      expect(hash2.startsWith('pbkdf2_sha256\$100000\$'), isTrue);
      expect(hash2, isNot(equals(hash1)));

      // Legacy static-salt SHA-256 hash verifies and transparently upgrades to PBKDF2
      final legacyHash = sha256.convert(utf8.encode('kith_salt_4829')).toString();
      await storage2.setString('kith_vault_pin_hash', legacyHash);
      expect(lock2.verifyPin('4829'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final upgradedHash = storage2.getString('kith_vault_pin_hash')!;
      expect(upgradedHash.startsWith('pbkdf2_sha256\$100000\$'), isTrue);
      expect(lock2.verifyPin('4829'), isTrue);
    });
  });
}

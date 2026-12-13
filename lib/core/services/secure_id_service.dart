import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../utils/kith_id_generator.dart';

/// Secure Android Keystore-backed guest ID and canonical Kith ID persistence service.
///
/// Android Keystore entries **survive app reinstalls** on the same device,
/// making this the most reliable anchor for guest identity recovery.
///
/// On true factory reset or device change, SecureStorage is also wiped —
/// in that case Layer 2 (Supabase recovery by recovery key) takes over.
class SecureIdService {
  static const String _guestIdKey = 'kith_secure_guest_id';
  static const String _kithIdKey = 'kith_secure_kith_id';
  static const String _recoveryKeySecure = 'kith_secure_recovery_key';
  static const String _sessionTokenPrefix = 'kith_secure_session_token_';

  static const Duration _keystoreTimeout = Duration(milliseconds: 2500);

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
      resetOnError: false,
    ),
  );

  /// Reads the persisted guest user ID from Android Keystore.
  /// Returns null if this is a true first-time install or after factory reset.
  Future<String?> getPersistedGuestId() async {
    try {
      return await _storage.read(key: _guestIdKey).timeout(_keystoreTimeout);
    } catch (e) {
      debugPrint('[SecureIdService] Read guest ID error: $e');
      return null;
    }
  }

  /// Reads the persisted recovery key from Android Keystore.
  Future<String?> getPersistedRecoveryKey() async {
    try {
      return await _storage.read(key: _recoveryKeySecure).timeout(_keystoreTimeout);
    } catch (e) {
      debugPrint('[SecureIdService] Read recovery key error: $e');
      return null;
    }
  }

  /// Persists guest ID and recovery key to Android Keystore.
  /// Call this whenever a guest account is created or recovered.
  Future<void> persistGuestIdentity(String guestId, String recoveryKey) async {
    try {
      await Future.wait([
        _storage.write(key: _guestIdKey, value: guestId),
        _storage.write(key: _recoveryKeySecure, value: recoveryKey),
      ]).timeout(_keystoreTimeout);
      if (kDebugMode) {
        debugPrint('[SecureIdService] Guest identity anchored to Keystore.');
      }
    } catch (e) {
      debugPrint('[SecureIdService] Write error (non-fatal): $e');
    }
  }

  /// Reads the persisted canonical Kith ID (`KITH-XXXX-XXXX`) from Android Keystore.
  Future<String?> getPersistedKithId() async {
    try {
      final raw = await _storage.read(key: _kithIdKey).timeout(_keystoreTimeout);
      if (raw == null || raw.isEmpty) return null;
      final normalized = KithIdGenerator.normalize(raw);
      return normalized.isNotEmpty ? normalized : null;
    } catch (e) {
      debugPrint('[SecureIdService] Read Kith ID error: $e');
      return null;
    }
  }

  /// Persists the canonical, immutable Kith ID (`KITH-XXXX-XXXX`) to Android Keystore.
  Future<void> persistKithId(String kithId) async {
    final normalized = KithIdGenerator.normalize(kithId);
    if (normalized.isEmpty) return;
    try {
      await _storage.write(key: _kithIdKey, value: normalized).timeout(_keystoreTimeout);
    } catch (e) {
      debugPrint('[SecureIdService] Persist Kith ID error (non-fatal): $e');
    }
  }

  /// Reads persisted cryptographic guest session token from Keystore.
  /// Never logs the session token.
  Future<String?> getPersistedSessionToken(String accountId) async {
    try {
      return await _storage
          .read(key: '$_sessionTokenPrefix$accountId')
          .timeout(_keystoreTimeout);
    } catch (_) {
      return null;
    }
  }

  /// Persists high-entropy cryptographic guest session token to Keystore.
  /// Zero logging of secrets.
  Future<void> persistSessionToken(String accountId, String sessionToken) async {
    try {
      await _storage
          .write(key: '$_sessionTokenPrefix$accountId', value: sessionToken)
          .timeout(_keystoreTimeout);
    } catch (_) {}
  }

  /// Removes guest session token on logout, revocation, or account deletion.
  Future<void> clearSessionToken(String accountId) async {
    try {
      await _storage
          .delete(key: '$_sessionTokenPrefix$accountId')
          .timeout(_keystoreTimeout);
    } catch (_) {}
  }

  Future<void> _safeDelete(String key) async {
    try {
      await _storage.delete(key: key).timeout(_keystoreTimeout);
    } catch (_) {}
  }

  /// Clears secure storage on explicit user logout or account deletion.
  Future<void> clearSecureIdentity() async {
    try {
      final deletes = <Future<void>>[
        _safeDelete(_guestIdKey),
        _safeDelete(_kithIdKey),
        _safeDelete(_recoveryKeySecure),
      ];
      try {
        final all = await _storage.readAll().timeout(_keystoreTimeout);
        for (final key in all.keys) {
          if (key.startsWith(_sessionTokenPrefix)) {
            deletes.add(_safeDelete(key));
          }
        }
      } catch (_) {}
      await Future.wait(deletes).timeout(_keystoreTimeout);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureIdService] Clear error (non-fatal): $e');
      }
    }
  }

  /// Returns true if a secure guest identity is anchored in Keystore.
  Future<bool> hasPersistedIdentity() async {
    final id = await getPersistedGuestId();
    return id != null && id.isNotEmpty;
  }
}

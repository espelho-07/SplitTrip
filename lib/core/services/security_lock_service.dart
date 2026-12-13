import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import '../../data/services/local_storage_service.dart';

class SecurityLockService extends ChangeNotifier {
  static const String _pinHashKey = 'kith_vault_pin_hash';
  static const String _pinSaltKey = 'kith_vault_pin_salt_v2';
  static const String _appLockKey = 'kith_app_lock_enabled';
  static const String _biometricsKey = 'kith_biometrics_enabled';
  static const String _pbkdf2Prefix = 'pbkdf2_sha256';
  static const int _pbkdf2Iterations = 100000;
  static const int _saltLengthBytes = 16;
  static const int _derivedKeyLengthBytes = 32;

  final LocalStorageService _storage;
  final LocalAuthentication _localAuth;
  final FlutterSecureStorage _secureStorage;
  final Random _secureRandom = Random.secure();

  bool _isLocked = false;
  bool _isAppLockEnabled = false;
  bool _isBiometricsEnabled = false;
  bool _isBiometricsSupported = false;
  Uint8List? _cachedSalt;

  SecurityLockService(
    this._storage, {
    LocalAuthentication? localAuth,
    FlutterSecureStorage? secureStorage,
  })  : _localAuth = localAuth ?? LocalAuthentication(),
        _secureStorage = secureStorage ?? const FlutterSecureStorage() {
    _init();
  }

  bool get isLocked => _isLocked;
  bool get isAppLockEnabled => _isAppLockEnabled;
  bool get isBiometricsEnabled => _isBiometricsEnabled;
  bool get isBiometricsSupported => _isBiometricsSupported;
  bool get hasPin => (_storage.getString(_pinHashKey)?.isNotEmpty ?? false);

  Future<void> _init() async {
    _isAppLockEnabled = _storage.getBool(_appLockKey) ?? false;
    _isBiometricsEnabled = _storage.getBool(_biometricsKey) ?? false;
    await _loadOrCreateDeviceSalt(createIfMissing: false);

    try {
      final isSupported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      _isBiometricsSupported = isSupported && canCheck;
    } catch (_) {
      _isBiometricsSupported = false;
    }

    if (_isAppLockEnabled && hasPin) {
      _isLocked = true;
    }
    notifyListeners();
  }

  Future<Uint8List> _loadOrCreateDeviceSalt({bool createIfMissing = true}) async {
    if (_cachedSalt != null && _cachedSalt!.length >= _saltLengthBytes) {
      return _cachedSalt!;
    }

    String? rawSalt;
    try {
      rawSalt = await _secureStorage.read(key: _pinSaltKey);
    } on MissingPluginException {
      rawSalt = _storage.getString(_pinSaltKey);
    } catch (_) {
      rawSalt = _storage.getString(_pinSaltKey);
    }

    if (rawSalt != null && rawSalt.isNotEmpty) {
      try {
        final decoded = base64Decode(rawSalt);
        if (decoded.length >= _saltLengthBytes) {
          _cachedSalt = decoded;
          return decoded;
        }
      } catch (_) {}
    }

    if (!createIfMissing) {
      return Uint8List(0);
    }

    final salt = Uint8List.fromList(
      List<int>.generate(_saltLengthBytes, (_) => _secureRandom.nextInt(256)),
    );
    final encoded = base64Encode(salt);
    try {
      await _secureStorage.write(key: _pinSaltKey, value: encoded);
    } catch (_) {
      await _storage.setString(_pinSaltKey, encoded);
    }
    _cachedSalt = salt;
    return salt;
  }

  static Uint8List _pbkdf2HmacSha256({
    required List<int> password,
    required List<int> salt,
    required int iterations,
    required int keyLength,
  }) {
    final numBlocks = (keyLength + 31) ~/ 32;
    final result = Uint8List(numBlocks * 32);
    final hmac = Hmac(sha256, password);

    for (var block = 1; block <= numBlocks; block++) {
      final blockInput = Uint8List(salt.length + 4)
        ..setRange(0, salt.length, salt)
        ..[salt.length] = (block >> 24) & 0xff
        ..[salt.length + 1] = (block >> 16) & 0xff
        ..[salt.length + 2] = (block >> 8) & 0xff
        ..[salt.length + 3] = block & 0xff;

      var u = hmac.convert(blockInput).bytes;
      final t = Uint8List.fromList(u);

      for (var i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (var j = 0; j < 32; j++) {
          t[j] ^= u[j];
        }
      }
      result.setRange((block - 1) * 32, block * 32, t);
    }
    return result.sublist(0, keyLength);
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  String _hashPinPbkdf2(
    String pin,
    Uint8List salt, {
    int iterations = _pbkdf2Iterations,
  }) {
    final digest = _pbkdf2HmacSha256(
      password: utf8.encode(pin),
      salt: salt,
      iterations: iterations,
      keyLength: _derivedKeyLengthBytes,
    );
    return '$_pbkdf2Prefix\$$iterations\$${base64Encode(salt)}\$${base64Encode(digest)}';
  }

  String _legacyHashPin(String pin) {
    return sha256.convert(utf8.encode('kith_salt_$pin')).toString();
  }

  Future<bool> setPin(String newPin) async {
    if (newPin.length != 4) return false;
    final salt = Uint8List.fromList(
      List<int>.generate(_saltLengthBytes, (_) => _secureRandom.nextInt(256)),
    );
    _cachedSalt = salt;
    final encodedSalt = base64Encode(salt);
    try {
      await _secureStorage.write(key: _pinSaltKey, value: encodedSalt);
    } catch (_) {
      await _storage.setString(_pinSaltKey, encodedSalt);
    }
    final hash = _hashPinPbkdf2(newPin, salt);
    await _storage.setString(_pinHashKey, hash);
    await setAppLockEnabled(true);
    notifyListeners();
    return true;
  }

  bool verifyPin(String enteredPin) {
    if (enteredPin.length != 4) return false;
    final storedHash = _storage.getString(_pinHashKey);
    if (storedHash == null || storedHash.isEmpty) return false;

    bool isMatch = false;
    if (storedHash.startsWith('$_pbkdf2Prefix\$')) {
      final parts = storedHash.split('\$');
      if (parts.length == 4) {
        final iterations = int.tryParse(parts[1]);
        if (iterations != null && iterations > 0) {
          try {
            final salt = base64Decode(parts[2]);
            final expected = _hashPinPbkdf2(
              enteredPin,
              salt,
              iterations: iterations,
            );
            isMatch = _constantTimeEquals(storedHash, expected);
          } catch (_) {
            isMatch = false;
          }
        }
      }
    } else {
      // Legacy static-salt SHA-256 verification with transparent auto-upgrade
      isMatch = _constantTimeEquals(storedHash, _legacyHashPin(enteredPin));
      if (isMatch) {
        unawaited(setPin(enteredPin));
      }
    }

    if (isMatch) {
      _isLocked = false;
      notifyListeners();
    }
    return isMatch;
  }

  Future<bool> authenticateWithBiometrics({String reason = 'Authenticate to access Kith Vault'}) async {
    if (!_isBiometricsSupported) return false;
    try {
      final authenticated = await _localAuth.authenticate(
        localizedReason: reason,
      );
      if (authenticated) {
        _isLocked = false;
        notifyListeners();
      }
      return authenticated;
    } on PlatformException catch (_) {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> setAppLockEnabled(bool enabled) async {
    _isAppLockEnabled = enabled;
    await _storage.setBool(_appLockKey, enabled);
    if (!enabled) {
      _isLocked = false;
    }
    notifyListeners();
  }

  Future<void> setBiometricsEnabled(bool enabled) async {
    _isBiometricsEnabled = enabled;
    await _storage.setBool(_biometricsKey, enabled);
    notifyListeners();
  }

  Future<bool> resetPinWithRecoveryKey({
    required String enteredKey,
    required String actualRecoveryKey,
    required String newPin,
  }) async {
    final cleanEntered = enteredKey.trim().toUpperCase().replaceAll(' ', '-');
    final cleanActual = actualRecoveryKey.trim().toUpperCase().replaceAll(' ', '-');
    
    if (cleanEntered == cleanActual && newPin.length == 4) {
      await setPin(newPin);
      _isLocked = false;
      notifyListeners();
      return true;
    }
    return false;
  }

  Future<void> removePin() async {
    await _storage.remove(_pinHashKey);
    await setAppLockEnabled(false);
    await setBiometricsEnabled(false);
    _isLocked = false;
    notifyListeners();
  }

  void lock() {
    if (_isAppLockEnabled && hasPin) {
      _isLocked = true;
      notifyListeners();
    }
  }

  void unlock() {
    _isLocked = false;
    notifyListeners();
  }
}

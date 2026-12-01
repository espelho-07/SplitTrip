library;

import 'dart:math';

/// Generates, validates, and normalizes canonical non-secret account IDs
/// formatted as `KITH-XXXX-XXXX` (uppercase alphanumeric, immutable per account).
class KithIdGenerator {
  KithIdGenerator._();

  // Unambiguous uppercase alphanumeric alphabet (excludes O/0, I/1 to avoid visual confusion).
  static const String _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static final RegExp _canonicalRegex = RegExp(r'^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$');

  /// Generates a cryptographically random canonical `kith_id` (`KITH-XXXX-XXXX`).
  static String generate({String? notEqualTo}) {
    final rng = Random.secure();
    for (var attempt = 0; attempt < 8; attempt++) {
      final p1 = List.generate(4, (_) => _alphabet[rng.nextInt(_alphabet.length)]).join();
      final p2 = List.generate(4, (_) => _alphabet[rng.nextInt(_alphabet.length)]).join();
      final candidate = 'KITH-$p1-$p2';
      if (notEqualTo == null || candidate != notEqualTo.trim().toUpperCase()) {
        return candidate;
      }
    }
    final fallbackP1 = List.generate(4, (_) => _alphabet[rng.nextInt(_alphabet.length)]).join();
    final fallbackP2 = List.generate(4, (_) => _alphabet[rng.nextInt(_alphabet.length)]).join();
    return 'KITH-$fallbackP1-$fallbackP2';
  }

  /// Validates canonical format `KITH-XXXX-XXXX` (uppercase alphanumeric).
  static bool isValid(String? raw) {
    if (raw == null) return false;
    return _canonicalRegex.hasMatch(raw.trim().toUpperCase());
  }

  /// Normalizes user/API input into `KITH-XXXX-XXXX` if valid, otherwise returns empty string.
  static String normalize(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    var cleaned = raw.trim().toUpperCase().replaceAll(RegExp(r'[\s\-_:]'), '');
    if (cleaned.startsWith('KITH')) {
      cleaned = cleaned.substring(4);
    }
    if (cleaned.length != 8 || !RegExp(r'^[A-Z0-9]{8}$').hasMatch(cleaned)) {
      return '';
    }
    return 'KITH-${cleaned.substring(0, 4)}-${cleaned.substring(4, 8)}';
  }
}

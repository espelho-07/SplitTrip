library;

import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/services/local_storage_service.dart';
import '../network/api_client.dart';
import 'app_config.dart';
import 'supabase_config.dart';

/// Canonical keys for dynamic runtime feature flags.
class FeatureFlagKeys {
  FeatureFlagKeys._();

  static const String enableOfflineMutations = 'enableOfflineMutations';
  static const String enableBleMeshSync = 'enableBleMeshSync';
  static const String enablePartialPayments = 'enablePartialPayments';
}

/// Centralized, reactive feature-flag engine combining [AppFlavor] defaults
/// with cached and remote overrides (`/api/version` and Supabase `app_feature_flags`).
class FeatureFlags extends ChangeNotifier {
  final AppFlavor flavor;
  final LocalStorageService? storage;

  Map<String, bool> _remoteOverrides = {};
  DateTime? _lastSyncedAt;

  static FeatureFlags? _instance;

  /// Whether an explicit app/test [FeatureFlags] instance has been registered.
  static bool get hasConfiguredInstance => _instance != null;

  /// Active [FeatureFlags] instance, falling back safely to [AppConfig.flavor] defaults.
  static FeatureFlags get current => _instance ?? FeatureFlags(flavor: AppConfig.flavor);

  /// Registers the active app-wide [FeatureFlags] instance (or clears it with `null` in tests).
  static void setInstance(FeatureFlags? instance) {
    _instance = instance;
  }

  FeatureFlags({
    AppFlavor? flavor,
    this.storage,
    Map<String, dynamic>? initialRemoteOverrides,
  }) : flavor = flavor ?? AppConfig.flavor {
    loadCachedOverrides();
    if (initialRemoteOverrides != null && initialRemoteOverrides.isNotEmpty) {
      applyRemoteOverrides(initialRemoteOverrides, persist: false, notify: false);
    }
  }

  /// Non-listening lookup for imperative handlers and callbacks, returning `null` if not provided.
  static FeatureFlags? maybeOf(BuildContext context) {
    try {
      return Provider.of<FeatureFlags?>(context, listen: false);
    } catch (_) {
      return null;
    }
  }

  /// Resolves a [FeatureFlags] from [BuildContext] if provided, else returns [current].
  static FeatureFlags watchOrDefault(BuildContext context) {
    try {
      return Provider.of<FeatureFlags>(context);
    } catch (_) {
      return current;
    }
  }

  /// Non-listening lookup for imperative handlers and callbacks.
  static FeatureFlags readOrDefault(BuildContext context) {
    try {
      return Provider.of<FeatureFlags>(context, listen: false);
    } catch (_) {
      return current;
    }
  }

  bool get isBeta => flavor == AppFlavor.beta;
  bool get isMain => flavor == AppFlavor.main;
  DateTime? get lastSyncedAt => _lastSyncedAt;

  Map<String, bool> get remoteOverrides => Map.unmodifiable(_remoteOverrides);

  /// Default flag values determined purely by [flavor].
  static Map<String, bool> defaultsForFlavor(AppFlavor flavor) {
    if (flavor == AppFlavor.beta) {
      return const {
        FeatureFlagKeys.enableOfflineMutations: true,
        FeatureFlagKeys.enableBleMeshSync: true,
        FeatureFlagKeys.enablePartialPayments: true,
      };
    }
    return const {
      FeatureFlagKeys.enableOfflineMutations: true,
      FeatureFlagKeys.enableBleMeshSync: true,
      FeatureFlagKeys.enablePartialPayments: true,
    };
  }

  bool _resolveFlag(String key) {
    if (_remoteOverrides.containsKey(key)) {
      return _remoteOverrides[key]!;
    }
    return defaultsForFlavor(flavor)[key] ?? false;
  }

  /// Whether offline mutations (SQLite + outbox writes while disconnected) are permitted.
  bool get enableOfflineMutations => _resolveFlag(FeatureFlagKeys.enableOfflineMutations);

  /// Whether BLE mesh discovery & peer-to-peer sync are active.
  bool get enableBleMeshSync => _resolveFlag(FeatureFlagKeys.enableBleMeshSync);

  /// Whether partial settlement / partial payment flows are enabled.
  bool get enablePartialPayments => _resolveFlag(FeatureFlagKeys.enablePartialPayments);

  Map<String, bool> get activeFlags => {
        FeatureFlagKeys.enableOfflineMutations: enableOfflineMutations,
        FeatureFlagKeys.enableBleMeshSync: enableBleMeshSync,
        FeatureFlagKeys.enablePartialPayments: enablePartialPayments,
      };

  /// Hydrates locally persisted overrides for [flavor] without waiting on network.
  void loadCachedOverrides() {
    if (storage == null) return;
    final cached = storage!.getCachedFeatureFlags(flavor.name);
    if (cached != null) {
      final rawOverrides = cached['overrides'];
      if (rawOverrides is Map<String, dynamic>) {
        _remoteOverrides = _extractOverrides(rawOverrides);
      } else {
        _remoteOverrides = _extractOverrides(cached);
      }
      final updatedAtStr = cached['updatedAt'] as String?;
      if (updatedAtStr != null) {
        _lastSyncedAt = DateTime.tryParse(updatedAtStr);
      }
      return;
    }

    // Fallback to previously cached version config featureFlags if dedicated cache is empty.
    final versionCache = storage!.getCachedVersionConfig();
    final versionFlags = versionCache?['featureFlags'];
    if (versionFlags is Map<String, dynamic>) {
      _remoteOverrides = _extractOverrides(versionFlags);
    }
  }

  /// Applies optional remote flag overrides from `/api/version` or Supabase.
  ///
  /// Supports both flat bool maps (`{"enableOfflineMutations": true}`) and
  /// flavor-scoped sub-maps (`{"flavorFlags": {"main": {...}, "beta": {...}}}`).
  Future<void> applyRemoteOverrides(
    Map<String, dynamic> remotePayload, {
    bool persist = true,
    bool notify = true,
  }) async {
    final before = activeFlags;
    final parsed = _extractOverrides(remotePayload);

    if (parsed.isEmpty && remotePayload.isEmpty) return;

    // Merge incoming overrides without dropping unspecified existing remote overrides
    // unless explicit flavorOverrides replaced them.
    final nextOverrides = Map<String, bool>.from(_remoteOverrides)..addAll(parsed);
    _remoteOverrides = nextOverrides;
    _lastSyncedAt = DateTime.now();

    if (persist && storage != null) {
      await storage!.saveCachedFeatureFlags(flavor.name, {
        'flavor': flavor.name,
        'overrides': _remoteOverrides,
        'updatedAt': _lastSyncedAt!.toIso8601String(),
      });
    }

    final after = activeFlags;
    final changed = before.entries.any((e) => after[e.key] != e.value);
    if (notify && changed) {
      notifyListeners();
    }
  }

  /// Replaces/resets all cached remote overrides back to pure flavor defaults.
  Future<void> resetOverrides() async {
    _remoteOverrides = {};
    _lastSyncedAt = null;
    if (storage != null) {
      await storage!.saveCachedFeatureFlags(flavor.name, {
        'flavor': flavor.name,
        'overrides': <String, bool>{},
      });
    }
    notifyListeners();
  }

  /// Fetches latest feature flag overrides from Supabase `app_feature_flags`
  /// and/or backend `/api/version` (`/version`), failing gracefully when offline.
  Future<void> refreshFromRemote({
    ApiClient? apiClient,
    SupabaseClient? supabaseClient,
    bool fetchVersionEndpoint = true,
  }) async {
    final combinedPayload = <String, dynamic>{};

    // 1. Query Supabase `app_feature_flags` table if configured or injected
    try {
      SupabaseClient? client = supabaseClient;
      if (client == null && SupabaseConfig.isConfigured) {
        try {
          client = Supabase.instance.client;
        } catch (_) {}
      }
      if (client != null) {
        final rows = await client
            .from('app_feature_flags')
            .select('flag_key, flavor, enabled')
            .inFilter('flavor', [flavor.name, 'all'])
            .timeout(const Duration(seconds: 5));

        final allFlavorMap = <String, dynamic>{};
        final specificFlavorMap = <String, dynamic>{};
        for (final row in rows) {
          final key = _canonicalKey(row['flag_key'] as String?);
          final rowFlavor = (row['flavor'] as String?)?.toLowerCase();
          final enabled = row['enabled'];
          if (key != null && enabled is bool) {
            if (rowFlavor == flavor.name) {
              specificFlavorMap[key] = enabled;
            } else if (rowFlavor == 'all') {
              allFlavorMap[key] = enabled;
            }
          }
        }
        combinedPayload.addAll(allFlavorMap);
        combinedPayload.addAll(specificFlavorMap);
      }
    } catch (e) {
      debugPrint('[FeatureFlags] Supabase refresh notice: $e');
    }

    // 2. Query backend `/version` endpoint as fallback/authoritative backend source
    if (fetchVersionEndpoint && apiClient != null) {
      try {
        final res = await apiClient
            .get('/version?clientVersion=${AppConfig.appVersion}&flavor=${flavor.name}')
            .timeout(const Duration(seconds: 5));
        if (res is Map<String, dynamic>) {
          final data = res['data'] is Map<String, dynamic>
              ? res['data'] as Map<String, dynamic>
              : res;
          if (data['featureFlags'] is Map<String, dynamic>) {
            combinedPayload.addAll(data['featureFlags'] as Map<String, dynamic>);
          }
          if (data['flavorFlags'] is Map<String, dynamic>) {
            combinedPayload['flavorFlags'] = data['flavorFlags'];
          }
        }
      } catch (e) {
        debugPrint('[FeatureFlags] Backend version flags refresh notice: $e');
      }
    }

    if (combinedPayload.isNotEmpty) {
      await applyRemoteOverrides(combinedPayload);
    }
  }

  Map<String, bool> _extractOverrides(Map<String, dynamic> payload) {
    final resolved = <String, bool>{};

    void collectFrom(Map<String, dynamic> source) {
      for (final entry in source.entries) {
        final canonical = _canonicalKey(entry.key);
        if (canonical != null && entry.value is bool) {
          resolved[canonical] = entry.value as bool;
        }
      }
    }

    // Check flavor-specific nested maps first, then `all`, then top-level overrides
    for (final nestedKey in const ['flavorFlags', 'flavorOverrides', 'flavors']) {
      final nested = payload[nestedKey];
      if (nested is Map<String, dynamic>) {
        final allMap = nested['all'];
        if (allMap is Map<String, dynamic>) collectFrom(allMap);
        final flavorMap = nested[flavor.name];
        if (flavorMap is Map<String, dynamic>) collectFrom(flavorMap);
      }
    }

    final directFlavor = payload[flavor.name];
    if (directFlavor is Map<String, dynamic>) {
      collectFrom(directFlavor);
    }

    collectFrom(payload);
    return resolved;
  }

  static String? _canonicalKey(String? rawKey) {
    if (rawKey == null || rawKey.isEmpty) return null;
    switch (rawKey.trim()) {
      case FeatureFlagKeys.enableOfflineMutations:
      case 'enable_offline_mutations':
      case 'offlineMutations':
      case 'offline_mutations':
        return FeatureFlagKeys.enableOfflineMutations;
      case FeatureFlagKeys.enableBleMeshSync:
      case 'enable_ble_mesh_sync':
      case 'bleMeshSync':
      case 'ble_mesh_sync':
        return FeatureFlagKeys.enableBleMeshSync;
      case FeatureFlagKeys.enablePartialPayments:
      case 'enable_partial_payments':
      case 'partialPayments':
      case 'partial_payments':
        return FeatureFlagKeys.enablePartialPayments;
      default:
        return null;
    }
  }
}

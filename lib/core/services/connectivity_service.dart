library;

import 'dart:async';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import '../../data/services/sync_service.dart';
import '../network/api_client.dart';

/// Reactive connectivity tracker bridging [Connectivity] (`connectivity_plus`),
/// [ApiClient] `/health` reachability probes, native Android
/// `ConnectivityManager.NetworkCallback` events, [SyncService] offline state,
/// and deterministic test overrides.
class ConnectivityService extends ChangeNotifier {
  static const EventChannel _nativeNetworkChannel =
      EventChannel('com.nirniq.kith/connectivity');

  final ApiClient? apiClient;
  final SyncService? syncService;
  final Future<bool> Function()? onlineProbe;
  final Future<bool> Function()? internetProbe;
  final Duration probeCacheTtl;

  bool _isOnline;
  bool? _testOverrideOnline;
  DateTime? _lastProbeAt;
  StreamSubscription<SyncStatus>? _syncSub;
  StreamSubscription<dynamic>? _nativeNetSub;
  StreamSubscription<List<ConnectivityResult>>? _connectivityPlusSub;

  static ConnectivityService? _instance;

  static bool get hasConfiguredInstance => _instance != null;

  static ConnectivityService get current => _instance ?? ConnectivityService();

  static void setInstance(ConnectivityService? instance) {
    _instance = instance;
  }

  ConnectivityService({
    this.apiClient,
    this.syncService,
    this.onlineProbe,
    this.internetProbe,
    bool initialOnline = true,
    bool? overrideOnlineForTesting,
    this.probeCacheTtl = const Duration(seconds: 4),
    bool enableNativeNetworkEvents = true,
    Stream<List<ConnectivityResult>>? connectivityStream,
  })  : _isOnline = initialOnline,
        _testOverrideOnline = overrideOnlineForTesting {
    _syncSub = syncService?.statusStream.listen(_handleSyncStatusChanged);
    if (connectivityStream != null) {
      _attachConnectivityPlusStream(connectivityStream);
    } else if (enableNativeNetworkEvents) {
      _attachNativeConnectivityStream();
      try {
        _attachConnectivityPlusStream(Connectivity().onConnectivityChanged);
      } catch (_) {
        // Graceful no-op in headless VM tests without platform plugin
      }
    }
  }

  void _attachConnectivityPlusStream(
    Stream<List<ConnectivityResult>> stream,
  ) {
    try {
      _connectivityPlusSub?.cancel();
      _connectivityPlusSub = stream.listen(
        (results) {
          unawaited(handleConnectivityPlusResults(results));
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  /// Fast internet reachability check (DNS / TCP to 1.1.1.1:53 or google.com)
  /// independent of Render cold-start latency.
  Future<bool> hasActiveInternet({
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    if (_testOverrideOnline != null) return _testOverrideOnline!;
    if (onlineProbe != null) {
      return onlineProbe!().timeout(timeout, onTimeout: () => false);
    }
    if (internetProbe != null) {
      return internetProbe!().timeout(timeout, onTimeout: () => false);
    }
    try {
      final socket = await Socket.connect('1.1.1.1', 53, timeout: timeout);
      socket.destroy();
      return true;
    } catch (_) {
      try {
        final lookup = await InternetAddress.lookup('google.com').timeout(timeout);
        return lookup.isNotEmpty && lookup.first.rawAddress.isNotEmpty;
      } catch (_) {
        return false;
      }
    }
  }

  /// Evaluates a `connectivity_plus` interface change and checks fast internet
  /// reachability without marking active 5G/Wi-Fi devices offline during Render cold-starts.
  Future<bool> handleConnectivityPlusResults(
    List<ConnectivityResult> results,
  ) async {
    if (_testOverrideOnline != null) return _testOverrideOnline!;
    final hasInterface =
        results.any((r) => r != ConnectivityResult.none);
    if (!hasInterface) {
      reportConnectivity(false);
      syncService?.handleConnectivityChange(false);
      return false;
    }
    final reachable = await hasActiveInternet();
    reportConnectivity(reachable);
    syncService?.handleConnectivityChange(reachable);
    if (reachable && apiClient != null && onlineProbe == null) {
      unawaited(apiClient!.wakeUpBackendInBackground());
    }
    return reachable;
  }

  void _attachNativeConnectivityStream() {
    try {
      _nativeNetSub = _nativeNetworkChannel.receiveBroadcastStream().listen(
        (event) {
          if (_testOverrideOnline != null) return;
          if (event is bool) {
            if (event) {
              unawaited(
                hasActiveInternet().then((reachable) {
                  reportConnectivity(reachable);
                  syncService?.handleConnectivityChange(reachable);
                  if (reachable && apiClient != null && onlineProbe == null) {
                    unawaited(apiClient!.wakeUpBackendInBackground());
                  }
                }),
              );
            } else {
              reportConnectivity(false);
              syncService?.handleConnectivityChange(false);
            }
          } else if (event is Map && event['isOnline'] is bool) {
            final online = event['isOnline'] as bool;
            if (online) {
              unawaited(
                hasActiveInternet().then((reachable) {
                  reportConnectivity(reachable);
                  syncService?.handleConnectivityChange(reachable);
                  if (reachable && apiClient != null && onlineProbe == null) {
                    unawaited(apiClient!.wakeUpBackendInBackground());
                  }
                }),
              );
            } else {
              reportConnectivity(false);
              syncService?.handleConnectivityChange(false);
            }
          }
        },
        onError: (_) {
          // Graceful no-op on desktop / headless VM tests where EventChannel is absent
        },
      );
    } catch (_) {}
  }

  static ConnectivityService? maybeOf(BuildContext context) {
    try {
      return Provider.of<ConnectivityService>(context, listen: false);
    } catch (_) {
      return _instance;
    }
  }

  void _handleSyncStatusChanged(SyncStatus status) {
    if (status == SyncStatus.offline && _isOnline) {
      _isOnline = false;
      notifyListeners();
    } else if (status == SyncStatus.synced && !_isOnline && _testOverrideOnline == null) {
      _isOnline = true;
      notifyListeners();
    }
  }

  /// Current connectivity status (respecting test override and [SyncService]).
  bool get isOnline {
    if (_testOverrideOnline != null) return _testOverrideOnline!;
    if (syncService?.currentStatus == SyncStatus.offline) return false;
    return _isOnline;
  }

  /// Updates cached connectivity state (e.g. from [ApiClient.onConnectivityChanged]).
  void reportConnectivity(bool online) {
    _lastProbeAt = DateTime.now();
    if (_isOnline != online) {
      _isOnline = online;
      notifyListeners();
    }
  }

  /// Sets a deterministic online/offline state for widget and unit tests.
  @visibleForTesting
  void setOnlineForTesting(bool? value) {
    _testOverrideOnline = value;
    if (value != null) {
      _isOnline = value;
    }
    notifyListeners();
  }

  /// Actively verifies whether the device currently has server/internet connectivity.
  Future<bool> ensureOnline({bool forceProbe = false}) async {
    if (_testOverrideOnline != null) {
      return _testOverrideOnline!;
    }

    if (onlineProbe != null) {
      final result = await onlineProbe!();
      reportConnectivity(result);
      return result;
    }

    final cacheFresh = _lastProbeAt != null &&
        DateTime.now().difference(_lastProbeAt!) < probeCacheTtl;

    if (!forceProbe && cacheFresh && isOnline) {
      return true;
    }

    if (apiClient != null) {
      final reachable = await apiClient!.checkServerReachability(
        timeout: const Duration(seconds: 3),
      );
      reportConnectivity(reachable);
      return reachable;
    }

    return isOnline;
  }

  /// Performs an uncached server/internet reachability probe using [timeout].
  Future<bool> probeServerReachability({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (_testOverrideOnline != null) {
      return _testOverrideOnline!;
    }

    if (onlineProbe != null) {
      final result = await onlineProbe!().timeout(
        timeout,
        onTimeout: () => false,
      );
      reportConnectivity(result);
      return result;
    }

    if (apiClient != null) {
      final reachable = await apiClient!.checkServerReachability(
        timeout: timeout,
      );
      reportConnectivity(reachable);
      return reachable;
    }

    return isOnline;
  }

  @override
  void dispose() {
    _syncSub?.cancel();
    _nativeNetSub?.cancel();
    _connectivityPlusSub?.cancel();
    super.dispose();
  }
}

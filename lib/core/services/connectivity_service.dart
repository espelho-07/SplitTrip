library;

import 'dart:async';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import '../../data/services/sync_service.dart';
import '../network/api_client.dart';

/// Granular connectivity state distinguishing true offline from an active
/// 5G/Wi-Fi connection while the Render backend is waking from cold-start sleep.
enum DeviceConnectivityState {
  offline,
  onlineBackendWaking,
  online,
}

/// Reactive device connectivity tracker bridging [Connectivity] (`connectivity_plus`),
/// lightweight DNS/HTTPS port-443 reachability (`1.1.1.1` / `dns.google`),
/// native Android `ConnectivityManager.NetworkCallback` events,
/// `AppLifecycleState.resumed` re-evaluation, and deterministic test overrides.
///
/// Decoupled strictly from Render backend cold-starts and HTTP `401`/`502`/`504`
/// responses so an active 5G/4G/Wi-Fi connection never falsely shows
/// `"Your device is offline"`.
class ConnectivityService extends ChangeNotifier with WidgetsBindingObserver {
  static const EventChannel _nativeNetworkChannel =
      EventChannel('com.nirniq.kith/connectivity');
  static const Duration defaultSocketProbeTimeout = Duration(seconds: 2);

  final ApiClient? apiClient;
  final SyncService? syncService;
  final Future<bool> Function()? onlineProbe;
  final Future<bool> Function()? internetProbe;
  final Future<List<ConnectivityResult>> Function()? connectivityChecker;
  final Future<bool> Function(Duration timeout)? socketReachabilityProbe;
  final Duration probeCacheTtl;

  bool _isOnline;
  bool _isBackendWaking = false;
  bool? _testOverrideOnline;
  bool _isDisposed = false;
  bool _lifecycleObserverAttached = false;
  DateTime? _lastProbeAt;
  StreamSubscription<SyncStatus>? _syncSub;
  StreamSubscription<dynamic>? _nativeNetSub;
  StreamSubscription<List<ConnectivityResult>>? _connectivityPlusSub;

  static bool get _isFlutterTest {
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  bool get _hasAnyReachabilityProbe =>
      onlineProbe != null ||
      internetProbe != null ||
      socketReachabilityProbe != null;

  bool get _shouldSkipUnmockedPlatformProbe =>
      _isFlutterTest &&
      connectivityChecker == null &&
      !_hasAnyReachabilityProbe;

  static ConnectivityService? _instance;

  static bool get hasConfiguredInstance => _instance != null;

  static ConnectivityService get current => _instance ?? ConnectivityService();

  static void setInstance(ConnectivityService? instance) {
    _instance = instance;
  }

  static bool isActiveNetworkInterface(ConnectivityResult result) {
    return result == ConnectivityResult.mobile ||
        result == ConnectivityResult.wifi ||
        result == ConnectivityResult.ethernet ||
        result == ConnectivityResult.vpn;
  }

  ConnectivityService({
    this.apiClient,
    this.syncService,
    this.onlineProbe,
    this.internetProbe,
    this.connectivityChecker,
    this.socketReachabilityProbe,
    bool initialOnline = true,
    bool? overrideOnlineForTesting,
    this.probeCacheTtl = const Duration(seconds: 4),
    bool enableNativeNetworkEvents = true,
    bool observeLifecycle = true,
    Stream<List<ConnectivityResult>>? connectivityStream,
  })  : _isOnline = initialOnline,
        _testOverrideOnline = overrideOnlineForTesting {
    _syncSub = syncService?.statusStream.listen(_handleSyncStatusChanged);
    if (observeLifecycle) {
      try {
        WidgetsBinding.instance.addObserver(this);
        _lifecycleObserverAttached = true;
      } catch (_) {}
    }
    if (connectivityStream != null) {
      _attachConnectivityPlusStream(connectivityStream);
    } else if (enableNativeNetworkEvents && !_shouldSkipUnmockedPlatformProbe) {
      _attachNativeConnectivityStream();
      try {
        _attachConnectivityPlusStream(Connectivity().onConnectivityChanged);
      } catch (_) {
        // Graceful no-op in headless VM tests without platform plugin
      }
      if (_testOverrideOnline == null) {
        unawaited(refreshConnectivity(forceProbe: false));
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isDisposed) return;
    if (state == AppLifecycleState.resumed &&
        _testOverrideOnline == null &&
        !_shouldSkipUnmockedPlatformProbe) {
      unawaited(refreshConnectivity(forceProbe: true));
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

  Future<bool> _connectPort443(String host, Duration timeout) async {
    Socket? socket;
    try {
      socket = await Socket.connect(host, 443, timeout: timeout);
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        socket?.destroy();
      } catch (_) {}
    }
  }

  /// Fast 2-second DNS/HTTPS port-443 reachability check (`1.1.1.1` / `dns.google`),
  /// strictly independent of Render cold-start latency or backend HTTP errors.
  Future<bool> hasActiveInternet({
    Duration timeout = defaultSocketProbeTimeout,
  }) async {
    if (_testOverrideOnline != null) return _testOverrideOnline!;
    if (onlineProbe != null) {
      return onlineProbe!().timeout(timeout, onTimeout: () => false);
    }
    if (internetProbe != null) {
      return internetProbe!().timeout(timeout, onTimeout: () => false);
    }
    if (socketReachabilityProbe != null) {
      return socketReachabilityProbe!(timeout)
          .timeout(timeout, onTimeout: () => false);
    }
    if (_isFlutterTest) {
      return _testOverrideOnline ?? true;
    }

    try {
      final completer = Completer<bool>();
      var pending = 2;

      void checkHost(String host) {
        _connectPort443(host, timeout).then((ok) {
          pending -= 1;
          if (ok && !completer.isCompleted) {
            completer.complete(true);
          } else if (pending <= 0 && !completer.isCompleted) {
            completer.complete(false);
          }
        }).catchError((_) {
          pending -= 1;
          if (pending <= 0 && !completer.isCompleted) {
            completer.complete(false);
          }
        });
      }

      checkHost('1.1.1.1');
      checkHost('dns.google');
      return await completer.future.timeout(timeout, onTimeout: () => false);
    } catch (_) {
      return false;
    }
  }

  Future<List<ConnectivityResult>?> _readNetworkInterfaces(
    Duration timeout,
  ) async {
    try {
      if (connectivityChecker != null) {
        return await connectivityChecker!().timeout(timeout);
      }
      if (_isFlutterTest) {
        return null;
      }
      return await Connectivity().checkConnectivity().timeout(timeout);
    } catch (_) {
      return null;
    }
  }

  /// Re-evaluates active network interfaces (`mobile`, `wifi`, `ethernet`) plus
  /// the lightweight 2s port-443 probe, clearing false offline states immediately.
  Future<bool> refreshConnectivity({
    bool forceProbe = false,
    Duration timeout = defaultSocketProbeTimeout,
  }) async {
    if (_isDisposed) return _isOnline;
    if (_testOverrideOnline != null) return _testOverrideOnline!;
    if (_shouldSkipUnmockedPlatformProbe) return _isOnline;

    final cacheFresh = _lastProbeAt != null &&
        DateTime.now().difference(_lastProbeAt!) < probeCacheTtl;
    if (!forceProbe && cacheFresh && _isOnline) {
      return true;
    }

    if (onlineProbe != null) {
      final result = await onlineProbe!().timeout(timeout, onTimeout: () => false);
      reportConnectivity(result);
      syncService?.handleConnectivityChange(result);
      return result;
    }

    final interfaces = await _readNetworkInterfaces(timeout);
    if (interfaces != null && interfaces.isNotEmpty) {
      return handleConnectivityPlusResults(interfaces, timeout: timeout);
    }

    // Platform interface list unavailable (e.g. headless VM without connectivity_plus mock):
    // fall back directly to injected internetProbe / port-443 probe.
    final reachable = await hasActiveInternet(timeout: timeout);
    reportConnectivity(reachable);
    syncService?.handleConnectivityChange(reachable);
    if (reachable && apiClient != null) {
      unawaited(apiClient!.wakeUpBackendInBackground());
    }
    return reachable;
  }

  /// Evaluates a `connectivity_plus` interface change and checks fast internet
  /// reachability without marking active 5G/Wi-Fi devices offline during Render cold-starts.
  Future<bool> handleConnectivityPlusResults(
    List<ConnectivityResult> results, {
    Duration timeout = defaultSocketProbeTimeout,
  }) async {
    if (_isDisposed) return _isOnline;
    if (_testOverrideOnline != null) return _testOverrideOnline!;
    final hasInterface = results.any(isActiveNetworkInterface);
    if (!hasInterface) {
      reportConnectivity(false);
      syncService?.handleConnectivityChange(false);
      return false;
    }
    final reachable = await hasActiveInternet(timeout: timeout);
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
          if (_isDisposed || _testOverrideOnline != null) return;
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
    // Only allow SyncService.synced to restore an online signal if needed;
    // NEVER allow backend SyncStatus.offline / error / 401 / 502 / 504 to mark
    // an active 5G/Wi-Fi device offline.
    if (status == SyncStatus.synced) {
      bool changed = false;
      if (!_isOnline && _testOverrideOnline == null) {
        _isOnline = true;
        changed = true;
      }
      if (_isBackendWaking) {
        _isBackendWaking = false;
        changed = true;
      }
      if (changed) notifyListeners();
    }
  }

  Timer? _notifyDebounceTimer;

  void _scheduleNotify() {
    if (_isDisposed) return;
    _notifyDebounceTimer?.cancel();
    _notifyDebounceTimer = Timer(const Duration(milliseconds: 300), () {
      if (!_isDisposed) notifyListeners();
    });
  }

  /// Current device connectivity status (strictly independent of backend cold-start/401/502).
  bool get isOnline {
    if (_testOverrideOnline != null) return _testOverrideOnline!;
    return _isOnline;
  }

  bool get isBackendWaking => _isBackendWaking;

  /// Distinct connectivity state distinguishing true offline from backend cold-start wake-up.
  DeviceConnectivityState get connectivityState {
    if (!isOnline) return DeviceConnectivityState.offline;
    if (_isBackendWaking || (syncService?.isSyncing ?? false)) {
      return DeviceConnectivityState.onlineBackendWaking;
    }
    return DeviceConnectivityState.online;
  }

  /// Marks whether the app is currently waiting on a cold-starting backend.
  void setBackendWaking(bool waking) {
    if (_isDisposed) return;
    if (_isBackendWaking != waking) {
      _isBackendWaking = waking;
      _scheduleNotify();
    }
  }

  /// Updates cached connectivity state (without letting already-disposed instances crash).
  void reportConnectivity(bool online) {
    if (_isDisposed) return;
    _lastProbeAt = DateTime.now();
    if (_isOnline != online) {
      _isOnline = online;
      _scheduleNotify();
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

  /// Actively verifies whether the device currently has active internet connectivity
  /// via network interfaces + 2s port-443 check (never blocked by Render cold-start).
  Future<bool> ensureOnline({bool forceProbe = false}) async {
    return refreshConnectivity(forceProbe: forceProbe);
  }

  /// Performs an uncached device/internet reachability probe using [timeout].
  Future<bool> probeServerReachability({
    Duration timeout = defaultSocketProbeTimeout,
  }) async {
    return refreshConnectivity(forceProbe: true, timeout: timeout);
  }

  @override
  void dispose() {
    _isDisposed = true;
    _notifyDebounceTimer?.cancel();
    if (_lifecycleObserverAttached) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
      _lifecycleObserverAttached = false;
    }
    _syncSub?.cancel();
    _nativeNetSub?.cancel();
    _connectivityPlusSub?.cancel();
    super.dispose();
  }
}

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../data/services/p2p_sync_service.dart';
import '../../../data/services/sync_service.dart';

/// Persistent, non-blocking Airbnb-style status pill displayed in the app shell
/// and trip headers whenever the device is offline, syncing with nearby mates,
/// or briefly confirming auto-flush completion after reconnecting.
class OfflineStatusBanner extends StatefulWidget {
  final String? tripId;
  final VoidCallback? onTap;

  const OfflineStatusBanner({super.key, this.tripId, this.onTap});

  @override
  State<OfflineStatusBanner> createState() => _OfflineStatusBannerState();
}

class _OfflineStatusBannerState extends State<OfflineStatusBanner>
    with SingleTickerProviderStateMixin {
  static const Duration _transientStatusDebounce = Duration(milliseconds: 300);

  late final AnimationController _pulseController;
  StreamSubscription<SyncStatus>? _statusSub;
  StreamSubscription<int>? _outboxSub;
  StreamSubscription<bool>? _nearbySub;
  StreamSubscription<bool>? _backOnlineSub;
  StreamSubscription<P2PStatus>? _p2pSub;
  Timer? _statusDebounceTimer;
  SyncService? _boundSync;
  P2PSyncService? _boundP2p;
  ConnectivityService? _connService;
  VoidCallback? _connListener;
  String? _lastVisualSignature;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );
  }

  String _computeVisualSignature() {
    final sync = _boundSync;
    final conn = _connService;
    final p2p = _boundP2p;
    final backOnline = sync?.isBackOnlineNoticeVisible ?? false;
    final offline =
        (conn != null && !conn.isOnline) ||
        sync?.currentStatus == SyncStatus.offline;
    final nearby =
        (sync?.isNearbyPeerSyncing ?? false) || (p2p?.status == P2PStatus.syncing);
    final pending = widget.tripId != null
        ? (sync?.getPendingCountForTrip(widget.tripId!) ?? 0)
        : (sync?.pendingMutationCount ?? 0);
    return '$offline|$backOnline|$nearby|$pending';
  }

  void _applyIfChanged({bool debounceTransient = false}) {
    if (!mounted) return;
    final nextSig = _computeVisualSignature();
    if (nextSig == _lastVisualSignature) return;

    if (debounceTransient) {
      _statusDebounceTimer?.cancel();
      _statusDebounceTimer = Timer(_transientStatusDebounce, () {
        if (!mounted) return;
        final settledSig = _computeVisualSignature();
        if (settledSig == _lastVisualSignature) return;
        setState(() {
          _lastVisualSignature = settledSig;
        });
      });
      return;
    }

    _statusDebounceTimer?.cancel();
    setState(() {
      _lastVisualSignature = nextSig;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sync = Provider.of<SyncService?>(context, listen: false);
    if (!identical(sync, _boundSync)) {
      _statusSub?.cancel();
      _outboxSub?.cancel();
      _nearbySub?.cancel();
      _backOnlineSub?.cancel();
      _statusDebounceTimer?.cancel();
      _boundSync = sync;
      if (sync != null) {
        _statusSub = sync.statusStream.distinct().listen((status) {
          final isTransient = status == SyncStatus.pending ||
              status == SyncStatus.syncing ||
              status == SyncStatus.reconnecting;
          _applyIfChanged(debounceTransient: isTransient);
        });
        _outboxSub = sync.outboxCountStream.distinct().listen((_) {
          _applyIfChanged();
        });
        _nearbySub = sync.nearbyPeerSyncStream.distinct().listen((_) {
          _applyIfChanged();
        });
        _backOnlineSub = sync.backOnlineNoticeStream.distinct().listen((_) {
          _applyIfChanged();
        });
      }
    }

    final p2p = Provider.of<P2PSyncService?>(context, listen: false);
    if (!identical(p2p, _boundP2p)) {
      _p2pSub?.cancel();
      _boundP2p = p2p;
      if (p2p != null) {
        _p2pSub = p2p.statusStream.distinct().listen((_) {
          _applyIfChanged();
        });
      }
    }

    final conn = ConnectivityService.maybeOf(context);
    if (!identical(conn, _connService)) {
      if (_connListener != null && _connService != null) {
        _connService!.removeListener(_connListener!);
      }
      _connService = conn;
      if (conn != null) {
        _connListener = () {
          _applyIfChanged();
        };
        conn.addListener(_connListener!);
      }
    }
  }

  @override
  void dispose() {
    _statusDebounceTimer?.cancel();
    _pulseController.dispose();
    _statusSub?.cancel();
    _outboxSub?.cancel();
    _nearbySub?.cancel();
    _backOnlineSub?.cancel();
    _p2pSub?.cancel();
    if (_connListener != null && _connService != null) {
      _connService!.removeListener(_connListener!);
    }
    super.dispose();
  }

  void _syncPulseAnimation(bool active) {
    if (active && !_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    } else if (!active && _pulseController.isAnimating) {
      _pulseController.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final syncService = Provider.of<SyncService?>(context);
    final conn = Provider.of<ConnectivityService?>(context);
    final p2p = Provider.of<P2PSyncService?>(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (syncService == null && conn == null) {
      _syncPulseAnimation(false);
      return const SizedBox.shrink();
    }

    final bool backOnlineVisible = syncService?.isBackOnlineNoticeVisible ?? false;
    final bool isOffline =
        (conn != null && !conn.isOnline) ||
        syncService?.currentStatus == SyncStatus.offline;
    final bool isNearbySyncing =
        (syncService?.isNearbyPeerSyncing ?? false) ||
        (p2p?.status == P2PStatus.syncing);
    _syncPulseAnimation(isNearbySyncing);
    final int pendingCount = widget.tripId != null
        ? (syncService?.getPendingCountForTrip(widget.tripId!) ?? 0)
        : (syncService?.pendingMutationCount ?? 0);

    // Hide completely when online, not displaying back-online confirmation, and idle
    if (!isOffline && !backOnlineVisible && !isNearbySyncing) {
      return const SizedBox.shrink();
    }

    final String label;
    final Color pillBg;
    final Color borderColor;
    final Color textColor;
    final Widget leadingIndicator;

    if (!isOffline && backOnlineVisible) {
      pillBg = isDark ? const Color(0xFF102A15) : const Color(0xFFF7F7F7);
      borderColor = const Color(0xFF008A05).withValues(alpha: 0.35);
      textColor = isDark ? const Color(0xFF4ADE80) : const Color(0xFF008A05);
      label = 'Back online • All changes synced';
      leadingIndicator = Icon(
        Icons.check_circle_rounded,
        size: 14,
        color: textColor,
      );
    } else if (isNearbySyncing) {
      pillBg = isDark ? const Color(0xFF222222) : const Color(0xFFF7F7F7);
      borderColor = const Color(0xFF008A05).withValues(alpha: 0.35);
      textColor = isDark ? Colors.white : const Color(0xFF222222);
      label = 'Offline • Syncing with nearby trip mates...';
      leadingIndicator = AnimatedBuilder(
        animation: _pulseController,
        builder: (_, _) {
          final opacity = 0.45 + (_pulseController.value * 0.55);
          return Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF008A05).withValues(alpha: opacity),
            ),
          );
        },
      );
    } else {
      pillBg = isDark ? const Color(0xFF222222) : const Color(0xFFF7F7F7);
      borderColor = isDark
          ? Colors.white.withValues(alpha: 0.12)
          : const Color(0xFFEBEBEB);
      textColor = isDark ? Colors.white : const Color(0xFF222222);
      label = pendingCount > 0
          ? 'Offline • $pendingCount pending'
          : 'Offline • Saved locally';
      leadingIndicator = Icon(
        Icons.cloud_off_rounded,
        size: 14,
        color: isDark ? Colors.white70 : const Color(0xFF222222),
      );
    }

    final pillContainer = Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: pillBg,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: borderColor, width: 1),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D000000),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          leadingIndicator,
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: textColor,
                letterSpacing: -0.1,
              ),
            ),
          ),
        ],
      ),
    );

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: Center(
        key: ValueKey(label),
        child: widget.onTap != null
            ? GestureDetector(
                onTap: widget.onTap,
                child: pillContainer,
              )
            : pillContainer,
      ),
    );
  }
}

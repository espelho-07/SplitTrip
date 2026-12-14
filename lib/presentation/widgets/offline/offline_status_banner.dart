import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../data/services/sync_service.dart';
import 'server_outage_qr_guide_dialog.dart';

/// Minimal, non-blocking connectivity pill displayed in the app shell and trip
/// headers ONLY when the device is offline (`isOnline == false`).
///
/// Whenever the device is online, this banner smoothly collapses to
/// [SizedBox.shrink] without surfacing pending, syncing, or error badges.
class OfflineStatusBanner extends StatefulWidget {
  final String? tripId;
  final VoidCallback? onTap;

  const OfflineStatusBanner({super.key, this.tripId, this.onTap});

  @override
  State<OfflineStatusBanner> createState() => _OfflineStatusBannerState();
}

class _OfflineStatusBannerState extends State<OfflineStatusBanner> {
  StreamSubscription<SyncStatus>? _statusSub;
  SyncService? _boundSync;
  ConnectivityService? _connService;
  VoidCallback? _connListener;
  bool _lastIsOffline = false;

  bool _resolveIsOffline(SyncService? sync, ConnectivityService? conn) {
    if (conn != null) return !conn.isOnline;
    if (sync != null) return sync.currentStatus == SyncStatus.offline;
    return false;
  }

  void _refreshIfNeeded() {
    if (!mounted) return;
    final nextIsOffline = _resolveIsOffline(_boundSync, _connService);
    if (nextIsOffline == _lastIsOffline) return;
    setState(() {
      _lastIsOffline = nextIsOffline;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sync = Provider.of<SyncService?>(context, listen: false);
    if (!identical(sync, _boundSync)) {
      _statusSub?.cancel();
      _boundSync = sync;
      if (sync != null) {
        _statusSub = sync.statusStream.distinct().listen((_) {
          _refreshIfNeeded();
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
        _connListener = _refreshIfNeeded;
        conn.addListener(_connListener!);
      }
    }

    _lastIsOffline = _resolveIsOffline(_boundSync, _connService);
  }

  @override
  void dispose() {
    _statusSub?.cancel();
    if (_connListener != null && _connService != null) {
      _connService!.removeListener(_connListener!);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final syncService = Provider.of<SyncService?>(context);
    final conn = Provider.of<ConnectivityService?>(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final bool isOffline = _resolveIsOffline(syncService, conn);
    final bool isServerError = !isOffline &&
        (syncService?.healthState == SyncHealthState.serverError);

    final Color pillBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final Color borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFFE2E8F0);
    final Color textColor = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);

    final Widget content = isServerError
        ? GestureDetector(
            key: const ValueKey('server_error_banner'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap ?? () => ServerOutageQrGuideDialog.show(context),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFD97706), width: 1),
              ),
              child: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, size: 17, color: Color(0xFFD97706)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Looking like some error at our end',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          'Your expenses are saved locally • Tap for QR sync',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          )
        : !isOffline
            ? const SizedBox.shrink(key: ValueKey('online_hidden'))
            : Center(
                key: const ValueKey('offline_pill'),
                child: _buildOfflinePill(
                  pillBg: pillBg,
                  borderColor: borderColor,
                  textColor: textColor,
                ),
              );

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: content,
      ),
    );
  }

  Widget _buildOfflinePill({
    required Color pillBg,
    required Color borderColor,
    required Color textColor,
  }) {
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
            blurRadius: 10,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 15,
            color: textColor.withValues(alpha: 0.8),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'Your device is offline',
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

    if (widget.onTap != null) {
      return GestureDetector(
        onTap: widget.onTap,
        child: pillContainer,
      );
    }
    return pillContainer;
  }
}

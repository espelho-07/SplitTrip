import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../data/services/sync_service.dart';
import '../../views/sync/offline_synchronization_sheet.dart';

/// Top-level reactive connectivity status bar.
///
/// Completely hides ([SizedBox.shrink]) whenever the device is online so
/// pending, syncing, or background retry states never clutter the header.
/// Displays a calm `"Your device is offline"` pill only when offline.
class GlobalSyncStatusBar extends StatefulWidget {
  const GlobalSyncStatusBar({super.key});

  @override
  State<GlobalSyncStatusBar> createState() => _GlobalSyncStatusBarState();
}

class _GlobalSyncStatusBarState extends State<GlobalSyncStatusBar> {
  StreamSubscription<SyncStatus>? _statusSub;
  SyncService? _boundSync;
  ConnectivityService? _connService;
  VoidCallback? _connListener;
  bool _isOffline = false;

  bool _resolveIsOffline(SyncService? sync, ConnectivityService? conn) {
    if (conn != null) return !conn.isOnline;
    if (sync != null) return sync.currentStatus == SyncStatus.offline;
    return false;
  }

  void _refreshIfNeeded() {
    if (!mounted) return;
    final nextOffline = _resolveIsOffline(_boundSync, _connService);
    if (nextOffline == _isOffline) return;
    setState(() {
      _isOffline = nextOffline;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final syncService = Provider.of<SyncService?>(context, listen: false);
    if (!identical(syncService, _boundSync)) {
      _statusSub?.cancel();
      _boundSync = syncService;
      if (syncService != null) {
        _statusSub = syncService.statusStream.distinct().listen((_) {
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

    _isOffline = _resolveIsOffline(_boundSync, _connService);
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
    if (syncService == null && conn == null) {
      return const SizedBox.shrink();
    }

    final bool isOffline = _resolveIsOffline(syncService, conn);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final Color bgColor = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final Color borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFFE2E8F0);
    final Color textColor = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);

    final Widget child = !isOffline
        ? const SizedBox.shrink(key: ValueKey('global_online_hidden'))
        : GestureDetector(
            key: const ValueKey('global_offline_pill'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticHelper.light();
              OfflineSynchronizationSheet.show(context);
            },
            child: Center(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(color: borderColor, width: 1.0),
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
              ),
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
        child: child,
      ),
    );
  }
}

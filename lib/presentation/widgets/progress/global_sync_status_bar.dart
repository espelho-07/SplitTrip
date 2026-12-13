import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../data/services/sync_service.dart';
import '../../router/app_router.dart';
import '../../views/sync/offline_synchronization_sheet.dart';

/// Top-level reactive connectivity status bar.
///
/// Completely hides ([SizedBox.shrink]) whenever the device is online and
/// healthy. Displays `"Your device is offline"` when offline, and displays a
/// `"Sign In / Restore with Kith ID"` action banner only when silent renewal
/// genuinely failed due to missing credentials or a deleted server account (`404`).
class GlobalSyncStatusBar extends StatefulWidget {
  final VoidCallback? onSignInRestoreTap;

  const GlobalSyncStatusBar({super.key, this.onSignInRestoreTap});

  @override
  State<GlobalSyncStatusBar> createState() => _GlobalSyncStatusBarState();
}

class _GlobalSyncStatusBarState extends State<GlobalSyncStatusBar> {
  StreamSubscription<SyncStatus>? _statusSub;
  StreamSubscription<int>? _outboxSub;
  SyncService? _boundSync;
  ConnectivityService? _connService;
  VoidCallback? _connListener;
  bool _isOffline = false;
  bool _needsManualRecovery = false;

  bool _resolveIsOffline(SyncService? sync, ConnectivityService? conn) {
    if (conn != null) return !conn.isOnline;
    if (sync != null) return sync.currentStatus == SyncStatus.offline;
    return false;
  }

  bool _resolveNeedsManualRecovery(SyncService? sync) {
    if (sync == null) return false;
    return sync.isSessionExpired && sync.requiresManualAuthRecovery;
  }

  void _refreshIfNeeded() {
    if (!mounted) return;
    final nextOffline = _resolveIsOffline(_boundSync, _connService);
    final nextRecovery = _resolveNeedsManualRecovery(_boundSync);
    if (nextOffline == _isOffline && nextRecovery == _needsManualRecovery) {
      return;
    }
    setState(() {
      _isOffline = nextOffline;
      _needsManualRecovery = nextRecovery;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final syncService = Provider.of<SyncService?>(context, listen: false);
    if (!identical(syncService, _boundSync)) {
      _statusSub?.cancel();
      _outboxSub?.cancel();
      _boundSync = syncService;
      if (syncService != null) {
        _statusSub = syncService.statusStream.distinct().listen((_) {
          _refreshIfNeeded();
        });
        _outboxSub = syncService.outboxCountStream.listen((_) {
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
    _needsManualRecovery = _resolveNeedsManualRecovery(_boundSync);
  }

  @override
  void dispose() {
    _statusSub?.cancel();
    _outboxSub?.cancel();
    if (_connListener != null && _connService != null) {
      _connService!.removeListener(_connListener!);
    }
    super.dispose();
  }

  void _navigateToSignInRestore(BuildContext context) {
    HapticHelper.light();
    if (widget.onSignInRestoreTap != null) {
      widget.onSignInRestoreTap!();
      return;
    }
    final goRouter = GoRouter.maybeOf(context);
    if (goRouter != null) {
      goRouter.go('/onboarding');
    } else {
      AppRouter.goSafely('/onboarding');
    }
  }

  @override
  Widget build(BuildContext context) {
    final syncService = Provider.of<SyncService?>(context);
    final conn = Provider.of<ConnectivityService?>(context);
    if (syncService == null && conn == null) {
      return const SizedBox.shrink();
    }

    final bool isOffline = _resolveIsOffline(syncService, conn);
    final bool needsManualRecovery = _resolveNeedsManualRecovery(syncService);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final Color bgColor = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final Color borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFFE2E8F0);
    final Color textColor = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);

    final Widget child;
    if (isOffline) {
      child = GestureDetector(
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
    } else if (needsManualRecovery) {
      child = Container(
        key: const ValueKey('global_auth_recovery_banner'),
        margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF2B2010) : const Color(0xFFFFFBEB),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: const Color(0xFFD97706).withValues(alpha: 0.35),
          ),
        ),
        child: Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.lock_clock_rounded,
                  size: 16,
                  color: Color(0xFFD97706),
                ),
                const SizedBox(width: 8),
                Text(
                  'Session expired',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? const Color(0xFFFDE68A) : const Color(0xFF92400E),
                  ),
                ),
              ],
            ),
            TextButton(
              key: const ValueKey('banner_sign_in_restore_btn'),
              onPressed: () => _navigateToSignInRestore(context),
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFF0D9488),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: const Text(
                'Sign In / Restore with Kith ID',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
    } else {
      child = const SizedBox.shrink(key: ValueKey('global_online_hidden'));
    }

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

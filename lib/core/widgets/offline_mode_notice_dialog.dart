import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/services/sync_service.dart';
import '../services/connectivity_service.dart';
import '../theme/app_colors.dart';
import '../utils/haptic_feedback_helper.dart';

/// Reassuring, non-blocking notice shown once per offline session immediately
/// after the user's first offline write is safely committed to SQLite.
class OfflineModeNoticeDialog extends StatefulWidget {
  static const String defaultTitle = "You're Offline";
  static const String defaultMessage =
      "No internet connection detected. Your changes are safely saved on this device, can sync directly with nearby trip mates, and will auto-upload as soon as you're back online.";

  const OfflineModeNoticeDialog({super.key});

  static bool _hasShownInCurrentOfflineSession = false;
  static int _activeInstanceCount = 0;
  static VoidCallback? _connResetListener;
  static ConnectivityService? _trackedConn;
  static StreamSubscription<SyncStatus>? _syncResetSub;

  @visibleForTesting
  static void resetSessionForTesting() {
    _hasShownInCurrentOfflineSession = false;
    _activeInstanceCount = 0;
    if (_connResetListener != null && _trackedConn != null) {
      try {
        _trackedConn!.removeListener(_connResetListener!);
      } catch (_) {}
    }
    _connResetListener = null;
    _trackedConn = null;
    _syncResetSub?.cancel();
    _syncResetSub = null;
  }

  static void _bindReconnectReset({
    ConnectivityService? conn,
    SyncService? sync,
  }) {
    if (conn != null && !identical(_trackedConn, conn)) {
      if (_connResetListener != null && _trackedConn != null) {
        try {
          _trackedConn!.removeListener(_connResetListener!);
        } catch (_) {}
      }
      _trackedConn = conn;
      _connResetListener = () {
        if (conn.isOnline) {
          _hasShownInCurrentOfflineSession = false;
        }
      };
      conn.addListener(_connResetListener!);
    }
    if (sync != null && _syncResetSub == null) {
      _syncResetSub = sync.statusStream.listen((status) {
        if (status == SyncStatus.synced) {
          _hasShownInCurrentOfflineSession = false;
        }
      });
    }
  }

  /// Shows the non-blocking offline notice once per offline session right after
  /// an offline local write succeeds. Returns `true` if the dialog was shown.
  static Future<bool> showOncePerOfflineSessionIfNeeded(
    BuildContext context, {
    ConnectivityService? connectivityService,
    SyncService? syncService,
  }) async {
    final conn = connectivityService ?? ConnectivityService.maybeOf(context);
    SyncService? resolvedSync = syncService;
    if (resolvedSync == null) {
      try {
        resolvedSync = Provider.of<SyncService?>(context, listen: false);
      } catch (_) {}
    }

    _bindReconnectReset(conn: conn, sync: resolvedSync);

    final bool isOnline = conn != null
        ? conn.isOnline
        : (resolvedSync?.currentStatus != SyncStatus.offline);

    if (isOnline) {
      _hasShownInCurrentOfflineSession = false;
      return false;
    }

    if (_hasShownInCurrentOfflineSession ||
        _activeInstanceCount > 0 ||
        !context.mounted) {
      return false;
    }

    _hasShownInCurrentOfflineSession = true;
    HapticHelper.light();

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogCtx, _, _) => const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: OfflineModeNoticeDialog(),
        ),
      ),
      transitionBuilder: (ctx, animation, _, child) {
        final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
    return true;
  }

  @override
  State<OfflineModeNoticeDialog> createState() =>
      _OfflineModeNoticeDialogState();
}

class _OfflineModeNoticeDialogState extends State<OfflineModeNoticeDialog> {
  @override
  void initState() {
    super.initState();
    OfflineModeNoticeDialog._activeInstanceCount += 1;
  }

  @override
  void dispose() {
    if (OfflineModeNoticeDialog._activeInstanceCount > 0) {
      OfflineModeNoticeDialog._activeInstanceCount -= 1;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final titleColor = isDark ? Colors.white : const Color(0xFF222222);
    final bodyColor = isDark ? Colors.white70 : const Color(0xFF717171);

    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Container(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : const Color(0xFFEBEBEB),
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1F000000),
                blurRadius: 28,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.babuTeal.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.cloud_done_outlined,
                  color: AppColors.babuTeal,
                  size: 24,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                OfflineModeNoticeDialog.defaultTitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: titleColor,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                OfflineModeNoticeDialog.defaultMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: bodyColor,
                ),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.rauschPrimary,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                    elevation: 0,
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: () {
                    HapticHelper.light();
                    Navigator.of(context, rootNavigator: true).pop();
                  },
                  child: const Text('Got it'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

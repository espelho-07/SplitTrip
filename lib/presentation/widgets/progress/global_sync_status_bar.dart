import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/design_system/motion.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../data/services/sync_service.dart';
import '../../views/onboarding/widgets/recovery_key_sheet.dart';
import '../../views/sync/offline_synchronization_sheet.dart';

/// Top-level reactive connectivity and synchronization status bar.
///
/// Unobtrusive, elegant, and informative. Renders across Home views only when
/// connectivity is lost, mutations are pending, or synchronization is active.
/// Automatically hides when the device is online and fully synced.
class GlobalSyncStatusBar extends StatefulWidget {
  const GlobalSyncStatusBar({super.key});

  @override
  State<GlobalSyncStatusBar> createState() => _GlobalSyncStatusBarState();
}

class _GlobalSyncStatusBarState extends State<GlobalSyncStatusBar> {
  static const Duration _transientDebounce = Duration(milliseconds: 300);

  StreamSubscription<SyncStatus>? _statusSub;
  StreamSubscription<int>? _outboxSub;
  Timer? _debounceTimer;
  SyncService? _boundSync;

  SyncStatus _displayedStatus = SyncStatus.synced;
  int _displayedPendingCount = 0;
  int _displayedQuarantinedCount = 0;
  bool _displayedSessionExpired = false;
  String? _displayedErrorMessage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final syncService = Provider.of<SyncService?>(context, listen: false);
    if (!identical(syncService, _boundSync)) {
      _statusSub?.cancel();
      _outboxSub?.cancel();
      _debounceTimer?.cancel();
      _boundSync = syncService;
      if (syncService != null) {
        _captureFrom(syncService);
        _statusSub = syncService.statusStream.distinct().listen((_) {
          _scheduleStabilizedUpdate();
        });
        _outboxSub = syncService.outboxCountStream.distinct().listen((_) {
          _scheduleStabilizedUpdate();
        });
      }
    }
  }

  void _captureFrom(SyncService syncService) {
    _displayedStatus = syncService.currentStatus;
    _displayedPendingCount = syncService.pendingMutationCount;
    _displayedQuarantinedCount = syncService.quarantinedCount;
    _displayedSessionExpired = syncService.isSessionExpired;
    _displayedErrorMessage = syncService.lastErrorMessage;
  }

  bool _hasSameState(SyncService syncService) {
    return _displayedStatus == syncService.currentStatus &&
        _displayedPendingCount == syncService.pendingMutationCount &&
        _displayedQuarantinedCount == syncService.quarantinedCount &&
        _displayedSessionExpired == syncService.isSessionExpired &&
        _displayedErrorMessage == syncService.lastErrorMessage;
  }

  void _scheduleStabilizedUpdate() {
    if (!mounted || _boundSync == null) return;
    final syncService = _boundSync!;
    if (_hasSameState(syncService)) return;

    final nextStatus = syncService.currentStatus;
    final isTransient = nextStatus == SyncStatus.pending ||
        nextStatus == SyncStatus.syncing ||
        nextStatus == SyncStatus.reconnecting;

    _debounceTimer?.cancel();
    if (isTransient) {
      // Debounce rapid transient states (pending -> syncing -> 401/synced)
      // so the banner stays calm and never flickers every couple of seconds.
      _debounceTimer = Timer(_transientDebounce, () {
        if (!mounted || _boundSync == null) return;
        if (_hasSameState(_boundSync!)) return;
        setState(() {
          _captureFrom(_boundSync!);
        });
      });
    } else {
      setState(() {
        _captureFrom(syncService);
      });
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _statusSub?.cancel();
    _outboxSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final syncService = Provider.of<SyncService?>(context);
    if (syncService == null) return const SizedBox.shrink();

    // Sync immediately on initial/inherited rebuild if no debounce timer is active
    // and the live status is non-transient (error/offline/synced).
    final liveStatus = syncService.currentStatus;
    final isLiveTransient = liveStatus == SyncStatus.pending ||
        liveStatus == SyncStatus.syncing ||
        liveStatus == SyncStatus.reconnecting;
    if (!isLiveTransient || (_debounceTimer == null || !_debounceTimer!.isActive)) {
      if (!isLiveTransient && !_hasSameState(syncService)) {
        _captureFrom(syncService);
      }
    }

    final status = _displayedStatus;
    final pendingCount = _displayedPendingCount;
    final quarantinedCount = _displayedQuarantinedCount;
    final isSessionExpired = _displayedSessionExpired;
    final lastErrorMessage = _displayedErrorMessage;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Normal state: fully synced and not offline -> hide completely
    if (status == SyncStatus.synced && pendingCount == 0 && quarantinedCount == 0) {
      return const SizedBox.shrink();
    }
    if (status == SyncStatus.error &&
        !isSessionExpired &&
        pendingCount == 0 &&
        quarantinedCount == 0) {
      return const SizedBox.shrink();
    }

    Color bgColor;
    Color borderColor;
    Color textColor;
    IconData iconData;
    String message;
    String? actionLabel;
    VoidCallback? onAction;
    bool showSpinner = false;

    switch (status) {
      case SyncStatus.offline:
        if (pendingCount > 0) {
          bgColor = isDark ? const Color(0xFF261D11) : const Color(0xFFFFFBEB);
          borderColor = const Color(0xFFF59E0B).withValues(alpha: 0.35);
          textColor = const Color(0xFFF59E0B);
          iconData = Icons.cloud_off_rounded;
          message = 'Offline • $pendingCount change${pendingCount > 1 ? "s" : ""} saved locally';
          actionLabel = 'View';
          onAction = () {
            HapticHelper.light();
            OfflineSynchronizationSheet.show(context);
          };
        } else {
          bgColor = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
          borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
          textColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
          iconData = Icons.wifi_off_rounded;
          message = "You're offline. Your saved trips and expenses are still available.";
        }
        break;

      case SyncStatus.syncing:
        bgColor = isDark ? const Color(0xFF16192E) : const Color(0xFFEEF2FF);
        borderColor = const Color(0xFF6366F1).withValues(alpha: 0.35);
        textColor = const Color(0xFF6366F1);
        iconData = Icons.sync_rounded;
        message = 'Syncing changes with cloud...';
        showSpinner = true;
        break;

      case SyncStatus.pending:
        bgColor = isDark ? const Color(0xFF0F2321) : const Color(0xFFF0FDF4);
        borderColor = AppColors.emeraldPrimary.withValues(alpha: 0.35);
        textColor = isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary;
        iconData = Icons.cloud_queue_rounded;
        message = pendingCount > 1
            ? '$pendingCount changes syncing automatically'
            : 'Saving & syncing automatically...';
        showSpinner = true;
        break;

      case SyncStatus.reconnecting:
        bgColor = isDark ? const Color(0xFF261D11) : const Color(0xFFFFFBEB);
        borderColor = const Color(0xFFF59E0B).withValues(alpha: 0.35);
        textColor = const Color(0xFFF59E0B);
        iconData = Icons.wifi_protected_setup_rounded;
        message = 'Reconnecting to servers...';
        showSpinner = true;
        break;

      case SyncStatus.error:
        bgColor = isDark ? const Color(0xFF2B1116) : const Color(0xFFFFF1F2);
        borderColor = const Color(0xFFE11D48).withValues(alpha: 0.35);
        textColor = const Color(0xFFE11D48);
        if (isSessionExpired) {
          iconData = Icons.lock_clock_rounded;
          message = 'Your session has expired. Sign in again to synchronize your changes.';
          actionLabel = 'Sign in';
        } else if (quarantinedCount > 0) {
          iconData = Icons.sync_problem_rounded;
          message = '$quarantinedCount change${quarantinedCount > 1 ? "s" : ""} could not be synced.';
          actionLabel = 'Review';
        } else {
          iconData = Icons.sync_problem_rounded;
          message = lastErrorMessage ?? 'Unable to sync right now. Your local changes are preserved.';
          actionLabel = 'Review';
        }
        onAction = () {
          HapticHelper.light();
          if (isSessionExpired) {
            RecoveryKeySheet.show(context);
          } else {
            OfflineSynchronizationSheet.show(context);
          }
        };
        break;

      case SyncStatus.synced:
        return const SizedBox.shrink();
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticHelper.light();
        if (_displayedStatus == SyncStatus.error && isSessionExpired) {
          RecoveryKeySheet.show(context);
        } else {
          OfflineSynchronizationSheet.show(context);
        }
      },
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor, width: 1.0),
        ),
        child: Row(
          children: [
            if (showSpinner)
              KithBouncingDotsLoader(
                dotSize: 4.0,
                spacing: 3.0,
                dotColor: textColor,
                elevatedPill: false,
                padding: EdgeInsets.zero,
              )
            else
              Icon(iconData, size: 15, color: textColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onAction,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: textColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    actionLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: textColor,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

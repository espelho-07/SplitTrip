import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/config/app_config.dart';
import '../../../core/design_system/motion.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_elevation.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/kith_illustrated_badges.dart';
import '../../../core/widgets/shimmer_skeleton.dart';
import '../../../core/widgets/tactile_pressable.dart';
import '../../../data/repositories/expense_repository.dart';
import '../../../data/repositories/trip_repository.dart';
import '../../../data/services/local_storage_service.dart';
import '../../../domain/models/payment_verification_request.dart';
import '../../../domain/services/notification_service.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/home_viewmodel.dart';
import '../../widgets/refresh/context_refresh_cartoon_dialog.dart';
import '../../widgets/refresh/repeated_refresh_helper.dart';
import '../payment/payment_verification_view.dart';

enum _DateGroup {
  today,
  yesterday,
  earlierThisWeek,
  older,
}

class NotificationsView extends StatefulWidget {
  final bool embedded;

  const NotificationsView({
    super.key,
    this.embedded = false,
  });

  @override
  State<NotificationsView> createState() => _NotificationsViewState();
}

class _NotificationsViewState extends State<NotificationsView> {
  String _selectedFilter = 'all';
  bool _pushEnabled = true;
  bool _expenseAlerts = true;
  bool _settleAlerts = true;
  bool _tripAlerts = true;
  bool _ipoAlerts = true;

  List<AppNotificationItem> _notifications = [];
  String? _loadingNotificationId;
  bool _isInitialLoading = true;
  bool _isSyncing = false;
  StreamSubscription<AppNotificationItem>? _notifSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadNotifications();
      _setupRealtimeSubscription();
    });
  }

  @override
  void dispose() {
    _notifSub?.cancel();
    super.dispose();
  }

  void _setupRealtimeSubscription() {
    final notifService = Provider.of<NotificationService?>(context, listen: false);
    _notifSub?.cancel();
    _notifSub = notifService?.onNotification.listen((item) {
      if (!mounted) return;
      setState(() {
        _notifications.removeWhere((n) =>
            n.id == item.id ||
            (item.idempotencyKey != null &&
                item.idempotencyKey!.isNotEmpty &&
                n.idempotencyKey == item.idempotencyKey));
        _notifications.add(item);
        _notifications.sort(AppNotificationItem.compareNewestFirst);
      });
    });
  }

  Future<void> _loadNotifications() async {
    final storage = Provider.of<LocalStorageService?>(context, listen: false);
    if (storage == null) {
      if (mounted) setState(() => _isInitialLoading = false);
      return;
    }
    final notifService = Provider.of<NotificationService?>(context, listen: false);
    if (notifService != null) {
      await notifService.purgeExpiredCompletedTripNotifications();
    } else {
      await storage.purgeExpiredCompletedTripNotifications();
    }
    final raw = storage.getSavedNotifications();
    if (!mounted) return;
    setState(() {
      _isInitialLoading = false;
      _pushEnabled = storage.getBool('notif_pref_push') ?? true;
      _expenseAlerts = storage.getBool('notif_pref_expense') ?? true;
      _settleAlerts = storage.getBool('notif_pref_settlement') ?? true;
      _tripAlerts = storage.getBool('notif_pref_trip') ?? true;
      _ipoAlerts = storage.getBool('notif_pref_ipo') ?? true;

      _notifications = raw.map((json) => AppNotificationItem.fromJson(json)).toList();
      _notifications.sort(AppNotificationItem.compareNewestFirst);
    });

    await _syncNotifications();
  }

  Future<void> _syncNotifications() async {
    final authVm = Provider.of<AuthViewModel?>(context, listen: false);
    final user = authVm?.currentUser;
    if (user != null) {
      final notifService = Provider.of<NotificationService?>(context, listen: false);
      final apiClient = Provider.of<ApiClient?>(context, listen: false);
      final expenseRepo = Provider.of<ExpenseRepository?>(context, listen: false);
      final storage = Provider.of<LocalStorageService?>(context, listen: false);
      if (notifService != null && apiClient != null && storage != null) {
        if (mounted) setState(() => _isSyncing = true);
        try {
          await notifService.syncServerNotifications(apiClient);
          if (expenseRepo != null) {
            await expenseRepo.syncPendingVerifications(user.id);
          }
          if (mounted) {
            final updatedRaw = storage.getSavedNotifications();
            setState(() {
              _notifications = updatedRaw.map((json) => AppNotificationItem.fromJson(json)).toList();
              _notifications.sort(AppNotificationItem.compareNewestFirst);
            });
          }
        } catch (_) {
        } finally {
          if (mounted) setState(() => _isSyncing = false);
        }
      }
    }
  }

  Future<void> _markAllAsRead() async {
    HapticHelper.medium();
    final storage = Provider.of<LocalStorageService?>(context, listen: false);
    final apiClient = Provider.of<ApiClient?>(context, listen: false);
    await storage?.markAllNotificationsAsRead();
    if (apiClient != null) {
      try {
        await apiClient.post('/notifications/read-all', body: {});
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      for (final n in _notifications) {
        n.isRead = true;
      }
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All notifications marked as read ✓'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _showPreferencesSheet(BuildContext context, bool isDark, AppLocalizations l10n) {
    HapticHelper.light();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: EdgeInsets.fromLTRB(
            20,
            14,
            20,
            MediaQuery.paddingOf(ctx).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : const Color(0xFFDDDDDD),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Icon(Icons.tune_rounded, size: 20, color: AppColors.rauschPrimary),
                  const SizedBox(width: 8),
                  Text(
                    l10n.notificationsSettingsTitle,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _buildPrefSwitch(
                title: l10n.notificationsPushToggle,
                subtitle: 'Receive real-time push alerts on this device',
                value: _pushEnabled,
                isDark: isDark,
                onChanged: (v) {
                  final storage = context.read<LocalStorageService>();
                  storage.setBool('notif_pref_push', v);
                  setSheetState(() => _pushEnabled = v);
                  setState(() => _pushEnabled = v);
                },
              ),
              _buildPrefSwitch(
                title: l10n.notificationsExpenseToggle,
                subtitle: 'Notify when a friend logs or edits a shared expense',
                value: _expenseAlerts,
                isDark: isDark,
                onChanged: (v) {
                  final storage = context.read<LocalStorageService>();
                  storage.setBool('notif_pref_expense', v);
                  setSheetState(() => _expenseAlerts = v);
                  setState(() => _expenseAlerts = v);
                },
              ),
              _buildPrefSwitch(
                title: l10n.notificationsSettleToggle,
                subtitle: 'Instant alerts when debt is settled via UPI',
                value: _settleAlerts,
                isDark: isDark,
                onChanged: (v) {
                  final storage = context.read<LocalStorageService>();
                  storage.setBool('notif_pref_settlement', v);
                  setSheetState(() => _settleAlerts = v);
                  setState(() => _settleAlerts = v);
                },
              ),
              _buildPrefSwitch(
                title: l10n.notificationsTripToggle,
                subtitle: 'Alerts when members join or itinerary updates',
                value: _tripAlerts,
                isDark: isDark,
                onChanged: (v) {
                  final storage = context.read<LocalStorageService>();
                  storage.setBool('notif_pref_trip', v);
                  setSheetState(() => _tripAlerts = v);
                  setState(() => _tripAlerts = v);
                },
              ),
              if (AppConfig.enableIpoModule)
                _buildPrefSwitch(
                  title: 'IPO Reminders & Status Alerts',
                  subtitle: 'Timely reminders for IPO opening, closing, allotment & listing',
                  value: _ipoAlerts,
                  isDark: isDark,
                  onChanged: (v) {
                    final storage = context.read<LocalStorageService>();
                    final notifService = context.read<NotificationService>();
                    storage.setBool('notif_pref_ipo', v);
                    notifService.setPreference(NotificationCategory.ipoActivity, v);
                    setSheetState(() => _ipoAlerts = v);
                    setState(() => _ipoAlerts = v);
                  },
                ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPrefSwitch({
    required String title,
    required String subtitle,
    required bool value,
    required bool isDark,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            activeTrackColor: AppColors.rauschPrimary,
            onChanged: (v) {
              HapticHelper.selection();
              onChanged(v);
            },
          ),
        ],
      ),
    );
  }

  List<AppNotificationItem> get _filteredList {
    List<AppNotificationItem> filtered;
    switch (_selectedFilter) {
      case 'unread':
        filtered = _notifications.where((n) => !n.isRead).toList();
        break;
      case 'expenses':
        filtered = _notifications.where((n) => n.type == NotificationType.expense).toList();
        break;
      case 'settlements':
        filtered = _notifications.where((n) => n.type == NotificationType.settlement).toList();
        break;
      case 'members':
      case 'trips':
        filtered = _notifications.where((n) =>
            n.type == NotificationType.trip ||
            (n.subtype != null && n.subtype!.toLowerCase().contains('member'))).toList();
        break;
      case 'ipos':
        filtered = _notifications.where((n) => n.type == NotificationType.ipo).toList();
        break;
      case 'all':
      default:
        filtered = List<AppNotificationItem>.from(_notifications);
        break;
    }
    filtered.sort(AppNotificationItem.compareNewestFirst);
    return filtered;
  }

  _DateGroup _classifyDate(DateTime dt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final date = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(date).inDays;

    if (diffDays <= 0) {
      return _DateGroup.today;
    } else if (diffDays == 1) {
      return _DateGroup.yesterday;
    } else if (diffDays <= 7) {
      return _DateGroup.earlierThisWeek;
    } else {
      return _DateGroup.older;
    }
  }

  String _groupLabel(_DateGroup group) {
    switch (group) {
      case _DateGroup.today:
        return 'TODAY';
      case _DateGroup.yesterday:
        return 'YESTERDAY';
      case _DateGroup.earlierThisWeek:
        return 'EARLIER THIS WEEK';
      case _DateGroup.older:
        return 'OLDER';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = context.l10n;
    final items = _filteredList;
    final unreadCount = _notifications.where((n) => !n.isRead).length;
    final canvas = isDark ? AppColors.darkBackground : AppColors.canvasBackground;
    final cardSurface = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final hairline = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;

    final bodyContent = KithBouncingDotsOverlay(
      isLoading: _isSyncing,
      child: Column(
        children: [
          if (widget.embedded)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Activity',
                      style: AppTypography.displayHero(isDark: isDark),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.done_all_rounded, size: 20, color: ink),
                    tooltip: l10n.notificationsMarkRead,
                    onPressed: _notifications.isEmpty ? null : _markAllAsRead,
                  ),
                  IconButton(
                    icon: Icon(Icons.tune_rounded, size: 20, color: ink),
                    tooltip: l10n.notificationsSettingsTitle,
                    onPressed: () => _showPreferencesSheet(context, isDark, l10n),
                  ),
                ],
              ),
            ),
          Container(
            height: 44,
            margin: const EdgeInsets.symmetric(vertical: 6.0),
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              children: [
                _buildFilterChip('all', l10n.notificationsTabAll, isDark),
                _buildFilterChip('unread', 'Unread', isDark, count: unreadCount),
                _buildFilterChip('expenses', l10n.notificationsTabExpenses, isDark),
                _buildFilterChip('settlements', l10n.notificationsTabSettlements, isDark),
                _buildFilterChip('trips', 'Trips', isDark),
                _buildFilterChip('members', 'Members', isDark),
              ],
            ),
          ),
          Expanded(
            child: _isInitialLoading && items.isEmpty
                ? const NotificationsSkeleton()
                : items.isEmpty
                    ? _buildEmptyState(isDark, l10n)
                    : _buildGroupedList(items, isDark),
          ),
        ],
      ),
    );

    if (widget.embedded) {
      return Container(
        color: canvas,
        child: bodyContent,
      );
    }

    return Scaffold(
      backgroundColor: canvas,
      appBar: AppBar(
        backgroundColor: cardSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: hairline),
        ),
        leadingWidth: 56,
        leading: KithCircularBackButton(
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  l10n.notificationsTitle,
                  maxLines: 1,
                  style: AppTypography.titleLarge(isDark: isDark),
                ),
              ),
            ),
            if (unreadCount > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.rauschPrimary,
                  borderRadius: AppRadius.pillBorder,
                ),
                child: Text(
                  '$unreadCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.done_all_rounded, size: 20, color: ink),
            tooltip: l10n.notificationsMarkRead,
            onPressed: _notifications.isEmpty ? null : _markAllAsRead,
          ),
          IconButton(
            icon: Icon(Icons.tune_rounded, size: 20, color: ink),
            tooltip: l10n.notificationsSettingsTitle,
            onPressed: () => _showPreferencesSheet(context, isDark, l10n),
          ),
        ],
      ),
      body: bodyContent,
    );
  }

  Future<void> _showReopenRequestReviewSheet(
    BuildContext context, {
    required AppNotificationItem item,
    required String tripId,
    String? requestId,
  }) async {
    final tripName = item.tripName ?? 'Trip';
    final actorName = item.actorName ?? 'A member';
    bool isSubmitting = false;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFFFFFFFF),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.lock_open_rounded,
                    color: Color(0xFF0D9488),
                    size: 28,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Reopen "$tripName"?',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '$actorName requested to reopen this trip. Reopening will restore it to Active for all members.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF475569),
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('reopen_notif_decline_btn'),
                        onPressed: isSubmitting
                            ? null
                            : () async {
                                setSheetState(() => isSubmitting = true);
                                try {
                                  final repo = Provider.of<TripRepository?>(
                                    context,
                                    listen: false,
                                  );
                                  if (repo != null && requestId != null && requestId.isNotEmpty) {
                                    await repo.reviewTripReopening(
                                      tripId,
                                      requestId,
                                      action: 'REJECT',
                                    );
                                  }
                                } catch (_) {}
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Reopen request declined'),
                                      backgroundColor: Color(0xFF0F172A),
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF475569),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'Decline',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        key: const Key('reopen_notif_approve_btn'),
                        onPressed: isSubmitting
                            ? null
                            : () async {
                                setSheetState(() => isSubmitting = true);
                                try {
                                  final repo = context.read<TripRepository>();
                                  final homeVm = Provider.of<HomeViewModel?>(
                                    context,
                                    listen: false,
                                  );
                                  final authVm = Provider.of<AuthViewModel?>(
                                    context,
                                    listen: false,
                                  );
                                  await repo.reopenTrip(
                                    tripId,
                                    requestId: requestId,
                                  );
                                  if (homeVm != null && authVm?.currentUser != null) {
                                    await homeVm.refresh(authVm!.currentUser!.id);
                                  }
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          '"$tripName" reopened and restored to active ✓',
                                        ),
                                        backgroundColor: const Color(0xFF16A34A),
                                        behavior: SnackBarBehavior.floating,
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  setSheetState(() => isSubmitting = false);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Could not reopen trip: ${e.toString().replaceAll('Exception: ', '')}',
                                        ),
                                        backgroundColor: const Color(0xFFDC2626),
                                        behavior: SnackBarBehavior.floating,
                                      ),
                                    );
                                  }
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0D9488),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'Reopen Trip',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroupedList(List<AppNotificationItem> items, bool isDark) {
    final grouped = <_DateGroup, List<AppNotificationItem>>{};
    for (final item in items) {
      final grp = _classifyDate(item.timestamp);
      grouped.putIfAbsent(grp, () => []).add(item);
    }

    return RefreshIndicator(
      onRefresh: () async {
        await _syncNotifications();
        if (mounted &&
            RepeatedRefreshHelperTracker.instance
                .recordRefreshAndShouldShowHelper(
                  RefreshContextKey.profileNotifications,
                )) {
          unawaited(
            ContextRefreshCartoonDialog.show(
              context,
              contextKey: RefreshContextKey.profileNotifications,
            ),
          );
        }
      },
      color: AppColors.rauschPrimary,
      backgroundColor: isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface,
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        children: [
          for (final group in _DateGroup.values)
            if (grouped.containsKey(group) && grouped[group]!.isNotEmpty) ...[
              _buildSectionHeader(_groupLabel(group), isDark),
              for (final item in grouped[group]!) ...[
                _buildNotificationCard(item, isDark),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: 8),
            ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(top: 8.0, bottom: 8.0, left: 4.0, right: 4.0),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: isDark ? AppColors.darkTextMuted : const Color(0xFF64748B),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              height: 1,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.black.withValues(alpha: 0.06),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String key, String label, bool isDark, {int count = 0}) {
    final isSelected = _selectedFilter == key;
    return Padding(
      padding: const EdgeInsets.only(right: 8.0),
      child: TactilePressable(
        pressedScale: 0.96,
        isPrimaryAction: false,
        borderRadius: AppRadius.pillBorder,
        onTap: () {
          HapticHelper.selection();
          setState(() => _selectedFilter = key);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? (isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary)
                : (isDark ? AppColors.darkSurfaceCard : AppColors.surface1),
            borderRadius: AppRadius.pillBorder,
            border: Border.all(
              color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
              width: 1.0,
            ),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? (isDark ? Colors.black : Colors.white)
                      : (isDark ? AppColors.darkTextSecondary : AppColors.inkMuted),
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: isSelected ? AppColors.rauschPrimary : AppColors.rauschPrimary.withValues(alpha: 0.15),
                    borderRadius: AppRadius.pillBorder,
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: isSelected ? Colors.white : AppColors.rauschPrimary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNotificationCard(AppNotificationItem item, bool isDark) {
    IconData icon;
    Color iconColor;
    Color iconBg;

    switch (item.type) {
      case NotificationType.settlement:
        icon = Icons.payments_rounded;
        iconColor = AppColors.positiveGreenLight;
        iconBg = AppColors.positiveGreenLight.withValues(alpha: 0.15);
        break;
      case NotificationType.expense:
        icon = Icons.receipt_long_rounded;
        iconColor = AppColors.airbnbSuccess;
        iconBg = isDark
            ? AppColors.positiveGreenDark.withValues(alpha: 0.16)
            : AppColors.successSoftTint;
        break;
      case NotificationType.trip:
        final isMemberEvent = item.subtype?.toLowerCase().contains('member') == true ||
            item.title.toLowerCase().contains('member') ||
            item.title.toLowerCase().contains('joined');
        icon = isMemberEvent ? Icons.person_add_alt_1_rounded : Icons.flight_takeoff_rounded;
        iconColor = AppColors.rauschPrimary;
        iconBg = isDark
            ? AppColors.rauschPrimary.withValues(alpha: 0.16)
            : AppColors.rauschSoftTint;
        break;
      case NotificationType.ipo:
        icon = Icons.show_chart_rounded;
        iconColor = AppColors.rauschPrimary;
        iconBg = isDark
            ? AppColors.rauschPrimary.withValues(alpha: 0.16)
            : AppColors.rauschSoftTint;
        break;
      case NotificationType.system:
        icon = Icons.auto_awesome_rounded;
        iconColor = AppColors.amberAccent;
        iconBg = AppColors.amberAccent.withValues(alpha: 0.15);
        break;
    }

    final isLoadingThis = _loadingNotificationId == item.id;

    return TactilePressable(
      pressedScale: 0.985,
      isPrimaryAction: false,
      borderRadius: AppRadius.xlBorder,
      onTap: () async {
        HapticHelper.light();
        setState(() {
          _loadingNotificationId = item.id;
          item.isRead = true;
        });

        final storage = context.read<LocalStorageService>();
        final apiClient = Provider.of<ApiClient?>(context, listen: false);
        final authVm = Provider.of<AuthViewModel?>(context, listen: false);
        final expenseRepo = Provider.of<ExpenseRepository?>(context, listen: false);

        await storage.markNotificationAsRead(item.id);

        if (apiClient != null) {
          try {
            await apiClient.patch('/notifications/${item.id}/read', body: {});
          } catch (_) {}
        }

        try {
          final sub = item.subtype?.toUpperCase() ?? '';
          final isReopenRequest =
              sub == 'TRIP_REOPEN_REQUESTED' ||
              sub == 'TRIP_REOPENING_REQUESTED' ||
              (item.route != null && item.route!.contains('action=review_reopen'));
          if (isReopenRequest && mounted) {
            final routeUri = item.route != null ? Uri.tryParse(item.route!) : null;
            final tripId = item.tripId ??
                (routeUri != null && routeUri.pathSegments.length >= 2
                    ? routeUri.pathSegments[1]
                    : null);
            final requestId = routeUri?.queryParameters['requestId'];
            if (tripId != null && tripId.isNotEmpty) {
              setState(() => _loadingNotificationId = null);
              await _showReopenRequestReviewSheet(
                context,
                item: item,
                tripId: tripId,
                requestId: requestId,
              );
              if (mounted) _loadNotifications();
              return;
            }
          }

          if (item.type == NotificationType.settlement) {
            final currentUserId = authVm?.currentUser?.id;
            if (currentUserId != null) {
              final routeUri = item.route != null ? Uri.tryParse(item.route!) : null;
              final targetSettlementId = routeUri?.queryParameters['settlementId'];

              Map<String, dynamic>? findSavedMatch() {
                final all = storage.getSavedPaymentVerifications();
                if (targetSettlementId != null && targetSettlementId.isNotEmpty) {
                  final exact = all.where(
                    (p) =>
                        p['settlementId']?.toString() == targetSettlementId ||
                        p['id']?.toString() == targetSettlementId ||
                        p['id']?.toString() == 'pvr_$targetSettlementId',
                  ).firstOrNull;
                  if (exact != null) return exact;
                }
                final pending = storage.getPendingVerificationsForReceiver(userId: currentUserId);
                if (pending.isNotEmpty) return pending.first;
                return all.where(
                  (p) => p['receiverUserId']?.toString() == currentUserId,
                ).firstOrNull;
              }

              var match = findSavedMatch();
              if (match == null && expenseRepo != null) {
                await expenseRepo.syncPendingVerifications(currentUserId);
                match = findSavedMatch();
              }
              if (match != null) {
                final req = PaymentVerificationRequest.fromJson(match);
                if (mounted) {
                  setState(() => _loadingNotificationId = null);
                  await PaymentVerificationView.show(
                    context,
                    request: req,
                    allowReadOnlyIfResolved: true,
                  );
                  _loadNotifications();
                  return;
                }
              }
            }
          }

          if (item.route != null && item.route!.isNotEmpty && mounted) {
            final targetRoute = item.route!;
            setState(() => _loadingNotificationId = null);
            await context.push(targetRoute);
            if (mounted) {
              _loadNotifications();
            }
          }
        } finally {
          if (mounted) {
            setState(() => _loadingNotificationId = null);
          }
        }
      },
      child: Container(
        padding: const EdgeInsets.all(16.0),
        decoration: BoxDecoration(
          color: isDark
              ? (item.isRead ? AppColors.darkSurfaceCard : AppColors.darkSurfaceElevated)
              : AppColors.cardSurface,
          borderRadius: AppRadius.xlBorder,
          border: Border.all(
            color: isDark
                ? (item.isRead ? AppColors.darkBorderSubtle : AppColors.rauschPrimary.withValues(alpha: 0.45))
                : (item.isRead ? AppColors.borderSubtle : AppColors.rauschPrimary.withValues(alpha: 0.45)),
            width: item.isRead ? 1.0 : 1.3,
          ),
          boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: iconBg,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: isLoadingThis
                  ? const KithBouncingDotsLoader(
                      elevatedPill: false,
                      dotColor: AppColors.rauschPrimary,
                      dotSize: 4,
                      spacing: 3,
                      padding: EdgeInsets.zero,
                    )
                  : Icon(icon, color: iconColor, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          item.title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: item.isRead ? FontWeight.w600 : FontWeight.w700,
                            color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        item.timeAgo,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: isDark ? AppColors.darkTextMuted : AppColors.inkDim,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.description,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: isDark ? AppColors.darkTextSecondary : AppColors.inkMuted,
                    ),
                  ),
                  if (item.tripName != null || item.formattedAmount != null || item.actionLabel != null || isLoadingThis) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (item.tripName != null && item.tripName!.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF16202A) : AppColors.surface2,
                              borderRadius: AppRadius.buttonBorder,
                              border: Border.all(
                                color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.explore_outlined,
                                  size: 11,
                                  color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  item.tripName!,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: isDark ? AppColors.darkTextSecondary : AppColors.inkSoft,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (item.formattedAmount != null)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppColors.positiveGreenLight.withValues(alpha: 0.15),
                              borderRadius: AppRadius.buttonBorder,
                              border: Border.all(
                                color: AppColors.positiveGreenLight.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Text(
                              item.formattedAmount!,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: AppColors.positiveGreenLight,
                              ),
                            ),
                          ),
                        if (item.actionLabel != null || isLoadingThis)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.rauschPrimary.withValues(alpha: 0.12),
                              borderRadius: AppRadius.buttonBorder,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isLoadingThis) ...[
                                  const KithBouncingDotsLoader(
                                    elevatedPill: false,
                                    dotColor: AppColors.rauschPrimary,
                                    dotSize: 3.5,
                                    spacing: 2.5,
                                    padding: EdgeInsets.zero,
                                  ),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'Opening...',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.rauschPrimary,
                                    ),
                                  ),
                                ] else ...[
                                  Text(
                                    '${item.actionLabel!} →',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.rauschPrimary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (!item.isRead) ...[
              const SizedBox(width: 8),
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(top: 4),
                decoration: const BoxDecoration(
                  color: AppColors.rauschPrimary,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(bool isDark, AppLocalizations l10n) {
    return EmptyStateView(
      illustration: const KithIllustratedBellOrReceiptBadge(size: 72),
      title: 'No notifications yet',
      subtitle: l10n.notificationsEmptyDesc,
    );
  }
}

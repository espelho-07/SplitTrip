import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/design_system/components/liquid_glass_card.dart';
import '../../../core/design_system/kith_motion.dart';
import '../../../core/design_system/kith_responsive.dart';
import '../../../core/design_system/tokens/glass_tokens.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/error_formatter.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../core/utils/payer_summary_formatter.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/currency_display.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/kith_components.dart';
import '../../../core/widgets/member_avatar.dart';
import '../../../core/widgets/offline_mode_notice_dialog.dart';
import '../../../core/widgets/surface_card.dart';
import '../../../domain/enums/trip_lifecycle.dart';
import '../../../domain/models/balance_summary.dart';
import '../../../domain/models/expense.dart';
import '../../../domain/models/journey_moment.dart';
import '../../../domain/models/payment_verification_request.dart';
import '../../../domain/models/settlement_transaction.dart';
import '../../../domain/models/trip.dart';
import '../../../domain/models/trip_member.dart';
import '../../../domain/services/trip_export_service.dart';
import '../../viewmodels/auth_viewmodel.dart';
import 'creator_deleted_trip_view.dart';
import '../../viewmodels/home_viewmodel.dart';
import '../../viewmodels/trip_detail_viewmodel.dart';
import '../../../data/repositories/trip_repository.dart';
import '../../../data/repositories/expense_repository.dart';
import '../../../data/services/local_storage_service.dart';
import '../../../data/services/ble_discovery_service.dart';
import '../../../data/services/p2p_sync_service.dart';
import '../../../data/services/sync_service.dart';
import '../../../data/sync/ble_gatt_sync_layer.dart';
import '../../../data/sync/nearby_lan_auto_layer.dart';
import '../../../core/network/api_client.dart';
import '../../../core/payment/payment_models.dart';
import '../../../core/services/connectivity_service.dart';
import 'dart:async';
import '../../../core/localization/app_localizations.dart';
import '../add_expense/add_expense_view.dart';
import '../payment/payment_verification_view.dart';
import 'widgets/activity_log_sheet.dart';
import 'widgets/add_journey_moment_sheet.dart';
import 'widgets/add_journey_stop_sheet.dart';
import 'widgets/cloud_backup_status_pill.dart';
import 'widgets/expense_detail_sheet.dart';
import 'widgets/inline_nearby_sync_card.dart';
import 'widgets/member_spend_breakdown_sheet.dart';
import 'widgets/nearby_sync_badge.dart';
import 'widgets/nearby_trip_friends_radar_sheet.dart';
import '../../widgets/offline/sync_delay_sorry_dialog.dart';
import '../../widgets/refresh/context_refresh_cartoon_dialog.dart';
import '../../widgets/refresh/repeated_refresh_helper.dart';
import 'widgets/offline_qr_sync_sheet.dart';
import 'widgets/partial_payment_ledger_sheet.dart';
import 'widgets/payments_remaining_section.dart';
import 'widgets/trip_history_tab.dart';
import 'widgets/trip_payments_tab.dart';
import 'widgets/trip_completion_sheet.dart';
import 'widgets/trip_refresh_dialogs.dart';
import 'widgets/trip_sync_sheet.dart';
import 'widgets/settlement_sheet.dart';
import 'widgets/trip_reopen_sheet.dart';
import 'widgets/trip_qr_sheet.dart';
import 'widgets/leave_trip_sheet.dart';
import '../../../data/sync/cascade_offline_sync_orchestrator.dart';
import '../../../data/sync/sync_cascade_stage.dart';

class TripDetailView extends StatefulWidget {
  final String tripId;
  final String? settlementId;
  final String? expenseId;
  final bool initialFocusPayments;

  const TripDetailView({
    super.key,
    required this.tripId,
    this.settlementId,
    this.expenseId,
    this.initialFocusPayments = false,
  });

  @override
  State<TripDetailView> createState() => _TripDetailViewState();
}

class _TripDetailViewState extends State<TripDetailView> {
  int _topLevelTab = 0; // 0 = Spending, 1 = Journey, 2 = Memories
  int _spendingSubTab = 0; // 0 = Expenses, 1 = People, 2 = Categories
  int _paymentsSubTab = 0; // 0 = Payments, 1 = History
  bool _isPaymentsExpanded = false;
  final GlobalKey _paymentsSectionKey = GlobalKey();
  final TextEditingController _searchController = TextEditingController();
  bool _dismissedLocationPrompt = false;
  bool _initialLoading = true;
  bool _isOpeningDeepLink = false;
  String _deepLinkStatus = '';
  String? _activePresentedExpenseId;
  bool _isPresentedSheetOpen = false;
  bool _viewingCreatorDeletedSummary = false;
  bool _isBackgroundSyncing = false;
  bool _isManualSyncing = false;
  DateTime? _lastManualSyncTapAt;
  DateTime? _lastManualSyncSuccessAt;
  bool _showMissingExpensesQrBanner = false;
  Timer? _slowSyncTipTimer;
  Timer? _pullRefreshTipTimer;
  int? _lastObservedRealMembersCount;
  StreamSubscription<Map<String, dynamic>>? _notifSubscription;

  static const List<Map<String, String?>> _categories = [
    {'label': 'All', 'value': null, 'emoji': '✨'},
    {'label': 'Food', 'value': 'food', 'emoji': '🍕'},
    {'label': 'Transport', 'value': 'transport', 'emoji': '🚗'},
    {'label': 'Stay', 'value': 'stay', 'emoji': '🏨'},
    {'label': 'Fuel', 'value': 'fuel', 'emoji': '⛽'},
    {'label': 'Activity', 'value': 'activity', 'emoji': '🎟️'},
    {'label': 'Shopping', 'value': 'shopping', 'emoji': '🛍️'},
    {'label': 'Other', 'value': 'general', 'emoji': '📦'},
  ];

  @override
  void initState() {
    super.initState();
    if (widget.initialFocusPayments) {
      _topLevelTab = 0;
      _paymentsSubTab = 0;
      _isPaymentsExpanded = true;
    }
    final hasExpenseDeepLink = widget.expenseId != null && widget.expenseId!.isNotEmpty;
    final hasSettlementDeepLink = widget.settlementId != null && widget.settlementId!.isNotEmpty;
    _isOpeningDeepLink = hasExpenseDeepLink || hasSettlementDeepLink;
    _deepLinkStatus = hasExpenseDeepLink
        ? 'Opening Expense Details...'
        : (hasSettlementDeepLink ? 'Loading Payment Verification...' : '');

    final vm = context.read<TripDetailViewModel>();
    _notifSubscription = vm.notificationEvents.listen((notif) async {
      if (!mounted) return;
      if (notif['eventType'] == 'TRIP_DELETED') {
        HapticHelper.light();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This trip was deleted by the creator'),
          ),
        );
        context.go('/');
        return;
      }
      if (notif['eventType'] == 'TRIP_COMPLETION_REQUESTED') {
        final tripId = notif['tripId']?.toString() ?? widget.tripId;
        final tripName =
            notif['tripName']?.toString() ?? vm.trip?.name ?? 'this trip';
        await TripCompletionSyncPrompt.show(
          context,
          tripId: tripId,
          tripName: tripName,
        );
        return;
      }
      if (mounted) {
        final payerName = notif['payerName'] as String? ?? 'A friend';
        final amountInPaise = notif['amountInPaise'] as int? ?? 0;
        final formatted = CurrencyFormatter.formatPaise(amountInPaise, currencyCode: notif['currency'] as String? ?? 'INR');
        final l10n = context.l10n;
        HapticHelper.success();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.payments_rounded, color: AppColors.emeraldLight, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.settlementNotifBody(payerName, formatted),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final authVm = context.read<AuthViewModel>();
      final tripDetailVm = context.read<TripDetailViewModel>();
      final expenseRepo = context.read<ExpenseRepository>();
      var user = authVm.currentUser;
      if (user == null) {
        try {
          await authVm.initSession().timeout(const Duration(seconds: 1));
          user = authVm.currentUser;
        } catch (_) {}
      }
      if (!mounted) return;
      final effectiveUserId = user?.id ?? '';
      
      // 1. FAST LOCAL HYDRATION: Immediate (< 5ms) sync from cache/SQLite
      tripDetailVm.hydrateLocally(widget.tripId, effectiveUserId);
      if (mounted) {
        setState(() => _initialLoading = false);
        if (widget.initialFocusPayments) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final ctx = _paymentsSectionKey.currentContext;
            if (ctx != null && mounted) {
              Scrollable.ensureVisible(
                ctx,
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                alignment: 0.1,
              );
            }
          });
        }
      }

      // 2. Immediate Deep Link handling (ZERO LAG - does not block on network)
      if (mounted) {
        await _handleDeepLinkNavigation();
      }

      // 3. Background settlements & trip sync non-blocking
      if (mounted) {
        try {
          final syncSvc = context.read<SyncService>();
          ConnectivityService? connSvc;
          try {
            connSvc = context.read<ConnectivityService>();
          } catch (_) {}
          unawaited(syncSvc.triggerPriorityForegroundSync());
          _scheduleSlowSyncQrTip(syncSvc, connSvc);
        } catch (_) {}
      }
      unawaited(tripDetailVm.loadTrip(widget.tripId, effectiveUserId));
      if (mounted) {
        expenseRepo.getSettlements(widget.tripId);
      }

      // 4. Start participant-aware cascade offline sync pipeline
      if (mounted) {
        try {
          final orchestrator = context.read<CascadeOfflineSyncOrchestrator>();
          final storage = context.read<LocalStorageService>();
          ApiClient? apiClient;
          try {
            apiClient = context.read<ApiClient>();
          } catch (_) {}
          final deviceId = storage.getDeviceId();
          unawaited(orchestrator.start(
            tripId: widget.tripId,
            deviceId: deviceId,
            userId: effectiveUserId,
            apiClient: apiClient,
          ));
        } catch (_) {
          // Optional in isolated widget tests without full app MultiProvider.
        }
      }
    });
  }

  @override
  void dispose() {
    _slowSyncTipTimer?.cancel();
    _pullRefreshTipTimer?.cancel();
    _notifSubscription?.cancel();
    _searchController.dispose();
    try {
      context.read<TripDetailViewModel>().unsubscribeCurrentTrip();
    } catch (_) {}
    try {
      context.read<CascadeOfflineSyncOrchestrator>().stop();
    } catch (_) {}
    super.dispose();
  }

  /// Builds the participant-aware sync banner / card:
  /// - Solo / Virtual-Only trips (`hasOtherRealDevices == false`): shows only
  ///   [CloudBackupStatusPill] (bypassing P2P/BLE/Hotspot prompts).
  /// - Multi-device trips (`hasOtherRealDevices == true`): shows Layer 3
  ///   [InlineNearbySyncCard] only when offline and Layer 1+2 need guidance.
  String _formatLastSyncedLabel(DateTime? lastSynced) {
    if (lastSynced == null) {
      try {
        lastSynced = context.read<LocalStorageService>().getLastSyncTime();
      } catch (_) {}
    }
    if (lastSynced == null) return 'Last synced: Not synced yet';
    final diff = DateTime.now().difference(lastSynced);
    if (diff.inSeconds < 60) return 'Last synced: Just now';
    if (diff.inMinutes < 60) return 'Last synced: ${diff.inMinutes}m ago';
    if (diff.inHours < 24) return 'Last synced: ${diff.inHours}h ago';
    return 'Last synced: ${diff.inDays}d ago';
  }

  Future<void> _handleManualSyncNow(
    Trip trip,
    String? currentUserId,
    TripDetailViewModel tripDetailVm,
  ) async {
    final now = DateTime.now();
    if (_isManualSyncing) return;
    if (_lastManualSyncTapAt != null &&
        now.difference(_lastManualSyncTapAt!) < const Duration(seconds: 5)) {
      return;
    }
    _lastManualSyncTapAt = now;
    HapticHelper.light();

    ConnectivityService? conn;
    try {
      conn = context.read<ConnectivityService>();
    } catch (_) {
      if (ConnectivityService.hasConfiguredInstance) {
        conn = ConnectivityService.current;
      }
    }

    if (conn != null) {
      final online = await conn
          .refreshConnectivity(
            forceProbe: true,
            timeout: const Duration(seconds: 2),
          )
          .catchError((_) => conn!.isOnline);
      if (!online) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('You are offline — sync via QR instead'),
            action: SnackBarAction(
              label: 'QR Sync',
              textColor: const Color(0xFF2DD4BF),
              onPressed: () {
                if (!mounted) return;
                unawaited(
                  _openDirectQrSyncSheet(
                    context,
                    trip,
                    currentUserId,
                    tripDetailVm,
                    initialScanTab: true,
                  ),
                );
              },
            ),
          ),
        );
        return;
      }
    }

    if (!mounted) return;
    setState(() => _isManualSyncing = true);
    try {
      SyncService? syncService;
      ApiClient? apiClient;
      try {
        syncService = context.read<SyncService>();
      } catch (_) {}
      try {
        apiClient = context.read<ApiClient>();
      } catch (_) {}

      if (syncService != null) {
        await syncService.forceSyncTrip(trip.id, apiClient: apiClient);
      }
      if (currentUserId != null && currentUserId.isNotEmpty) {
        await tripDetailVm.refresh(currentUserId);
      }

      if (!mounted) return;
      setState(() => _lastManualSyncSuccessAt = DateTime.now());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Trip synced ✓'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to sync right now. Saved locally.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isManualSyncing = false);
      }
    }
  }

  Widget _buildManualSyncNowBar(
    BuildContext context,
    Trip trip,
    String? userId,
    TripDetailViewModel tripDetailVm,
    bool isDark,
  ) {
    final cardBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Cloud Sync',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 1),
                Builder(
                  builder: (context) {
                    SyncService? syncSvc;
                    try {
                      syncSvc = context.read<SyncService>();
                    } catch (_) {}
                    return StreamBuilder<DateTime?>(
                      stream: syncSvc?.lastSyncedAtStream,
                      initialData: _lastManualSyncSuccessAt ?? syncSvc?.lastSyncedAt,
                      builder: (context, snap) {
                        final streamTs = snap.data;
                        final manualTs = _lastManualSyncSuccessAt;
                        final ts = (streamTs != null &&
                                (manualTs == null || streamTs.isAfter(manualTs)))
                            ? streamTs
                            : manualTs;
                        return Text(
                          _formatLastSyncedLabel(ts),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: muted,
                          ),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),
          TactilePressable(
            key: const Key('trip_sync_now_btn'),
            onTap: _isManualSyncing
                ? null
                : () => _handleManualSyncNow(trip, userId, tripDetailVm),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFF0D9488),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_isManualSyncing)
                    const SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  else
                    const Icon(
                      Icons.sync_rounded,
                      size: 15,
                      color: Colors.white,
                    ),
                  const SizedBox(width: 6),
                  Text(
                    _isManualSyncing ? 'Syncing...' : 'Sync Now',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildParticipantAwareSyncSection(
    BuildContext context,
    Trip trip,
    String? userId,
    bool isDark,
  ) {
    final realCount = trip.realJoinedMembersCount;
    if (_lastObservedRealMembersCount != realCount) {
      final hadPrevious = _lastObservedRealMembersCount != null;
      _lastObservedRealMembersCount = realCount;
      if (hadPrevious) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          try {
            unawaited(
              context.read<CascadeOfflineSyncOrchestrator>().refreshParticipants(
                    updatedTripJson: trip.toJson(),
                  ),
            );
          } on ProviderNotFoundException {
            // Optional in isolated widget tests without CascadeOfflineSyncOrchestrator.
          }
        });
      }
    }

    CascadeOfflineSyncOrchestrator? orchestrator;
    try {
      orchestrator = context.watch<CascadeOfflineSyncOrchestrator>();
    } on ProviderNotFoundException {
      orchestrator = null;
    }

    final hasOtherReal = (orchestrator != null && orchestrator.isActive)
        ? (orchestrator.hasOtherRealDevices || trip.hasOtherRealDevices(userId))
        : trip.hasOtherRealDevices(userId);

    if (!hasOtherReal) {
      bool isOnline = true;
      try {
        isOnline = context.watch<ConnectivityService>().isOnline;
      } on ProviderNotFoundException {
        if (ConnectivityService.hasConfiguredInstance) {
          isOnline = ConnectivityService.current.isOnline;
        }
      }
      return Column(
        children: [
          CloudBackupStatusPill(isOnline: isOnline, isDark: isDark),
          const SizedBox(height: AppSpacing.sm),
        ],
      );
    }

    if (orchestrator == null) {
      return const SizedBox.shrink();
    }

    final activeOrchestrator = orchestrator;
    return Selector<
      CascadeOfflineSyncOrchestrator,
      ({SyncCascadeStage stage, String? fingerprint, String? method})
    >(
      selector: (_, o) => (
        stage: o.stage,
        fingerprint: o.lastLedgerFingerprint,
        method: o.lastSyncMethod,
      ),
      builder: (context, syncState, _) {
        try {
          final syncService = context.read<SyncService>();
          bool isOffline = false;
          try {
            isOffline = context.watch<ConnectivityService>().isOnline == false;
          } on ProviderNotFoundException {
            if (ConnectivityService.hasConfiguredInstance) {
              isOffline = ConnectivityService.current.isOnline == false;
            }
          }
          final showHotspotCard =
              syncState.stage == SyncCascadeStage.needsLocalNetworkAction &&
              isOffline &&
              syncService.pendingCount > 0;
          final showLedgerBadge =
              !showHotspotCard &&
              syncState.fingerprint != null &&
              (syncState.method != null ||
                  syncState.stage == SyncCascadeStage.synced);

          if (!showHotspotCard && !showLedgerBadge) {
            return const SizedBox.shrink();
          }

          if (showHotspotCard) {
            return Column(
              children: [
                InlineNearbySyncCard(tripId: trip.id),
                const SizedBox(height: AppSpacing.sm),
              ],
            );
          }

          final accent =
              isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary;
          final cardBg =
              isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard;
          final methodPrefix =
              (syncState.method != null && syncState.method!.isNotEmpty)
              ? 'Synced via ${syncState.method} • '
              : '';

          return Column(
            children: [
              InkWell(
                key: const Key('trip_ledger_verification_badge'),
                borderRadius: BorderRadius.circular(AppRadius.md),
                onTap: () {
                  HapticHelper.selection();
                  OfflineQrSyncSheet.show(
                    context,
                    tripId: trip.id,
                    orchestrator: activeOrchestrator,
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs + 2,
                  ),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(
                      color: AppColors.emeraldPrimary.withValues(alpha: 0.28),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.verified_rounded, size: 17, color: accent),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          '${methodPrefix}Code: ${syncState.fingerprint}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.bodySmall(isDark: isDark).copyWith(
                            color: isDark
                                ? AppColors.darkTextPrimary
                                : AppColors.lightTextPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.emeraldPrimary.withValues(
                            alpha: 0.12,
                          ),
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Text(
                          'A = B ✓',
                          style: AppTypography.badgeText(color: accent).copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
          );
        } on ProviderNotFoundException {
          return const SizedBox.shrink();
        }
      },
    );
  }

  void _showAddFriendDialog() {
    final nameController = TextEditingController();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tripDetailVm = context.read<TripDetailViewModel>();
    final trip = tripDetailVm.trip;
    String? localError;
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return AlertDialog(
              backgroundColor: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
              shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
              title: Text(
                'Add Friend to Trip',
                style: AppTypography.titleMedium(isDark: isDark),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Enter friend\'s name to add them as a trip member and split expenses.',
                    style: AppTypography.bodySmall(isDark: isDark),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TextField(
                    controller: nameController,
                    autofocus: true,
                    textCapitalization: TextCapitalization.words,
                    onChanged: (_) {
                      if (localError != null) {
                        setDialogState(() => localError = null);
                      }
                    },
                    decoration: InputDecoration(
                      hintText: 'Friend\'s name (e.g. Rahul, Tanya)',
                      prefixIcon: const Icon(Icons.person_outline_rounded, size: 20),
                      errorText: localError,
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final name = nameController.text.trim();
                          if (name.isEmpty) return;

                          // Check if friend with same name already exists in active members
                          if (trip != null &&
                              trip.members.any((m) =>
                                  !m.isMerged &&
                                  m.displayName.trim().toLowerCase() == name.toLowerCase())) {
                            setDialogState(() {
                              localError = '$name is already a member of this trip';
                            });
                            return;
                          }

                          setDialogState(() => isSubmitting = true);
                          final messenger = ScaffoldMessenger.of(context);
                          Navigator.pop(ctx);
                          final authVm = context.read<AuthViewModel>();
                          final user = authVm.currentUser;
                          if (user != null) {
                            try {
                              await tripDetailVm.addMember(name, user.id);
                              HapticHelper.success();
                            } catch (e) {
                              messenger.showSnackBar(
                                SnackBar(content: Text(KithErrorFormatter.format(e))),
                              );
                            }
                          }
                        },
                  child: isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Add Member'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showLeaveTripConfirmation(Trip trip, String currentUserId) {
    LeaveTripSheet.show(
      context,
      trip: trip,
      currentUserId: currentUserId,
    );
  }

  Future<void> _showDeleteTripConfirmation(Trip trip) async {
    final vm = context.read<TripDetailViewModel>();
    final isCompletedTrip =
        trip.lifecycleState == TripLifecycle.completed ||
        trip.lifecycleState == TripLifecycle.completedWithPendingChanges ||
        trip.lifecycleState == TripLifecycle.settled;
    final bodyText = isCompletedTrip
        ? '“${trip.name}” will be removed from your completed trips. If no other active members remain, all expenses, settlements, and notifications will be permanently purged.'
        : '“${trip.name}” will be removed from your trips. Joined members will automatically see it moved to their completed trips so their final hisab remains viewable.';
    final ctaLabel = isCompletedTrip ? 'Remove Trip' : 'Delete Forever';
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: const Color(0xFFFFFFFF),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              const Row(
                children: [
                  Icon(Icons.delete_forever_rounded, color: Color(0xFFDC2626), size: 24),
                  SizedBox(width: 10),
                  Text(
                    'Delete Trip Permanently?',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                bodyText,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(sheetCtx).pop(false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF0F172A),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(sheetCtx).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFDC2626),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        ctaLabel,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed == true && mounted) {
      try {
        await vm.deleteTrip();
        if (!mounted) return;
        HapticHelper.success();
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/home');
        }
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete trip: $e')),
        );
      }
    }
  }

  void _showCompleteTripConfirmation() {
    final tripDetailVm = context.read<TripDetailViewModel>();
    final trip = tripDetailVm.trip;
    if (trip == null) return;

    final remainingSettlements = tripDetailVm.balanceSummary.defaultSettlements;
    final totalPendingPaise = remainingSettlements.fold(0, (sum, s) => sum + s.amountInPaise);

    if (totalPendingPaise > 0) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final formattedTotal = CurrencyFormatter.formatPaise(totalPendingPaise, currencyCode: trip.currencyCode);

      showDialog(
        context: context,
        builder: (dCtx) => AlertDialog(
          backgroundColor: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
          shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
          title: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Pending Payments Remaining',
                  style: AppTypography.titleMedium(isDark: isDark),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'There is still $formattedTotal pending across members in this trip.\n\nPlease settle outstanding balances between members before completing this trip.',
                style: AppTypography.bodyMedium(isDark: isDark),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: Text(
                'Dismiss',
                style: TextStyle(color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF14B8A6),
                foregroundColor: Colors.white,
                shape: const RoundedRectangleBorder(borderRadius: AppRadius.mdBorder),
              ),
              onPressed: () {
                Navigator.pop(dCtx);
                _showSettlementSheet();
              },
              child: const Text('Review Payments'),
            ),
          ],
        ),
      );
      return;
    }

    TripCompletionSheet.show(
      context,
      tripId: trip.id,
      onTripCompleted: () {
        if (mounted) {
          _showSettlementSheet();
        }
      },
    );
  }

  void _showSettlementSheet() {
    final tripDetailVm = context.read<TripDetailViewModel>();
    final authVm = context.read<AuthViewModel>();
    final trip = tripDetailVm.trip;
    if (trip == null) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SettlementSheet(
        trip: trip,
        balanceSummary: tripDetailVm.balanceSummary,
        currentUserId: authVm.currentUser?.id ?? '',
        onRecordTransfer: (
          fromMemberId,
          toMemberId,
          amountInPaise, {
          paymentReference,
          recipientUpiId,
          fromName,
          toName,
          paymentStatus,
        }) async {
          final fromMember = trip.members.where((m) => m.id == fromMemberId).firstOrNull;
          final toMember = trip.members.where((m) => m.id == toMemberId).firstOrNull;
          await tripDetailVm.recordSettlement(
            fromMemberId: fromMemberId,
            toMemberId: toMemberId,
            amountInPaise: amountInPaise,
            paymentReference: paymentReference,
            recipientUpiId: recipientUpiId,
            fromName: fromName,
            toName: toName,
            paymentStatus: paymentStatus ?? 'paid',
            currentUserId: authVm.currentUser?.id ?? '',
            fromUserId: fromMember?.userId,
            toUserId: toMember?.userId,
          );
        },
      ),
    );
  }

  @override
  void didUpdateWidget(covariant TripDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final expenseChanged = widget.expenseId != null &&
        widget.expenseId!.isNotEmpty &&
        widget.expenseId != oldWidget.expenseId;
    final settlementChanged = widget.settlementId != null &&
        widget.settlementId!.isNotEmpty &&
        widget.settlementId != oldWidget.settlementId;

    if (expenseChanged || settlementChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _handleDeepLinkNavigation();
      });
    }
  }

  Future<void> _handleDeepLinkNavigation() async {
    final user = context.read<AuthViewModel>().currentUser;
    final effectiveUserId = user?.id ?? '';

    final hasExpenseDeepLink = widget.expenseId != null && widget.expenseId!.isNotEmpty;
    final hasSettlementDeepLink = widget.settlementId != null && widget.settlementId!.isNotEmpty;

    if (!hasExpenseDeepLink && !hasSettlementDeepLink) {
      return;
    }

    final currentVm = context.read<TripDetailViewModel>();
    final expenseRepo = context.read<ExpenseRepository>();
    final storage = context.read<LocalStorageService>();

    if (hasExpenseDeepLink) {
      if (_isPresentedSheetOpen && _activePresentedExpenseId == widget.expenseId) {
        return;
      }

      Expense? targetExpense = currentVm.expenses.where((e) => e.id == widget.expenseId).firstOrNull;
      
      if (targetExpense == null) {
        if (mounted) {
          setState(() {
            _isOpeningDeepLink = true;
            _deepLinkStatus = 'Fetching expense from cloud...';
          });
        }
        try {
          final freshExpenses = await expenseRepo.getExpenses(widget.tripId).timeout(const Duration(seconds: 3));
          targetExpense = freshExpenses.where((e) => e.id == widget.expenseId).firstOrNull;
        } catch (_) {}
      }

      if (mounted) {
        setState(() => _isOpeningDeepLink = false);
        if (targetExpense != null && targetExpense.tripId == widget.tripId && currentVm.trip != null) {
          _showExpenseDetailSheet(targetExpense, currentVm.trip!, effectiveUserId);
        } else {
          debugPrint('[TripDetailView] Target expense ${widget.expenseId} not found or mismatched with trip ${widget.tripId}');
        }
      }
    } else if (hasSettlementDeepLink) {
      final allPending = storage.getSavedPaymentVerifications();
      var match = allPending.firstWhere(
        (p) =>
            (p['settlementId'] == widget.settlementId || p['id'] == widget.settlementId) &&
            (p['tripId'] == null || p['tripId'] == widget.tripId),
        orElse: () => <String, dynamic>{},
      );

      if (match.isEmpty) {
        if (mounted) {
          setState(() {
            _isOpeningDeepLink = true;
            _deepLinkStatus = 'Syncing payment verification...';
          });
        }
        await expenseRepo.syncPendingVerifications(effectiveUserId);
        final updatedPending = storage.getSavedPaymentVerifications();
        match = updatedPending.firstWhere(
          (p) =>
              (p['settlementId'] == widget.settlementId || p['id'] == widget.settlementId) &&
              (p['tripId'] == null || p['tripId'] == widget.tripId),
          orElse: () => <String, dynamic>{},
        );
      }

      if (mounted) {
        setState(() => _isOpeningDeepLink = false);
        if (match.isNotEmpty) {
          final req = PaymentVerificationRequest.fromJson(match);
          final effectiveReq = (req.tripId.isEmpty && widget.tripId.isNotEmpty)
              ? req.copyWith(tripId: widget.tripId, tripName: currentVm.trip?.name ?? req.tripName)
              : req;

          if (effectiveReq.tripId == widget.tripId) {
            await PaymentVerificationView.show(
              context,
              request: effectiveReq,
              allowReadOnlyIfResolved: true,
            );
          } else {
            debugPrint('[TripDetailView] Settlement verification ${widget.settlementId} trip mismatch: expected ${widget.tripId}, found ${effectiveReq.tripId}');
          }
        }
      }
    }
  }

  void _showExpenseDetailSheet(Expense expense, Trip trip, String currentUserId) {
    if (_isPresentedSheetOpen && _activePresentedExpenseId == expense.id) {
      return;
    }
    if (_isPresentedSheetOpen) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    _isPresentedSheetOpen = true;
    _activePresentedExpenseId = expense.id;
    final tripDetailVm = context.read<TripDetailViewModel>();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ExpenseDetailSheet(
        expense: expense,
        trip: trip,
        currentUserId: currentUserId,
        onEdit: () async {
          final updated = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => AddExpenseView(
                tripId: trip.id,
                existingExpense: expense,
              ),
            ),
          );
          if (updated == true && mounted) {
            await tripDetailVm.refresh(currentUserId);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Updated "${expense.title}"')),
              );
            }
          }
        },
        onDelete: () async {
          await tripDetailVm.deleteExpense(expense.id, currentUserId);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Deleted "${expense.title}"')),
            );
          }
        },
        onRecordPartialPayment: ({
          required String paidByMemberId,
          required int amountInPaise,
          String? note,
          String paymentMethod = 'direct',
        }) async {
          final updated = await tripDetailVm.recordPartialPayment(
            expenseId: expense.id,
            paidByMemberId: paidByMemberId,
            amountInPaise: amountInPaise,
            note: note,
            paymentMethod: paymentMethod,
            currentUserId: currentUserId,
          );
          if (mounted &&
              (tripDetailVm.errorMessage == null ||
                  tripDetailVm.errorMessage!.isEmpty)) {
            await OfflineModeNoticeDialog.showOncePerOfflineSessionIfNeeded(
              context,
            );
          }
          return updated;
        },
      ),
    ).whenComplete(() {
      _isPresentedSheetOpen = false;
      _activePresentedExpenseId = null;
    });
  }

  void _showActivityLogsSheet() {
    final tripDetailVm = context.read<TripDetailViewModel>();
    tripDetailVm.fetchActivityLogs();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Consumer<TripDetailViewModel>(
        builder: (context, vm, _) => ActivityLogSheet(
          logs: vm.activityLogs,
          isLoading: vm.isLoadingActivity,
          onRefresh: vm.fetchActivityLogs,
        ),
      ),
    );
  }

  void _showExportSheet(Trip trip, List<Expense> expenses, BalanceSummary balanceSummary) {
    final textSummary = TripExportService.generateTextSummary(
      trip: trip,
      expenses: expenses,
      balanceSummary: balanceSummary,
    );
    final csvSummary = TripExportService.generateCsvSummary(
      trip: trip,
      expenses: expenses,
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
            borderRadius: AppRadius.topSheetBorder,
          ),
          padding: AppSpacing.bottomSheetPadding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Export Trip Financials', style: AppTypography.titleLarge(isDark: isDark)),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Copy or share clean formatted summaries and CSV reports for ${trip.name}.',
                style: AppTypography.bodySmall(isDark: isDark),
              ),
              const SizedBox(height: AppSpacing.lg),
              AppButton(
                text: 'Copy Text Summary',
                icon: Icons.copy_rounded,
                isFullWidth: true,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: textSummary));
                  HapticHelper.success();
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied financial summary to clipboard!')),
                  );
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              AppButton(
                text: 'Copy CSV Report',
                variant: AppButtonVariant.outline,
                icon: Icons.table_chart_outlined,
                isFullWidth: true,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: csvSummary));
                  HapticHelper.success();
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied CSV report to clipboard!')),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openDirectQrSyncSheet(
    BuildContext context,
    Trip trip,
    String? userId,
    TripDetailViewModel tripDetailVm, {
    bool initialScanTab = false,
  }) async {
    CascadeOfflineSyncOrchestrator? orchestrator;
    CascadeOfflineSyncOrchestrator? ephemeralOrchestrator;
    try {
      orchestrator = context.read<CascadeOfflineSyncOrchestrator>();
    } catch (_) {
      ephemeralOrchestrator = CascadeOfflineSyncOrchestrator(
        bleLayer: BleGattSyncLayer(
          bleService: BleDiscoveryService(),
          syncService: context.read<SyncService>(),
          storage: context.read<LocalStorageService>(),
        ),
        lanLayer: NearbyLanAutoLayer(
          p2pService: context.read<P2PSyncService>(),
          syncService: context.read<SyncService>(),
          storage: context.read<LocalStorageService>(),
        ),
        syncService: context.read<SyncService>(),
        connectivity: context.read<ConnectivityService>(),
        storage: context.read<LocalStorageService>(),
      );
      orchestrator = ephemeralOrchestrator;
    }

    orchestrator.triggerQrSync();
    await OfflineQrSyncSheet.show(
      context,
      tripId: trip.id,
      orchestrator: orchestrator,
      initialScanTab: initialScanTab,
    );
    ephemeralOrchestrator?.dispose();
    if (mounted && userId != null) {
      await tripDetailVm.loadTrip(trip.id, userId);
    }
  }

  Future<void> _handleSmartTripRefresh(
    Trip trip,
    String currentUserId,
    TripDetailViewModel tripDetailVm,
  ) async {
    final connectivity = ConnectivityService.maybeOf(context);
    bool isOnline = connectivity?.isOnline ?? true;
    if (connectivity != null) {
      try {
        isOnline = await connectivity
            .ensureOnline(forceProbe: true)
            .timeout(const Duration(milliseconds: 2500), onTimeout: () => false);
      } catch (_) {
        isOnline = false;
      }
    }

    if (!mounted) return;
    if (!isOnline) {
      unawaited(
        OfflineTravelerDialog.show(
          context,
          onScanQr: () => _openDirectQrSyncSheet(
            context,
            trip,
            currentUserId,
            tripDetailVm,
            initialScanTab: true,
          ),
        ),
      );
      return;
    }

    SyncService? syncService;
    try {
      syncService = context.read<SyncService>();
    } catch (_) {}

    ApiClient? apiClient;
    try {
      apiClient = context.read<ApiClient>();
    } catch (_) {}

    if (mounted) {
      setState(() => _isBackgroundSyncing = true);
    }
    _pullRefreshTipTimer?.cancel();
    try {
      if (syncService != null) {
        await syncService
            .forceSyncTrip(trip.id, apiClient: apiClient)
            .timeout(const Duration(seconds: 10), onTimeout: () {});
      } else if (apiClient != null) {
        unawaited(
          apiClient.wakeUpBackendInBackground(
            maxDuration: const Duration(seconds: 35),
          ),
        );
      }
      await tripDetailVm.refresh(currentUserId).timeout(
            const Duration(seconds: 10),
            onTimeout: () {},
          );
    } finally {
      _pullRefreshTipTimer?.cancel();
      if (mounted) {
        setState(() {
          _isBackgroundSyncing = false;
          _showMissingExpensesQrBanner = true;
        });
        if (RepeatedRefreshHelperTracker.instance
            .recordRefreshAndShouldShowHelper(
              _isPaymentsExpanded
                  ? RefreshContextKey.paymentsHistory
                  : RefreshContextKey.tripDetail,
            )) {
          final ctxKey = _isPaymentsExpanded
              ? RefreshContextKey.paymentsHistory
              : RefreshContextKey.tripDetail;
          unawaited(
            ContextRefreshCartoonDialog.show(
              context,
              contextKey: ctxKey,
              onPrimaryAction: () {
                if (!mounted) return;
                unawaited(
                  _openDirectQrSyncSheet(
                    context,
                    trip,
                    currentUserId,
                    tripDetailVm,
                    initialScanTab: true,
                  ),
                );
              },
              onSecondaryAction: ctxKey == RefreshContextKey.tripDetail
                  ? () {
                      if (!mounted) return;
                      unawaited(
                        _openDirectQrSyncSheet(
                          context,
                          trip,
                          currentUserId,
                          tripDetailVm,
                          initialScanTab: false,
                        ),
                      );
                    }
                  : null,
            ),
          );
        }
      }
    }
  }

  void _scheduleSlowSyncQrTip(
    SyncService syncService,
    ConnectivityService? connectivityService,
  ) {
    // Non-blocking inline sync bar + pull-to-refresh QR banner handles slow sync
    // without auto-launching modal dialogs.
  }

  void _showInviteShareDialog(Trip trip) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => TripQrSheet(trip: trip),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tripDetailVm = context.watch<TripDetailViewModel>();
    final tripRepo = context.watch<TripRepository>();
    final authVm = context.watch<AuthViewModel>();
    final l10n = context.l10n;

    final cachedTrip = tripRepo.getCachedTripById(widget.tripId);
    final trip = (tripDetailVm.trip?.id == widget.tripId)
        ? tripDetailVm.trip
        : cachedTrip;
    final user = authVm.currentUser;
    final balanceSummary = tripDetailVm.balanceSummary;

    if (trip == null) {
      if (tripDetailVm.isLoading || _initialLoading || tripDetailVm.errorMessage == null) {
        return Scaffold(
          backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => context.canPop() ? context.pop() : context.go('/home'),
            ),
          ),
          body: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              children: [
                if (_isOpeningDeepLink) ...[
                  _buildDeepLinkLoadingBanner(isDark),
                  const SizedBox(height: 16),
                ],
                const KithSkeletonLoader(height: 180, borderRadius: BorderRadius.all(Radius.circular(24))),
                const SizedBox(height: 20),
                const KithSkeletonLoader(height: 80, borderRadius: BorderRadius.all(Radius.circular(18))),
                const SizedBox(height: 16),
                const KithSkeletonLoader(height: 80, borderRadius: BorderRadius.all(Radius.circular(18))),
              ],
            ),
          ),
        );
      }

      return Scaffold(
        backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => context.canPop() ? context.pop() : context.go('/home'),
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.explore_off_rounded,
                  size: 56,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
                const SizedBox(height: 16),
                Text(
                  tripDetailVm.errorMessage ?? 'Trip not found',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () {
                    final uid = user?.id ?? '';
                    if (uid.isNotEmpty) {
                      setState(() => _initialLoading = true);
                      tripDetailVm.loadTrip(widget.tripId, uid);
                    }
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Retry'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.emeraldPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final gradientColors = AppColors.getGradient(trip.coverGradientIndex);
    final userNetPaise = balanceSummary.currentUserNetBalanceInPaise;
    final isCreator = user != null && trip.creatorId == user.id;

    if (trip.isDeletedByCreator && !_viewingCreatorDeletedSummary) {
      final storage = Provider.of<LocalStorageService?>(context, listen: false);
      final tripRepo = Provider.of<TripRepository?>(context, listen: false);
      return CreatorDeletedTripView(
        tripName: trip.name,
        requestAlreadySent: storage?.hasSentReopenRequest(trip.id) ?? false,
        onRequestReopen: (!isCreator && tripRepo != null)
            ? () async {
                await tripRepo.requestReopenFromDeletedTrip(trip.id);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Reopen request sent to the owner of "${trip.name}" ✓',
                      ),
                      backgroundColor: const Color(0xFF16A34A),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              }
            : null,
        onViewSummary: () {
          setState(() => _viewingCreatorDeletedSummary = true);
        },
        onBackToTrips: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/home');
          }
        },
      );
    }

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/home');
            }
          },
        ),
        title: Row(
          children: [
            Text(trip.emoji, style: const TextStyle(fontSize: 20)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                trip.name,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('trip_detail_qr_sync_button'),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 22),
            tooltip: 'QR Offline Sync',
            onPressed: () {
              HapticHelper.selection();
              _openDirectQrSyncSheet(context, trip, user?.id, tripDetailVm);
            },
          ),
          IconButton(
            icon: const Icon(Icons.qr_code_2_rounded, size: 22),
            tooltip: 'Share Trip & QR',
            onPressed: () => _showInviteShareDialog(trip),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, size: 20),
            tooltip: 'Trip Options',
            shape: const RoundedRectangleBorder(borderRadius: AppRadius.mdBorder),
            onSelected: (val) {
              if (val == 'nearby_radar') {
                NearbyTripFriendsRadarSheet.show(
                  context,
                  trip: trip,
                  syncService: context.read<SyncService>(),
                  p2pService: context.read<P2PSyncService>(),
                  onSyncCompleted: () {
                    if (user != null) {
                      tripDetailVm.loadTrip(trip.id, user.id);
                    }
                  },
                );
              } else if (val == 'sync_trip') {
                TripSyncSheet.show(
                  context,
                  tripId: trip.id,
                  syncService: context.read<SyncService>(),
                  p2pService: context.read<P2PSyncService>(),
                  onSyncCompleted: () {
                    if (user != null) {
                      tripDetailVm.loadTrip(trip.id, user.id);
                    }
                  },
                );
              } else if (val == 'friend') {
                _showAddFriendDialog();
              } else if (val == 'activity') {
                _showActivityLogsSheet();
              } else if (val == 'export') {
                _showExportSheet(trip, tripDetailVm.expenses, balanceSummary);
              } else if (val == 'leave_trip') {
                _showLeaveTripConfirmation(trip, user?.id ?? '');
              } else if (val == 'delete_trip' &&
                  (isCreator ||
                      trip.lifecycleState == TripLifecycle.completed ||
                      trip.lifecycleState == TripLifecycle.completedWithPendingChanges ||
                      trip.lifecycleState == TripLifecycle.settled)) {
                _showDeleteTripConfirmation(trip);
              }
            },
            itemBuilder: (ctx) => [
              if (trip.hasOtherRealDevices(user?.id))
                const PopupMenuItem(
                  value: 'nearby_radar',
                  child: Row(
                    children: [
                      Icon(Icons.radar_rounded, size: 18, color: AppColors.emeraldPrimary),
                      SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          'Nearby Trip Friends',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              const PopupMenuItem(
                value: 'sync_trip',
                child: Row(
                  children: [
                    Icon(Icons.sync_rounded, size: 18, color: AppColors.emeraldPrimary),
                    SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'Sync Trip (Cloud & Nearby)',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
              if (isCreator)
                const PopupMenuItem(
                  value: 'friend',
                  child: Row(
                    children: [
                      Icon(Icons.person_add_outlined, size: 18),
                      SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          'Add Virtual Member',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              const PopupMenuItem(
                value: 'activity',
                child: Row(
                  children: [
                    Icon(Icons.history_rounded, size: 18),
                    SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'Activity Log',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'export',
                child: Row(
                  children: [
                    Icon(Icons.file_download_outlined, size: 18),
                    SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'Export Financials',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'leave_trip',
                child: Row(
                  children: [
                    Icon(Icons.logout_rounded, size: 18, color: Color(0xFFDC2626)),
                    SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'Leave Trip',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFDC2626),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (isCreator ||
                  trip.lifecycleState == TripLifecycle.completed ||
                  trip.lifecycleState == TripLifecycle.completedWithPendingChanges ||
                  trip.lifecycleState == TripLifecycle.settled)
                const PopupMenuItem(
                  value: 'delete_trip',
                  child: Row(
                    children: [
                      Icon(Icons.delete_forever_rounded, size: 18, color: Color(0xFFDC2626)),
                      SizedBox(width: 10),
                      Text(
                        'Delete Trip',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFDC2626),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Builder(
            builder: (context) {
              SyncService? syncSvc;
              try {
                syncSvc = context.read<SyncService>();
              } catch (_) {}
              return StreamBuilder<SyncStatus>(
                stream: syncSvc?.statusStream,
                initialData: syncSvc?.currentStatus ?? SyncStatus.synced,
                builder: (context, _) {
                  final active = _isBackgroundSyncing || (syncSvc?.isSyncing ?? false);
                  return AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: active
                          ? GestureDetector(
                              key: const Key('trip_detail_top_sync_bar'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                HapticHelper.light();
                                SyncDelaySorryDialog.show(context);
                              },
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 6,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: (isDark
                                              ? const Color(0xFF0F172A)
                                              : const Color(0xFFFFFFFF))
                                          .withValues(alpha: 0.88),
                                      borderRadius: BorderRadius.circular(100),
                                      border: Border.all(
                                        color: isDark
                                            ? Colors.white12
                                            : const Color(0xFFE2E8F0),
                                      ),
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
                                        const Icon(
                                          Icons.sync_rounded,
                                          size: 15,
                                          color: Color(0xFF0D9488),
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            'Some changes are getting synced',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              color: isDark
                                                  ? const Color(0xFFF8FAFC)
                                                  : const Color(0xFF0F172A),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(key: Key('trip_detail_top_sync_idle')),
                    ),
                  );
                },
              );
            },
          ),
          Expanded(
            child: Stack(
              children: [
                RefreshIndicator(
                  color: const Color(0xFF0D9488),
                  onRefresh: () async {
                    if (user != null) {
                      await _handleSmartTripRefresh(trip, user.id, tripDetailVm);
                    }
                  },
                  child: KithResponsiveShell(
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.symmetric(
                        horizontal: context.kithHorizontalPadding,
                        vertical: 8.0,
                      ),
                      child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_showMissingExpensesQrBanner) ...[
                          Container(
                            key: const Key('missing_expenses_qr_banner'),
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF1E293B)
                                  : const Color(0xFFFFFFFF),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: const Color(0xFF0D9488).withValues(alpha: 0.35),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(
                                        Icons.qr_code_scanner_rounded,
                                        size: 18,
                                        color: Color(0xFF0D9488),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Looking like some expenses are missing?',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: isDark
                                              ? const Color(0xFFF8FAFC)
                                              : const Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      key: const Key('dismiss_missing_expenses_qr_banner'),
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                        color: Color(0xFF64748B),
                                      ),
                                      onPressed: () {
                                        setState(() => _showMissingExpensesQrBanner = false);
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  "Sync the whole ledger offline by scanning your friend's QR.",
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark
                                        ? const Color(0xFFCBD5E1)
                                        : const Color(0xFF475569),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                ElevatedButton.icon(
                                  key: const Key('scan_friends_qr_banner_btn'),
                                  onPressed: () => _openDirectQrSyncSheet(
                                    context,
                                    trip,
                                    user?.id,
                                    tripDetailVm,
                                    initialScanTab: true,
                                  ),
                                  icon: const Icon(
                                    Icons.qr_code_scanner_rounded,
                                    size: 16,
                                  ),
                                  label: const Text(
                                    "Scan Friend's QR",
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF0D9488),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 9,
                                    ),
                                    shape: const StadiumBorder(),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        // Hero Trip Financial Overview Card
                  _buildHeroTripCard(
                    trip,
                    balanceSummary,
                    userNetPaise,
                    _calculateUserSpentPaise(tripDetailVm.expenses, user?.id, trip),
                    isDark,
                    gradientColors,
                    l10n,
                    isCreator,
                    user?.id ?? '',
                  ),

                  const SizedBox(height: AppSpacing.md),

                  // Conditional "Payments Remaining" tracker (hidden when empty)
                  PaymentsRemainingSection(
                    trip: trip,
                    expenses: tripDetailVm.expenses,
                    currentUserId: user?.id ?? '',
                    onRecordInstallment: (exp, input) async {
                      await tripDetailVm.recordPartialPayment(
                        expenseId: exp.id,
                        paidByMemberId: input.paidByMemberId,
                        amountInPaise: input.amountInPaise,
                        currentUserId: user?.id ?? '',
                        note: input.note,
                        paymentMethod: input.paymentMethod,
                      );
                    },
                    onTransferCustody: (exp, newCustodianMemberId) async {
                      await tripDetailVm.transferRemainingCustody(
                        expenseId: exp.id,
                        newCustodianMemberId: newCustodianMemberId,
                        currentUserId: user?.id ?? '',
                      );
                    },
                  ),

                  // Actionable Payments & History directly below Settle Up
                  KeyedSubtree(
                    key: _paymentsSectionKey,
                    child: _buildPaymentsAndHistorySection(
                      tripDetailVm,
                      trip,
                      tripDetailVm.balanceSummary,
                      isDark,
                      user?.id ?? '',
                    ),
                  ),

                  const SizedBox(height: AppSpacing.md),

                  // Explicit trip-level Sync Now button + Last synced caption
                  _buildManualSyncNowBar(
                    context,
                    trip,
                    user?.id,
                    tripDetailVm,
                    isDark,
                  ),

                  // Participant-aware sync status: CloudBackupStatusPill (solo/virtual)
                  // or Layer 3 InlineNearbySyncCard (multi-device offline fallback)
                  _buildParticipantAwareSyncSection(context, trip, user?.id, isDark),

                  // Contextual Lifecycle Action Bar
                  _buildLifecycleActionBar(trip, isCreator, isDark, l10n),

                  const SizedBox(height: AppSpacing.lg),

                  // Top-Level Segmented Navigation [ 🏝️ Overview ] [ 💳 Spending ] [ 🗺️ Journey (if enabled) ]
                  KithSafeTextScale(
                    child: _buildTopTabSwitcher(trip, isDark, l10n),
                  ),

                  const SizedBox(height: AppSpacing.lg),

                  // Active Tab Content with smooth cross-fade
                  AnimatedSwitcher(
                    duration: KithMotionDurations.segmentSwitch,
                    switchInCurve: kithEaseOut,
                    switchOutCurve: Curves.easeInCubic,
                    child: KeyedSubtree(
                      key: ValueKey<int>(_topLevelTab),
                      child: _topLevelTab == 0
                          ? _buildOverviewSection(tripDetailVm, trip, balanceSummary, isDark, user?.id ?? '', l10n)
                          : _topLevelTab == 1
                              ? _buildSpendingSection(tripDetailVm, trip, balanceSummary, isDark, user?.id ?? '', l10n)
                              : trip.isJourneyEnabled
                                  ? _buildJourneySection(tripDetailVm, trip, isDark, user?.id ?? '')
                                  : _buildOverviewSection(tripDetailVm, trip, balanceSummary, isDark, user?.id ?? '', l10n),
                    ),
                  ),

                  const SizedBox(height: 90),
                ],
              ),
            ),
            ),
          ),
          if (_isOpeningDeepLink)
            Positioned(
              top: 14,
              left: 20,
              right: 20,
              child: Center(
                child: _buildDeepLinkLoadingBanner(isDark),
              ),
            ),
        ],
      ),
          ),
        ],
      ),
      floatingActionButton: trip.isDeletedByCreator
          ? null
          : FloatingActionButton.extended(
        onPressed: () async {
          HapticHelper.light();
          if (_topLevelTab == 0 || _topLevelTab == 1 || !trip.isJourneyEnabled) {
            if (!trip.lifecycleState.allowsExpenses) {
              _showSettlementSheet();
              return;
            }
            final homeVm = context.read<HomeViewModel>();
            final messenger = ScaffoldMessenger.of(context);
            final result = await context.push('/trip/${trip.id}/add-expense');
            if (result == true && user != null && mounted) {
              await tripDetailVm.loadTrip(trip.id, user.id);
              if (mounted) {
                homeVm.loadTrips(user.id);
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(l10n.tripsTitle),
                    behavior: SnackBarBehavior.floating,
                    duration: const Duration(seconds: 2),
                  ),
                );
              }
            }
          } else {
            _showAddJourneyMomentSheet(trip, tripDetailVm.expenses, user?.id ?? '');
          }
        },
        backgroundColor: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
        foregroundColor: isDark ? AppColors.darkBackground : Colors.white,
        elevation: 4,
        icon: Icon(
          (_topLevelTab == 0 || _topLevelTab == 1 || !trip.isJourneyEnabled)
              ? (trip.lifecycleState.allowsExpenses ? Icons.add_rounded : Icons.payments_outlined)
              : Icons.add_location_alt_rounded,
          size: 20,
        ),
        label: Text(
          (_topLevelTab == 0 || _topLevelTab == 1 || !trip.isJourneyEnabled)
              ? (trip.lifecycleState.allowsExpenses ? l10n.tripDetailBtnAddExpense : l10n.tripDetailBtnSettleUp)
              : l10n.tripDetailBtnAddMoment,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
      ),
    );
  }

  int _calculateUserSpentPaise(List<Expense> expenses, String? currentUserId, Trip trip) {
    if (currentUserId == null) return 0;
    final userMemberIds = <String>{currentUserId};
    for (final member in trip.members) {
      if (member.userId == currentUserId || member.id == currentUserId) {
        userMemberIds.add(member.id);
        if (member.userId.isNotEmpty) userMemberIds.add(member.userId);
        if (member.mergedIntoMemberId != null && member.mergedIntoMemberId!.isNotEmpty) {
          userMemberIds.add(member.mergedIntoMemberId!);
        }
      }
    }
    for (final member in trip.members) {
      if (member.mergedIntoMemberId != null && userMemberIds.contains(member.mergedIntoMemberId)) {
        userMemberIds.add(member.id);
        if (member.userId.isNotEmpty) userMemberIds.add(member.userId);
      }
    }
    if (trip.creatorId == currentUserId && trip.members.isNotEmpty) {
      userMemberIds.add(trip.members.first.id);
      if (trip.members.first.userId.isNotEmpty) {
        userMemberIds.add(trip.members.first.userId);
      }
    }

    int totalUserShare = 0;
    for (final exp in expenses) {
      if (exp.isDeleted) continue;
      final userSplits = exp.splits.where((s) => userMemberIds.contains(s.memberId)).toList();
      if (userSplits.isNotEmpty) {
        for (final s in userSplits) {
          totalUserShare += s.amountInPaise;
        }
      } else if (userMemberIds.contains(exp.paidById)) {
        totalUserShare += exp.amountInPaise;
      }
    }
    return totalUserShare;
  }

  Widget _buildHeroTripCard(
    Trip trip,
    BalanceSummary balanceSummary,
    int userNetPaise,
    int userSpentPaise,
    bool isDark,
    List<Color> gradientColors,
    AppLocalizations l10n,
    bool isCreator,
    String currentUserId,
  ) {
    final totalTripPaise = balanceSummary.totalTripSpentInPaise;
    final myDuesCount = SettlementSheet.filterMySettlements(
      trip: trip,
      currentUserId: currentUserId,
      settlements: balanceSummary.defaultSettlements,
    ).length;
    final netColor = userNetPaise > 0
        ? (isDark ? AppColors.positiveGreenDark : AppColors.positiveGreenLight)
        : (userNetPaise < 0
            ? (isDark ? AppColors.negativeRedDark : AppColors.negativeRedLight)
            : (isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary));

    return KithCard(
      padding: const EdgeInsets.all(20.0),
      borderRadius: BorderRadius.circular(22),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Trip Name (Full breathing room, never truncated)
              Padding(
                padding: const EdgeInsets.only(right: 68.0),
                child: Hero(
                  tag: 'trip_title_${trip.id}',
                  child: Material(
                    type: MaterialType.transparency,
                    child: Text(
                      trip.name,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),

              // 2. Subtitle: Date range, Members count, Lifecycle pill & Sync badge
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    '${DateFormatter.formatTripDateRange(trip.createdAt, trip.updatedAt)} • ${trip.members.where((m) => !m.isMerged).length == 1 ? l10n.tripCardMemberSingle : l10n.tripCardMemberPlural(trip.members.where((m) => !m.isMerged).length)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: trip.lifecycleState == TripLifecycle.active
                          ? (isDark ? const Color(0xFF065F46) : const Color(0xFFD1FAE5))
                          : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      trip.lifecycleState.displayName.toUpperCase(),
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: trip.lifecycleState == TripLifecycle.active
                            ? (isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857))
                            : (isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary),
                      ),
                    ),
                  ),
                  NearbySyncBadge(
                    p2pService: context.read<P2PSyncService>(),
                    syncService: context.read<SyncService>(),
                    tripId: trip.id,
                    trip: trip,
                  ),
                ],
              ),

              const SizedBox(height: 20),

              // 3. User Balance & Trip Spent (Clean, bold, matching Home screen hero)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          userNetPaise > 0
                              ? l10n.dashYouAreOwed.toUpperCase()
                              : (userNetPaise < 0 ? l10n.dashYouOwe.toUpperCase() : l10n.dashAllSettled.toUpperCase()),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: TweenAnimationBuilder<int>(
                            tween: IntTween(begin: 0, end: userNetPaise),
                            duration: const Duration(milliseconds: 350),
                            curve: Curves.easeOutCubic,
                            builder: (context, animatedNetPaise, _) {
                              final formattedNet = animatedNetPaise > 0
                                  ? '+${CurrencyFormatter.formatPaise(animatedNetPaise, currencyCode: trip.currencyCode)}'
                                  : (animatedNetPaise < 0
                                      ? '-${CurrencyFormatter.formatPaise(animatedNetPaise.abs(), currencyCode: trip.currencyCode)}'
                                      : CurrencyFormatter.formatPaise(0, currencyCode: trip.currencyCode));
                              return Text(
                                formattedNet,
                                style: TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.6,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                  color: netColor,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'TOTAL SPENT',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                          color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: TweenAnimationBuilder<int>(
                          tween: IntTween(begin: 0, end: totalTripPaise),
                          duration: const Duration(milliseconds: 350),
                          curve: Curves.easeOutCubic,
                          builder: (context, animatedTotalPaise, _) {
                            return Text(
                              CurrencyFormatter.formatPaise(animatedTotalPaise, currencyCode: trip.currencyCode),
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                fontFeatures: const [FontFeature.tabularFigures()],
                                color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 20),

              // 4. Action Buttons (Tactile KithButton)
              KithSafeTextScale(
                child: Row(
                  children: [
                    Expanded(
                    child: KithButton(
                      label: myDuesCount > 0
                          ? '${l10n.tripDetailBtnSettleUp} ($myDuesCount)'
                          : l10n.tripDetailBtnSettleUp,
                      icon: Icons.handshake_outlined,
                      variant: KithButtonVariant.primary,
                      onPressed: _showSettlementSheet,
                    ),
                  ),
                  if (isCreator && trip.lifecycleState == TripLifecycle.active) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: KithButton(
                        label: l10n.tripDetailCompleteBtn,
                        icon: Icons.check_circle_outline_rounded,
                        variant: KithButtonVariant.secondary,
                        onPressed: _showCompleteTripConfirmation,
                      ),
                    ),
                  ],
                ],
              ),
              ),
            ],
          ),

          // Top-Right Frosted Circle with Emoji (Exact match to Home Screen hero card)
          Positioned(
            right: 0,
            top: 4,
            child: Hero(
              tag: 'trip_emoji_${trip.id}',
              child: Material(
                type: MaterialType.transparency,
                child: Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
                    border: Border.all(
                      color: isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle,
                      width: 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    trip.emoji.isNotEmpty ? trip.emoji : '🏝️',
                    style: const TextStyle(fontSize: 26),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLifecycleActionBar(Trip trip, bool isCreator, bool isDark, AppLocalizations l10n) {
    if (trip.lifecycleState == TripLifecycle.active) {
      return const SizedBox.shrink();
    } else if (trip.lifecycleState == TripLifecycle.completing) {
      final syncService = Provider.of<SyncService?>(context);
      final pendingCount = syncService != null ? syncService.getPendingCountForTrip(trip.id) : 0;
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.amberAccent.withValues(alpha: 0.12),
          borderRadius: AppRadius.lgBorder,
          border: Border.all(
            color: AppColors.amberAccent.withValues(alpha: 0.3),
            width: 1,
          ),
        ),
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(AppColors.amberAccent),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    pendingCount > 0
                        ? l10n.tripDetailChangesSyncing(pendingCount)
                        : l10n.tripDetailFinishingSync,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : AppColors.amberAccent,
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              l10n.tripDetailSyncPendingDesc,
              style: AppTypography.bodySmall(isDark: isDark),
            ),
            const SizedBox(height: 12),
            AppButton(
              text: l10n.tripDetailViewSettlements,
              icon: Icons.payments_outlined,
              isFullWidth: true,
              height: 44,
              variant: AppButtonVariant.outline,
              onPressed: _showSettlementSheet,
            ),
          ],
        ),
      );
    } else if (trip.lifecycleState == TripLifecycle.completed || trip.lifecycleState == TripLifecycle.settling) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.indigoAccent.withValues(alpha: 0.12),
          borderRadius: AppRadius.lgBorder,
          border: Border.all(
            color: AppColors.indigoAccent.withValues(alpha: 0.3),
            width: 1,
          ),
        ),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: AppColors.indigoAccent, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.tripDetailCompletedTitle,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : AppColors.indigoAccent,
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              l10n.tripDetailSettledDesc,
              style: AppTypography.bodySmall(isDark: isDark),
            ),
            const SizedBox(height: 12),
            AppButton(
              text: l10n.tripDetailSettleNowBtn,
              icon: Icons.payments_outlined,
              isFullWidth: true,
              height: 44,
              onPressed: _showSettlementSheet,
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              icon: const Icon(Icons.lock_open_rounded, size: 16, color: AppColors.amberAccent),
              label: const Text('Request to Reopen Trip', style: TextStyle(color: AppColors.amberAccent, fontSize: 13)),
              onPressed: () {
                final authVm = context.read<AuthViewModel>();
                final currentUid = authVm.currentUser?.id ?? '';
                final isCreator = trip.creatorId == currentUid;
                TripReopenSheet.show(
                  context,
                  tripId: trip.id,
                  tripName: trip.name,
                  isOwner: isCreator,
                  onCompleted: () {
                    context.read<TripDetailViewModel>().refresh(currentUid);
                  },
                );
              },
            ),
          ],
        ),
      );
    } else {
      // Settled
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: (isDark ? AppColors.positiveGreenDark : AppColors.positiveGreenLight).withValues(alpha: 0.12),
          borderRadius: AppRadius.lgBorder,
        ),
        child: Row(
          children: [
            const Icon(Icons.task_alt_rounded, color: AppColors.positiveGreenLight, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Trip Fully Settled 🎉',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: isDark ? AppColors.positiveGreenDark : AppColors.positiveGreenLight,
                ),
              ),
            ),
          ],
        ),
      );
    }
  }

  Widget _buildTopTabSwitcher(Trip trip, bool isDark, AppLocalizations l10n) {
    final tabs = [
      {'label': l10n.tripDetailTabOverview, 'icon': Icons.space_dashboard_outlined, 'index': 0},
      {'label': l10n.tripDetailTabSpending, 'icon': Icons.credit_card_rounded, 'index': 1},
      if (trip.isJourneyEnabled)
        {'label': l10n.tripDetailTabJourney, 'icon': Icons.map_outlined, 'index': 2},
    ];

    return KithSegmentedControl<int>(
      items: tabs.map((t) => t['index'] as int).toList(),
      selectedItem: _topLevelTab,
      labelBuilder: (idx) => tabs.firstWhere((t) => t['index'] == idx)['label'] as String,
      iconBuilder: (idx) => tabs.firstWhere((t) => t['index'] == idx)['icon'] as IconData,
      onSelected: (idx) => setState(() => _topLevelTab = idx),
    );
  }

  void _showAddJourneyMomentSheet(Trip trip, List<Expense> expenses, String currentUserId) {
    final vm = context.read<TripDetailViewModel>();
    AddJourneyMomentSheet.show(
      context,
      trip: trip,
      expenses: expenses,
      currentUserId: currentUserId,
      onAdd: (moment) {
        vm.addJourneyMoment(moment);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Moment saved to Journey ✓'),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 2),
          ),
        );
      },
    );
  }

  Widget _buildOverviewSection(
    TripDetailViewModel vm,
    Trip trip,
    BalanceSummary balanceSummary,
    bool isDark,
    String currentUserId,
    AppLocalizations l10n,
  ) {
    final recentExpenses = ExpenseRepository.sortExpensesNewestFirst(vm.expenses)
        .take(4)
        .toList();
    final recentMoments = vm.journeyMoments.take(3).toList();
    final isCreator = trip.creatorId == currentUserId ||
        trip.members.any((m) => m.userId == currentUserId && m.isCreator);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,

      children: [
        // Trip Crew Card (Clean, focused, no duplicate trip name)
        LiquidGlassCard(
          padding: const EdgeInsets.all(18),
          borderRadius: GlassRadii.lgBorder,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KithSafeTextScale(
                child: Row(
                  children: [
                    Expanded(
                    child: InkWell(
                      onTap: () {
                        HapticHelper.light();
                        context.push('/trip/${trip.id}/members');
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.group_outlined,
                              size: 18,
                              color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Members (${trip.members.where((m) => !m.isMerged).length})',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isCreator) ...[
                            InkWell(
                              onTap: () {
                                HapticHelper.light();
                                context.push('/trip/${trip.id}/members/manage');
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                decoration: BoxDecoration(
                                  color: (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary).withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.manage_accounts_rounded, size: 13, color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary),
                                    const SizedBox(width: 3),
                                    Text(
                                      'Manage',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (isCreator)
                            InkWell(
                              key: const ValueKey('people_add_virtual_btn'),
                              onTap: _showAddFriendDialog,
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                decoration: BoxDecoration(
                                  color: (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary).withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.person_add_alt_1_rounded, size: 13, color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary),
                                    const SizedBox(width: 3),
                                    Text(
                                      '+ Add',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: trip.members.where((m) => !m.isMerged).map((m) {
                  final isSelf = m.userId == currentUserId || m.id == currentUserId;
                  final isVirtual = m.isVirtual;
                  return InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      HapticHelper.light();
                      context.push('/trip/${trip.id}/members');
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: isVirtual
                            ? (isDark ? Colors.amber.withValues(alpha: 0.12) : Colors.amber.withValues(alpha: 0.15))
                            : (isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle),
                        borderRadius: BorderRadius.circular(16),
                        border: isVirtual
                            ? Border.all(color: Colors.amber.withValues(alpha: 0.35), width: 1)
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MemberAvatar(name: m.displayName, size: 16),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              isSelf ? '${m.displayName} ${l10n.tripDetailYouSuffix}' : m.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isSelf ? FontWeight.w700 : FontWeight.w500,
                                color: isVirtual
                                    ? Colors.amber.shade700
                                    : (isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary),
                              ),
                            ),
                          ),
                          if (isVirtual) ...[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(
                                color: Colors.amber.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'VIRTUAL',
                                style: TextStyle(
                                  fontSize: 8,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.amber.shade800,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),

        const SizedBox(height: AppSpacing.lg),

        // Recent Spending Activity Section
        KithSafeTextScale(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  l10n.tripDetailRecentSpending,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.titleSmall(isDark: isDark),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: TextButton(
                  onPressed: () {
                    HapticHelper.selection();
                    setState(() => _topLevelTab = 1);
                  },
                  child: Text(
                    l10n.tripDetailViewAllSpending,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (recentExpenses.isEmpty) ...[
          EmptyStateView(
            emoji: '💳',
            title: l10n.tripDetailNoExpenses,
            subtitle: l10n.tripDetailNoExpensesSub,
            buttonText: l10n.tripDetailAddFirstExpense,
            onButtonPressed: () async {
              final homeVm = context.read<HomeViewModel>();
              final result = await context.push('/trip/${trip.id}/add-expense');
              if (result == true && mounted) {
                await vm.loadTrip(trip.id, currentUserId);
                homeVm.loadTrips(currentUserId);
              }
            },
          ),
        ] else ...[
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: recentExpenses.length,
            separatorBuilder: (ctx, i) => const SizedBox(height: 8),
            itemBuilder: (ctx, i) {
              final expense = recentExpenses[i];
              return _buildCleanExpenseRow(expense, trip, isDark, currentUserId, l10n);
            },
          ),
        ],

        if (trip.isJourneyEnabled) ...[
          const SizedBox(height: AppSpacing.lg),

          // Recent Journey Moments Section
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(l10n.tripDetailJourneyTimeline, style: AppTypography.titleSmall(isDark: isDark)),
              TextButton(
                onPressed: () {
                  HapticHelper.selection();
                  setState(() => _topLevelTab = 2);
                },
                child: Text(l10n.tripDetailViewFullJourney),
              ),
            ],
          ),
          if (recentMoments.isEmpty) ...[
            EmptyStateView(
              emoji: '🗺️',
              title: l10n.tripDetailNoMoments,
              subtitle: l10n.tripDetailNoMomentsSub,
              buttonText: l10n.tripDetailAddFirstMoment,
              onButtonPressed: () => _showAddJourneyMomentSheet(trip, vm.expenses, currentUserId),
            ),
          ] else ...[
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: recentMoments.length,
              separatorBuilder: (ctx, i) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final moment = recentMoments[i];
                return _buildCleanMomentRow(moment, isDark);
              },
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildCleanExpenseRow(Expense expense, Trip trip, bool isDark, String currentUserId, AppLocalizations l10n) {
    TripMember? payer = trip.members
        .where((m) =>
            m.id == expense.paidById ||
            m.userId == expense.paidById ||
            (m.mergedIntoMemberId != null && m.mergedIntoMemberId == expense.paidById))
        .firstOrNull;

    if (payer == null && expense.paidByMap != null && expense.paidByMap!.isNotEmpty) {
      for (final pId in expense.paidByMap!.keys) {
        final cand = trip.members
            .where((m) =>
                m.id == pId ||
                m.userId == pId ||
                (m.mergedIntoMemberId != null && m.mergedIntoMemberId == pId))
            .firstOrNull;
        if (cand != null) {
          payer = cand;
          break;
        }
      }
    }

    if (payer == null && expense.paidById == trip.creatorId) {
      payer = trip.members.where((m) => m.isCreator || m.userId == trip.creatorId).firstOrNull;
    }

    final userMember = trip.members.where((m) => m.userId == currentUserId || m.id == currentUserId).firstOrNull;
    final userMemberIds = <String>{currentUserId};
    if (userMember != null) {
      userMemberIds.add(userMember.id);
      if (userMember.userId.isNotEmpty) userMemberIds.add(userMember.userId);
      if (userMember.mergedIntoMemberId != null && userMember.mergedIntoMemberId!.isNotEmpty) {
        userMemberIds.add(userMember.mergedIntoMemberId!);
      }
    }
    for (final m in trip.members) {
      if (m.mergedIntoMemberId != null && userMemberIds.contains(m.mergedIntoMemberId)) {
        userMemberIds.add(m.id);
        if (m.userId.isNotEmpty) userMemberIds.add(m.userId);
      }
    }
    final userSplit = expense.splits.where((s) => userMemberIds.contains(s.memberId)).firstOrNull;
    final userSharePaise = userSplit?.amountInPaise ?? 0;
    final payerSummary = formatPayerSummary(
      expense,
      trip.members,
      currentUserId,
      currencyCode: trip.currencyCode,
      selfLabel: l10n.tripDetailYou,
    );

    return SurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: () => _showExpenseDetailSheet(expense, trip, currentUserId),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              expense.category.emoji,
              style: const TextStyle(fontSize: 20),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  expense.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$payerSummary · ${DateFormatter.formatRelative(expense.createdAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: context.isCompactPhone ? 104 : 140,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '₹${(expense.amountInPaise / 100).toStringAsFixed(0)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${l10n.tripDetailYourShare}: ₹${(userSharePaise / 100).toStringAsFixed(0)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                  ),
                ),
                if (PartialLedgerPill.shouldShow(expense)) ...[
                  const SizedBox(height: 4),
                  Text(
                    expense.remainingAmountInPaise > 0
                        ? '${CurrencyFormatter.formatPaise(expense.paidAmountInPaise, currencyCode: trip.currencyCode)} paid • ${CurrencyFormatter.formatPaise(expense.remainingAmountInPaise, currencyCode: trip.currencyCode)} still left'
                        : 'Paid in full ✓',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: expense.remainingAmountInPaise > 0
                          ? const Color(0xFFD97706)
                          : const Color(0xFF16A34A),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCleanMomentRow(JourneyMoment moment, bool isDark) {
    return SurfaceCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary).withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.place_rounded, size: 18, color: AppColors.emeraldPrimary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        moment.title,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                        ),
                      ),
                    ),
                    Text(
                      'Day ${moment.dayIndex} · ${DateFormatter.formatTime(moment.occurredAt)}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                      ),
                    ),
                  ],
                ),
                if (moment.placeName != null && moment.placeName!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(Icons.location_on_outlined, size: 12, color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          moment.placeName!,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (moment.note != null && moment.note!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    moment.note!,
                    style: TextStyle(
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<SettlementTransaction> _loadSettlementTransactions(
    Trip trip,
    ExpenseRepository expenseRepo,
    LocalStorageService storage,
  ) {
    final cached = expenseRepo.getCachedSettlements(trip.id);
    final byId = <String, SettlementTransaction>{};
    for (final map in cached) {
      final tx = SettlementTransaction.fromJson(map);
      final key = tx.id ?? '${tx.fromMemberId}->${tx.toMemberId}';
      byId[key] = tx;
    }

    // Merge verification metadata (proofImageUrl, status, transactionRef) if newer
    final verifs = storage.getSavedPaymentVerifications();
    for (final v in verifs) {
      if (v['tripId'] != trip.id) continue;
      final sid = (v['settlementId'] ?? v['id'])?.toString();
      if (sid == null || sid.isEmpty) continue;
      final canonicalSid = sid.startsWith('pvr_') && sid.length > 4
          ? sid.substring(4)
          : sid;
      final existing = byId[canonicalSid] ?? byId[sid];
      final mergeKey = existing != null
          ? (byId.containsKey(canonicalSid) ? canonicalSid : sid)
          : canonicalSid;
      final vStatus = SettlementTransaction.fromJson({
        'status': v['status'],
        'fromMemberId': '',
        'toMemberId': '',
        'amountInPaise': 0,
      }).status;
      final vProof =
          (v['proofImageUrl'] ??
                  v['proofUrl'] ??
                  v['proofLocalPath'] ??
                  v['proof_image_url'])
              ?.toString();
      final vRef = v['transactionRef']?.toString();
      if (existing != null) {
        byId[mergeKey] = existing.copyWith(
          status: vStatus,
          isSettled: vStatus == PaymentStatus.confirmed || existing.isSettled,
          proofImageUrl: (vProof != null && vProof.isNotEmpty)
              ? vProof
              : existing.proofImageUrl,
          transactionRef: (vRef != null && vRef.isNotEmpty)
              ? vRef
              : existing.transactionRef,
        );
      } else {
        byId[mergeKey] = SettlementTransaction(
          id: canonicalSid,
          fromMemberId: v['payerMemberId']?.toString() ?? '',
          toMemberId: v['receiverMemberId']?.toString() ?? '',
          payerName: v['payerName']?.toString(),
          recipientName: v['receiverName']?.toString(),
          amountInPaise: (v['amountInPaise'] as num?)?.toInt() ?? 0,
          status: vStatus,
          isSettled: vStatus == PaymentStatus.confirmed,
          proofImageUrl: vProof,
          transactionRef: vRef,
          markedPaidAt: DateTime.tryParse(v['createdAt']?.toString() ?? ''),
          confirmedAt: DateTime.tryParse(v['confirmedAt']?.toString() ?? ''),
          disputedAt: DateTime.tryParse(v['disputedAt']?.toString() ?? ''),
        );
      }
    }
    return byId.values.toList();
  }

  Widget _buildPaymentsAndHistorySection(
    TripDetailViewModel vm,
    Trip trip,
    BalanceSummary balanceSummary,
    bool isDark,
    String currentUserId,
  ) {
    final expenseRepo = context.read<ExpenseRepository>();
    final storage = context.read<LocalStorageService>();
    final allSettlements = _loadSettlementTransactions(trip, expenseRepo, storage);
    final actionableCount = TripPaymentsTab.countActionableItems(
      trip: trip,
      currentUserId: currentUserId,
      simplifiedSettlements: balanceSummary.defaultSettlements,
      inFlightSettlements: allSettlements,
    );

    final subtitle = actionableCount > 0
        ? '$actionableCount pending'
        : (allSettlements.isNotEmpty
            ? 'All settled • ${allSettlements.length} in history'
            : 'No pending proofs');

    return SurfaceCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const ValueKey('payments_collapsible_header'),
            borderRadius: BorderRadius.circular(20),
            onTap: () {
              HapticHelper.selection();
              setState(() => _isPaymentsExpanded = !_isPaymentsExpanded);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: 14,
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF0D9488).withValues(alpha: 0.18)
                          : const Color(0xFFF0FDFA),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.payments_rounded,
                      size: 19,
                      color: Color(0xFF0D9488),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Payments & History',
                          style: AppTypography.titleMedium(isDark: isDark)
                              .copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: AppTypography.bodySmall(isDark: isDark),
                        ),
                      ],
                    ),
                  ),
                  if (actionableCount > 0) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D9488),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$actionableCount',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  AnimatedRotation(
                    turns: _isPaymentsExpanded ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 22,
                      color: isDark
                          ? AppColors.darkTextSecondary
                          : AppColors.lightTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutQuart,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              switchInCurve: Curves.easeOutQuart,
              switchOutCurve: Curves.easeOutQuart,
              child: _isPaymentsExpanded
                  ? Padding(
                      key: const ValueKey('payments_history_expanded'),
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        0,
                        AppSpacing.md,
                        AppSpacing.md,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Divider(
                            height: 1,
                            color: isDark
                                ? AppColors.darkBorderSubtle
                                : AppColors.lightBorderSubtle,
                          ),
                          const SizedBox(height: AppSpacing.md),
                          KithSegmentedControl<int>(
                            items: const [0, 1],
                            selectedItem: _paymentsSubTab,
                            labelBuilder: (idx) => idx == 0 ? 'Payments' : 'History',
                            badgeBuilder: (idx) =>
                                idx == 0 && actionableCount > 0 ? actionableCount : null,
                            onSelected: (idx) => setState(() => _paymentsSubTab = idx),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 240),
                            switchInCurve: Curves.easeOutQuart,
                            switchOutCurve: Curves.easeOutQuart,
                            child: _paymentsSubTab == 0
                                ? KeyedSubtree(
                                    key: const ValueKey('payments_subtab_0'),
                                    child: TripPaymentsTab(
                      trip: trip,
                      currentUserId: currentUserId,
                      simplifiedSettlements:
                          balanceSummary.defaultSettlements,
                      inFlightSettlements: allSettlements,
                      onPayViaUpi: (_) async => _showSettlementSheet(),
                      onMarkPaid: (payable, submission) async {
                        final fromMember = trip.members
                            .where((m) => m.id == payable.fromMemberId)
                            .firstOrNull;
                        final toMember = trip.members
                            .where((m) => m.id == payable.toMemberId)
                            .firstOrNull;
                        final isVirtualRecipient =
                            toMember == null ||
                            toMember.isVirtualMember ||
                            toMember.userId.isEmpty;
                        final newId =
                            'stl_${DateTime.now().millisecondsSinceEpoch}';
                        await expenseRepo.recordSettlement(
                          tripId: trip.id,
                          settlementId: newId,
                          fromMemberId: payable.fromMemberId,
                          toMemberId: payable.toMemberId,
                          amountInPaise: submission.amountInPaise,
                          paymentReference: submission.transactionRef,
                          note: submission.note,
                          fromName:
                              fromMember?.displayName ?? payable.payerName,
                          toName:
                              toMember?.displayName ?? payable.recipientName,
                          tripName: trip.name,
                          fromUserId: fromMember?.userId,
                          toUserId: toMember?.userId,
                          paymentStatus:
                              isVirtualRecipient ? 'confirmed' : 'marked_paid',
                        );
                        if (submission.proofImagePath != null &&
                            submission.proofImagePath!.isNotEmpty) {
                          await expenseRepo.submitSettlementProof(
                            tripId: trip.id,
                            verificationId: newId,
                            settlementId: newId,
                            payerName:
                                fromMember?.displayName ?? payable.payerName,
                            receiverName:
                                toMember?.displayName ?? payable.recipientName,
                            amountInPaise: submission.amountInPaise,
                            transactionRef: submission.transactionRef,
                            proofImageUrl: submission.proofImagePath,
                            proofNote: submission.note,
                          );
                        }
                        await vm.refresh(currentUserId);
                      },
                      onConfirmReceived: (s) async {
                        final sid =
                            s.id ?? '${s.fromMemberId}_${s.toMemberId}';
                        await expenseRepo.confirmSettlementVerification(
                          tripId: trip.id,
                          verificationId: sid,
                          settlementId: sid,
                          payerName: s.payerName,
                          receiverName: s.recipientName,
                          amountInPaise: s.amountInPaise,
                        );
                        PaymentVerificationView.markResolvedByIds(
                          settlementId: sid,
                          status: 'confirmed',
                        );
                        await vm.refresh(currentUserId);
                      },
                      onResendAlert: (s) async {
                        final sid =
                            s.id ?? '${s.fromMemberId}_${s.toMemberId}';
                        await expenseRepo.resendSettlementAlert(
                          tripId: trip.id,
                          settlementId: sid,
                        );
                        await vm.refresh(currentUserId);
                      },
                      onMarkNotReceived: (s) async {
                        final sid =
                            s.id ?? '${s.fromMemberId}_${s.toMemberId}';
                        await expenseRepo.disputeSettlementVerification(
                          tripId: trip.id,
                          verificationId: sid,
                          settlementId: sid,
                          payerName: s.payerName,
                          receiverName: s.recipientName,
                          amountInPaise: s.amountInPaise,
                          reason: 'Marked not received by receiver',
                        );
                        PaymentVerificationView.markResolvedByIds(
                          settlementId: sid,
                          status: 'disputed',
                        );
                        await vm.refresh(currentUserId);
                      },
                      onSubmitProof: (s, submission) async {
                        final sid =
                            s.id ?? '${s.fromMemberId}_${s.toMemberId}';
                        await expenseRepo.submitSettlementProof(
                          tripId: trip.id,
                          verificationId: sid,
                          settlementId: sid,
                          payerName: s.payerName,
                          receiverName: s.recipientName,
                          amountInPaise: s.amountInPaise,
                          transactionRef: submission.transactionRef,
                          proofImageUrl: submission.proofImagePath,
                          proofNote: submission.note,
                        );
                        await vm.refresh(currentUserId);
                      },
                                    )
                                  )
                                : KeyedSubtree(
                                    key: const ValueKey('payments_subtab_1'),
                                    child: TripHistoryTab(
                                      trip: trip,
                                      settlements: allSettlements,
                                      expenses: vm.expenses,
                                      onViewDetailedHisab: (_, _) => _showSettlementSheet(),
                                      onTapExpense: (exp) =>
                                          _showExpenseDetailSheet(exp, trip, currentUserId),
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey('payments_history_collapsed')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpendingSection(
    TripDetailViewModel vm,
    Trip trip,
    BalanceSummary balanceSummary,
    bool isDark,
    String currentUserId,
    AppLocalizations l10n,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSpendingSubSwitcher(
          isDark,
          vm.expenses.length,
          trip.members.where((m) => !m.isMerged).length,
          l10n,
        ),
        const SizedBox(height: AppSpacing.md),
        if (_spendingSubTab == 0)
          _buildExpensesTab(vm, trip, isDark, currentUserId, l10n)
        else if (_spendingSubTab == 1)
          _buildBalancesAndPeopleTab(
            trip,
            balanceSummary,
            vm.expenses,
            isDark,
            currentUserId,
          )
        else
          _buildCategoriesBreakdownTab(trip, vm.expenses, isDark),
      ],
    );
  }

  Widget _buildSpendingSubSwitcher(
    bool isDark,
    int expenseCount,
    int memberCount,
    AppLocalizations l10n,
  ) {
    final subTabs = [
      {'label': l10n.tripDetailTabExpenses, 'index': 0, 'count': expenseCount},
      {'label': l10n.tripDetailTabPeople, 'index': 1, 'count': memberCount},
      {'label': l10n.tripDetailTabCategories, 'index': 2, 'count': 0},
    ];

    return KithSegmentedControl<int>(
      items: const [0, 1, 2],
      selectedItem: _spendingSubTab,
      labelBuilder: (idx) => subTabs[idx]['label'] as String,
      badgeBuilder: (idx) {
        final c = subTabs[idx]['count'] as int;
        return c > 0 ? c : null;
      },
      onSelected: (idx) => setState(() => _spendingSubTab = idx),
    );
  }

  Widget _buildJourneySection(TripDetailViewModel vm, Trip trip, bool isDark, String currentUserId) {
    final moments = vm.journeyMoments;
    final locationPromptBanner = !_dismissedLocationPrompt
        ? Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
              borderRadius: AppRadius.mdBorder,
              border: Border.all(color: isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.location_on_outlined, size: 18, color: AppColors.emeraldPrimary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Auto-create Journey',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: isDark ? Colors.white : Colors.black87),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Kith can use your location during this trip to build your Journey automatically.',
                  style: TextStyle(fontSize: 12, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () {
                        setState(() => _dismissedLocationPrompt = true);
                      },
                      child: Text('Not now', style: TextStyle(color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted, fontSize: 12)),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: () async {
                        setState(() => _dismissedLocationPrompt = true);
                        final granted = await PermissionService.requestLocationPermission();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(granted ? 'Location-assisted Journey enabled ✓' : 'Location permission not granted'),
                            ),
                          );
                        }
                      },
                      child: const Text('Enable', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ],
            ),
          )
        : const SizedBox.shrink();

    final Map<int, List<JourneyMoment>> dayMap = {};
    for (final m in moments) {
      dayMap.putIfAbsent(m.dayIndex, () => []).add(m);
    }
    final sortedDays = dayMap.keys.toList()..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        locationPromptBanner,
        _buildItineraryStopsSection(vm, trip, isDark),
        const SizedBox(height: AppSpacing.lg),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Travel Timeline (${moments.length})', style: AppTypography.titleSmall(isDark: isDark)),
            TextButton.icon(
              onPressed: () => _showAddJourneyMomentSheet(trip, vm.expenses, currentUserId),
              icon: const Icon(Icons.add_location_alt_outlined, size: 16),
              label: const Text('Add Moment'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        if (moments.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            child: EmptyStateView(
              emoji: '🗺️',
              title: 'No memories yet.',
              subtitle: 'Add your first moment when something worth remembering happens.',
              buttonText: 'Add Moment',
              onButtonPressed: () => _showAddJourneyMomentSheet(trip, vm.expenses, currentUserId),
            ),
          )
        else ...[
          ...sortedDays.map((day) {
            final dayMoments = dayMap[day]!;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'DAY $day',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                            color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Divider(color: isDark ? Colors.white12 : Colors.black12)),
                    ],
                  ),
                ),
                ...dayMoments.map((moment) {
                  final linkedExp = moment.expenseId != null
                      ? vm.expenses.where((e) => e.id == moment.expenseId).firstOrNull
                      : null;

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SurfaceCard(
                      padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary).withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.place_rounded, size: 18, color: AppColors.emeraldPrimary),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      moment.title,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    DateFormatter.formatTime(moment.occurredAt),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                                    ),
                                  ),
                                ],
                              ),
                              if (moment.placeName != null && moment.placeName!.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Row(
                                  children: [
                                    Icon(Icons.location_on_outlined, size: 12, color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted),
                                    const SizedBox(width: 3),
                                    Expanded(
                                      child: Text(
                                        moment.placeName!,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              if (moment.note != null && moment.note!.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  moment.note!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark ? Colors.white70 : Colors.black87,
                                  ),
                                ),
                              ],
                              if (linkedExp != null) ...[
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Linked: ${linkedExp.title} (₹${(linkedExp.amountInPaise / 100).toStringAsFixed(0)})',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 16, color: Colors.grey),
                          onPressed: () {
                            HapticHelper.light();
                            vm.deleteJourneyMoment(moment.id);
                          },
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          );
        }),
      ],
      ],
    );
  }

  Widget _buildItineraryStopsSection(TripDetailViewModel vm, Trip trip, bool isDark) {
    final stops = vm.journeyStops;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Itinerary Stops (${stops.length})', style: AppTypography.titleSmall(isDark: isDark)),
            TextButton.icon(
              onPressed: () {
                HapticHelper.light();
                AddJourneyStopSheet.show(
                  context,
                  trip: trip,
                  onAdd: (stop) => vm.addJourneyStop(stop),
                );
              },
              icon: const Icon(Icons.add_road_rounded, size: 16),
              label: const Text('Add Stop'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (stops.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
              borderRadius: AppRadius.mdBorder,
              border: Border.all(color: isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle),
            ),
            child: Row(
              children: [
                Icon(Icons.directions_walk_rounded, color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'No stops planned yet. Add upcoming places, waypoints, or stays.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: stops.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final stop = stops[index];
              return SurfaceCard(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Day ${stop.dayNumber}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            stop.locationName,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                            ),
                          ),
                          if (stop.notes != null && stop.notes!.isNotEmpty)
                            Text(
                              stop.notes!,
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    Text(
                      stop.time,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 16, color: Colors.grey),
                      onPressed: () {
                        HapticHelper.light();
                        vm.deleteJourneyStop(stop.id);
                      },
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildCategoriesBreakdownTab(Trip trip, List<Expense> expenses, bool isDark) {
    int totalTripSpent = 0;
    final Map<String, int> catAmounts = {};
    final Map<String, int> catCounts = {};

    for (final exp in expenses) {
      if (exp.isDeleted) continue;
      totalTripSpent += exp.amountInPaise;
      final catKey = exp.category.name;
      catAmounts[catKey] = (catAmounts[catKey] ?? 0) + exp.amountInPaise;
      catCounts[catKey] = (catCounts[catKey] ?? 0) + 1;
    }

    if (catAmounts.isEmpty) {
      return EmptyStateView(
        emoji: '📊',
        title: 'No category data yet',
        subtitle: 'Add expenses to see a breakdown of spending by category.',
      );
    }

    final sortedCategories = catAmounts.keys.toList()
      ..sort((a, b) => (catAmounts[b] ?? 0).compareTo(catAmounts[a] ?? 0));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Category Spending Breakdown', style: AppTypography.titleSmall(isDark: isDark)),
        const SizedBox(height: AppSpacing.sm),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: sortedCategories.length,
          separatorBuilder: (ctx, i) => const SizedBox(height: 8),
          itemBuilder: (ctx, i) {
            final catName = sortedCategories[i];
            final amount = catAmounts[catName] ?? 0;
            final count = catCounts[catName] ?? 0;
            final percentage = totalTripSpent > 0 ? (amount / totalTripSpent) : 0.0;
            final percentInt = (percentage * 100).round();

            return SurfaceCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        catName.toUpperCase(),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                        ),
                      ),
                      CurrencyDisplay(
                        amountInPaise: amount,
                        size: CurrencyDisplaySize.medium,
                        currencyCode: trip.currencyCode,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '$count ${count == 1 ? "expense" : "expenses"}',
                        style: AppTypography.bodySmall(isDark: isDark),
                      ),
                      Text(
                        '$percentInt% of trip',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: percentage,
                      minHeight: 6,
                      backgroundColor: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  String _getCategoryLabel(String? value, AppLocalizations l10n) {
    switch (value) {
      case 'food': return l10n.tripDetailCatFood;
      case 'transport': return l10n.tripDetailCatTransport;
      case 'stay': return l10n.tripDetailCatStay;
      case 'fuel': return l10n.tripDetailCatFuel;
      case 'activity': return l10n.tripDetailCatActivity;
      case 'shopping': return l10n.tripDetailCatShopping;
      case 'general': return l10n.tripDetailCatOther;
      default: return l10n.tripDetailCatAll;
    }
  }

  Widget _buildExpensesTab(TripDetailViewModel vm, Trip trip, bool isDark, String currentUserId, AppLocalizations l10n) {
    if (vm.expenses.isEmpty) {
      return EmptyStateView(
        emoji: '🧾',
        title: l10n.tripDetailNoExpenses,
        subtitle: l10n.tripDetailNoExpensesSub,
      );
    }

    final filtered = ExpenseRepository.sortExpensesNewestFirst(vm.filteredExpenses);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Search Input Field
        Container(
          height: 42,
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
            borderRadius: AppRadius.mdBorder,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(
                Icons.search_rounded,
                size: 18,
                color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: vm.setSearchQuery,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                  ),
                  decoration: KithInputDecoration.borderless(
                    hintText: l10n.tripDetailSearchExpenses,
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                    ),
                  ),
                ),
              ),
              if (vm.searchQuery.isNotEmpty)
                GestureDetector(
                  onTap: () {
                    _searchController.clear();
                    vm.setSearchQuery('');
                  },
                  child: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                  ),
                ),
            ],
          ),
        ),

        const SizedBox(height: AppSpacing.sm),

        // Horizontal Category Filter Pills
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _categories.length,
            separatorBuilder: (context, index) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              final cat = _categories[index];
              final isSelected = vm.selectedCategory == cat['value'];
              return GestureDetector(
                onTap: () {
                  HapticHelper.selection();
                  vm.setSelectedCategory(cat['value']);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary)
                        : (isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle),
                    borderRadius: AppRadius.fullBorder,
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    children: [
                      Text(cat['emoji']!, style: const TextStyle(fontSize: 12)),
                      const SizedBox(width: 4),
                      Text(
                        _getCategoryLabel(cat['value'], l10n),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: isSelected
                              ? (isDark ? Colors.black : Colors.white)
                              : (isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),

        const SizedBox(height: AppSpacing.md),

        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24.0),
            child: Center(
              child: Column(
                children: [
                  const Text('🔍', style: TextStyle(fontSize: 32)),
                  const SizedBox(height: 8),
                  Text(
                    'No expenses match your filter',
                    style: AppTypography.titleSmall(isDark: isDark),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: () {
                      _searchController.clear();
                      vm.clearFilters();
                    },
                    child: const Text('Clear All Filters'),
                  ),
                ],
              ),
            ),
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: filtered.length,
            separatorBuilder: (context, index) => const SizedBox(height: AppSpacing.sm),
            itemBuilder: (context, index) {
              final expense = filtered[index];
              TripMember? payer = trip.members
                  .where((m) =>
                      m.id == expense.paidById ||
                      m.userId == expense.paidById ||
                      (m.mergedIntoMemberId != null && m.mergedIntoMemberId == expense.paidById))
                  .firstOrNull;

              if (payer == null && expense.paidByMap != null && expense.paidByMap!.isNotEmpty) {
                for (final pId in expense.paidByMap!.keys) {
                  final cand = trip.members
                      .where((m) =>
                          m.id == pId ||
                          m.userId == pId ||
                          (m.mergedIntoMemberId != null && m.mergedIntoMemberId == pId))
                      .firstOrNull;
                  if (cand != null) {
                    payer = cand;
                    break;
                  }
                }
              }

              if (payer == null && expense.paidById == trip.creatorId) {
                payer = trip.members.where((m) => m.isCreator || m.userId == trip.creatorId).firstOrNull;
              }

              final isPayerCurrentUser = payer?.userId == currentUserId ||
                  payer?.id == currentUserId ||
                  expense.paidById == currentUserId;

              // User's share of this expense
              final userMember = trip.members.where((m) => m.userId == currentUserId || m.id == currentUserId).firstOrNull;
              final userMemberIds = <String>{currentUserId};
              if (userMember != null) {
                userMemberIds.add(userMember.id);
                if (userMember.userId.isNotEmpty) userMemberIds.add(userMember.userId);
                if (userMember.mergedIntoMemberId != null && userMember.mergedIntoMemberId!.isNotEmpty) {
                  userMemberIds.add(userMember.mergedIntoMemberId!);
                }
              }
              for (final m in trip.members) {
                if (m.mergedIntoMemberId != null && userMemberIds.contains(m.mergedIntoMemberId)) {
                  userMemberIds.add(m.id);
                  if (m.userId.isNotEmpty) userMemberIds.add(m.userId);
                }
              }
              final userSplit = expense.splits.where((s) => userMemberIds.contains(s.memberId)).firstOrNull;

              final spendingPayerSummary = formatPayerSummary(
                expense,
                trip.members,
                currentUserId,
                currencyCode: trip.currencyCode,
                selfLabel: l10n.tripDetailYou,
              );

              return SurfaceCard(
                onTap: () => _showExpenseDetailSheet(expense, trip, currentUserId),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Category Emoji & Icon
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
                        borderRadius: AppRadius.mdBorder,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        expense.category.emoji,
                        style: const TextStyle(fontSize: 22),
                      ),
                    ),
                    const SizedBox(width: 14),

                    // Title & Payer Details
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            expense.title,
                            style: AppTypography.titleSmall(isDark: isDark),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$spendingPayerSummary • ${DateFormatter.formatRelative(expense.createdAt)}',
                            style: AppTypography.bodySmall(isDark: isDark),
                          ),
                          if (expense.splits.length < trip.members.length) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Split between ${expense.splits.length} people',
                              style: TextStyle(
                                fontSize: 11,
                                color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                              ),
                            ),
                          ],
                          if (PartialLedgerPill.shouldShow(expense)) ...[
                            const SizedBox(height: 4),
                            Text(
                              expense.remainingAmountInPaise > 0
                                  ? '${CurrencyFormatter.formatPaise(expense.paidAmountInPaise, currencyCode: trip.currencyCode)} paid • ${CurrencyFormatter.formatPaise(expense.remainingAmountInPaise, currencyCode: trip.currencyCode)} still left'
                                  : 'Paid in full ✓',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: expense.remainingAmountInPaise > 0
                                    ? const Color(0xFFD97706)
                                    : const Color(0xFF16A34A),
                              ),
                            ),
                            const SizedBox(height: 4),
                            PartialLedgerPill(
                              expense: expense,
                              currencyCode: trip.currencyCode,
                              onTap: () => PartialPaymentLedgerSheet.show(
                                context,
                                expense: expense,
                                trip: trip,
                                currentUserId: currentUserId,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                    // Amount & User Share
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        CurrencyDisplay(
                          amountInPaise: expense.amountInPaise,
                          size: CurrencyDisplaySize.medium,
                          currencyCode: trip.currencyCode,
                        ),
                        const SizedBox(height: 2),
                        if (userSplit != null)
                          Text(
                            isPayerCurrentUser
                                ? 'you lent ${CurrencyFormatter.formatPaise(expense.amountInPaise - userSplit.amountInPaise, currencyCode: trip.currencyCode)}'
                                : '${l10n.tripDetailYourShare} ${CurrencyFormatter.formatPaise(userSplit.amountInPaise, currencyCode: trip.currencyCode)}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isPayerCurrentUser
                                  ? (isDark ? AppColors.positiveGreenDark : AppColors.positiveGreenLight)
                                  : (isDark ? AppColors.negativeRedDark : AppColors.negativeRedLight),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        else
                          Text(
                            'not involved',
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildBalancesAndPeopleTab(
    Trip trip,
    BalanceSummary balanceSummary,
    List<Expense> expenses,
    bool isDark,
    String currentUserId,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Member Total Spending (Individual Consumption) Section
        _buildMemberSpendingSection(trip, expenses, isDark, currentUserId),

        const SizedBox(height: AppSpacing.lg),

        // 2. Personal Balances Section (Pairwise "What you owe / What they owe you")
        _buildPersonalBalancesSection(trip, balanceSummary, isDark, currentUserId),

        const SizedBox(height: AppSpacing.lg),

        Text(
          'All Member Net Balances',
          style: AppTypography.titleSmall(isDark: isDark),
        ),
        const SizedBox(height: AppSpacing.sm),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: trip.members.where((m) => !m.isMerged).length,
          separatorBuilder: (context, index) => const SizedBox(height: AppSpacing.sm),
          itemBuilder: (context, index) {
            final activeMembers = trip.members.where((m) => !m.isMerged).toList();
            final member = activeMembers[index];
            final net = balanceSummary.memberNetBalances[member.id] ?? 0;
            final isSelf = member.userId == currentUserId;

            return SurfaceCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              onTap: isSelf ? null : () => _showMemberOptions(context, member, trip),
              child: Row(
                children: [
                  MemberAvatar(
                    name: member.displayName,
                    isCreator: member.isCreator,
                    size: 40,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                isSelf ? '${member.displayName} (You)' : member.displayName,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (member.isCreator) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary).withValues(alpha: 0.15),
                                  borderRadius: AppRadius.smBorder,
                                ),
                                child: Text(
                                  'CREATOR',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                    color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          net > 0
                              ? 'Gets back ${CurrencyFormatter.formatPaise(net, currencyCode: trip.currencyCode)}'
                              : (net < 0
                                  ? 'Owes ${CurrencyFormatter.formatPaise(net.abs(), currencyCode: trip.currencyCode)}'
                                  : 'Settled up'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: net > 0
                                ? (isDark ? AppColors.positiveGreenDark : AppColors.positiveGreenLight)
                                : (net < 0
                                    ? (isDark ? AppColors.negativeRedDark : AppColors.negativeRedLight)
                                    : (isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  CurrencyDisplay(
                    amountInPaise: net.abs(),
                    size: CurrencyDisplaySize.medium,
                    colorMode: net > 0
                        ? CurrencyColorMode.positive
                        : (net < 0 ? CurrencyColorMode.negative : CurrencyColorMode.neutral),
                    currencyCode: trip.currencyCode,
                  ),
                ],
              ),
            );
          },
        ),

        const SizedBox(height: AppSpacing.lg),

        // Settle Up Button
        if (balanceSummary.defaultSettlements.isNotEmpty)
          AppButton(
            text: 'View Settlements (${balanceSummary.defaultSettlements.length})',
            icon: Icons.payments_outlined,
            isFullWidth: true,
            onPressed: _showSettlementSheet,
          ),
      ],
    );
  }

  void _showMemberOptions(BuildContext context, TripMember member, Trip trip) {
    HapticHelper.light();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurfaceCard : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    MemberAvatar(name: member.displayName, avatarUrl: member.avatarUrl, size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            member.displayName,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                            ),
                          ),
                          Text(
                            'Member in ${trip.name}',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.chat_bubble_outline_rounded, color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary, size: 20),
                  ),
                  title: const Text('View Person Ledger & Chat', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('See all lends, borrows & splits with ${member.displayName}', style: const TextStyle(fontSize: 12)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  onTap: () {
                    Navigator.pop(ctx);
                    context.push('/person-ledger?name=${Uri.encodeComponent(member.displayName)}&userId=${member.userId}');
                  },
                ),
                const SizedBox(height: 8),
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.blueAccent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.receipt_long_rounded, color: Colors.blueAccent, size: 20),
                  ),
                  title: Text('Add Expense with ${member.displayName}', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Pre-selects 1-on-1 split on this trip', style: TextStyle(fontSize: 12)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  onTap: () {
                    Navigator.pop(ctx);
                    context.push('/trip/${trip.id}/add-expense?memberId=${member.id}&person=${Uri.encodeComponent(member.displayName)}');
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMemberSpendingSection(
    Trip trip,
    List<Expense> expenses,
    bool isDark,
    String currentUserId,
  ) {
    int totalTripSpent = 0;
    for (final exp in expenses) {
      if (!exp.isDeleted) {
        totalTripSpent += exp.amountInPaise;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.pie_chart_outline_rounded, size: 18, color: AppColors.emeraldPrimary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Member Total Spending',
                    style: AppTypography.titleSmall(isDark: isDark),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'What each person consumed in "${trip.name}" (Tap for breakdown)',
              style: AppTypography.bodySmall(isDark: isDark),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: trip.members.where((m) => !m.isMerged).length,
          separatorBuilder: (context, index) => const SizedBox(height: AppSpacing.sm),
          itemBuilder: (context, index) {
            final activeMembers = trip.members.where((m) => !m.isMerged).toList();
            final member = activeMembers[index];
            final isSelf = member.userId == currentUserId;

            // Calculate member's total consumed share from non-deleted expenses
            int memberSpentPaise = 0;
            int expenseCount = 0;
            for (final exp in expenses) {
              if (exp.isDeleted) continue;
              final split = exp.splits.where((s) => s.memberId == member.id).firstOrNull;
              if (split != null && split.amountInPaise > 0) {
                memberSpentPaise += split.amountInPaise;
                expenseCount++;
              }
            }

            final percentage = totalTripSpent > 0
                ? ((memberSpentPaise / totalTripSpent) * 100).round()
                : 0;

            return SurfaceCard(
              onTap: () {
                MemberSpendBreakdownSheet.show(
                  context,
                  trip: trip,
                  member: member,
                  expenses: expenses,
                  currentUserId: currentUserId,
                );
              },
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  MemberAvatar(
                    name: member.displayName,
                    isCreator: member.isCreator,
                    size: 40,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                isSelf ? '${member.displayName} (You)' : member.displayName,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (member.isCreator) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary).withValues(alpha: 0.15),
                                  borderRadius: AppRadius.smBorder,
                                ),
                                child: Text(
                                  'CREATOR',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                                  ),
                                ),
                              ),
                            ] else if (member.isVirtual) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: Colors.amber.withValues(alpha: 0.15),
                                  borderRadius: AppRadius.smBorder,
                                ),
                                child: Text(
                                  'VIRTUAL',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.amber.shade700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$expenseCount ${expenseCount == 1 ? 'expense' : 'expenses'} ($percentage% of trip)',
                          style: AppTypography.bodySmall(isDark: isDark),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CurrencyDisplay(
                        amountInPaise: memberSpentPaise,
                        size: CurrencyDisplaySize.medium,
                        currencyCode: trip.currencyCode,
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.emeraldPrimary),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildPersonalBalancesSection(
    Trip trip,
    BalanceSummary balanceSummary,
    bool isDark,
    String currentUserId,
  ) {
    final otherMembers = trip.members.where((m) => !m.isMerged && m.userId != currentUserId).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.person_pin_rounded, size: 18, color: AppColors.emeraldPrimary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Your Personal Balances',
                style: AppTypography.titleSmall(isDark: isDark),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Exact breakdown of what you owe to and receive from each person',
          style: AppTypography.bodySmall(isDark: isDark),
        ),
        const SizedBox(height: AppSpacing.sm),
        if (otherMembers.isEmpty)
          SurfaceCard(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(Icons.people_outline_rounded, color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'No other members yet. Invite friends to start splitting!',
                    style: TextStyle(fontSize: 13, color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted),
                  ),
                ),
              ],
            ),
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: otherMembers.length,
            separatorBuilder: (context, index) => const SizedBox(height: AppSpacing.sm),
            itemBuilder: (context, index) {
              final member = otherMembers[index];

              // What you owe this member
              final oweTransfer = balanceSummary.debtsToPay.where((d) => d.toMemberId == member.id).firstOrNull;
              final youOwePaise = oweTransfer?.amountInPaise ?? 0;

              // What this member owes you
              final receiveTransfer = balanceSummary.debtsToReceive.where((d) => d.fromMemberId == member.id).firstOrNull;
              final theyOwePaise = receiveTransfer?.amountInPaise ?? 0;

              final bool youOwe = youOwePaise > 0;
              final bool theyOwe = theyOwePaise > 0;

              final Color cardHighlightColor = youOwe
                  ? (isDark ? AppColors.negativeRedDark : AppColors.negativeRedLight)
                  : (theyOwe
                      ? (isDark ? AppColors.positiveGreenDark : AppColors.positiveGreenLight)
                      : (isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted));

              return SurfaceCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    MemberAvatar(
                      name: member.displayName,
                      isCreator: member.isCreator,
                      size: 38,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  member.displayName,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                    color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (member.isVirtual) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: Colors.amber.withValues(alpha: 0.15),
                                    borderRadius: AppRadius.smBorder,
                                  ),
                                  child: Text(
                                    'VIRTUAL',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.amber.shade700,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Icon(
                                youOwe
                                    ? Icons.arrow_upward_rounded
                                    : (theyOwe ? Icons.arrow_downward_rounded : Icons.check_circle_outline_rounded),
                                size: 14,
                                color: cardHighlightColor,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  youOwe
                                      ? 'You owe ${CurrencyFormatter.formatPaise(youOwePaise, currencyCode: trip.currencyCode)}'
                                      : (theyOwe
                                          ? 'Owes you ${CurrencyFormatter.formatPaise(theyOwePaise, currencyCode: trip.currencyCode)}'
                                          : 'Settled up'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: cardHighlightColor,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (youOwe)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: (isDark ? AppColors.negativeRedDark : AppColors.negativeRedLight).withValues(alpha: 0.15),
                          borderRadius: AppRadius.smBorder,
                        ),
                        child: Text(
                          CurrencyFormatter.formatPaise(youOwePaise, currencyCode: trip.currencyCode),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: isDark ? AppColors.negativeRedDark : AppColors.negativeRedLight,
                          ),
                        ),
                      )
                    else if (theyOwe)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: (isDark ? AppColors.positiveGreenDark : AppColors.positiveGreenLight).withValues(alpha: 0.15),
                          borderRadius: AppRadius.smBorder,
                        ),
                        child: Text(
                          CurrencyFormatter.formatPaise(theyOwePaise, currencyCode: trip.currencyCode),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: isDark ? AppColors.positiveGreenDark : AppColors.positiveGreenLight,
                          ),
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
                          borderRadius: AppRadius.smBorder,
                        ),
                        child: Text(
                          '₹0',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                          ),
                        ),
                      ),
                  ],
                ),
        );
      },
    ),
      ],
    );
  }

  Widget _buildDeepLinkLoadingBanner(bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: (isDark ? const Color(0xFF0F172A) : Colors.white).withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
        border: Border.all(
          color: (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary).withValues(alpha: 0.35),
          width: 1.4,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const KithSkeletonLoader(
            width: 16,
            height: 16,
            borderRadius: BorderRadius.all(Radius.circular(999)),
          ),
          const SizedBox(width: 10),
          Text(
            _deepLinkStatus.isNotEmpty ? _deepLinkStatus : 'Loading Details...',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../router/app_router.dart';

import '../../../core/design_system/kith_motion.dart';
import '../../../core/design_system/kith_responsive.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/app_button.dart';
import '../../../data/services/ble_discovery_service.dart';
import '../../../data/services/local_storage_service.dart';
import '../../../data/services/p2p_sync_service.dart';
import '../../../data/services/sync_service.dart';
import '../../../data/sync/ble_gatt_sync_layer.dart';
import '../../../data/sync/cascade_offline_sync_orchestrator.dart';
import '../../../data/sync/nearby_lan_auto_layer.dart';
import '../../../data/sync/trip_sync_security_guard.dart';
import '../../../core/services/connectivity_service.dart';
import '../trip/widgets/offline_qr_sync_sheet.dart';

/// Offline Synchronization Sheet offering clear dual offline sync paths:
/// 1. Card A — Instant QR Sync (`Scan or Show QR`, Device A <-> Device B)
/// 2. Card B — Step-by-Step Hotspot & Nearby Sync (3-step guided checklist)
class OfflineSynchronizationSheet extends StatefulWidget {
  final String? tripId;

  const OfflineSynchronizationSheet({super.key, this.tripId});

  static Future<void> show(BuildContext context, {String? tripId}) {
    HapticHelper.light();
    return showKithModalBottomSheet<void>(
      context: context,
      builder: (_) => OfflineSynchronizationSheet(tripId: tripId),
    );
  }

  @override
  State<OfflineSynchronizationSheet> createState() =>
      _OfflineSynchronizationSheetState();
}

class _OfflineSynchronizationSheetState
    extends State<OfflineSynchronizationSheet> {
  static const Color _bgLight = Color(0xFFF8FAFC);
  static const Color _inkLight = Color(0xFF0F172A);
  static const Color _tealPrimary = Color(0xFF0D9488);
  static const Color _emeraldVerified = Color(0xFF16A34A);

  StreamSubscription<P2PStatus>? _p2pStatusSub;
  StreamSubscription<SyncStatus>? _syncStatusSub;

  String? _activeProgressMessage;
  String? _lastError;
  bool _showPendingChanges = false;
  bool _showHotspotInstructions = false;
  bool _isRetryingIssues = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final syncService = _tryRead<SyncService>(context);
      final p2pService = _tryRead<P2PSyncService>(context);

      if (syncService != null) {
        _syncStatusSub = syncService.statusStream.listen((_) {
          if (mounted) setState(() {});
        });
        final isOnline =
            syncService.currentStatus != SyncStatus.offline &&
            syncService.currentStatus != SyncStatus.reconnecting;
        if (isOnline && syncService.quarantinedCount > 0) {
          unawaited(_triggerSelfHealingRetry(syncService));
        }
      }
      if (p2pService != null) {
        _p2pStatusSub = p2pService.statusStream.listen((_) {
          if (mounted) setState(() {});
        });
      }
    });
  }

  Future<void> _triggerSelfHealingRetry(SyncService syncService) async {
    if (_isRetryingIssues || !mounted) return;
    setState(() {
      _isRetryingIssues = true;
      _lastError = null;
      _activeProgressMessage = 'Retrying failed changes with cloud...';
    });
    try {
      await syncService.flushOutbox(force: true, retryQuarantined: true);
    } catch (e) {
      if (mounted) {
        _lastError = e.toString();
      }
    } finally {
      if (mounted) {
        setState(() {
          _isRetryingIssues = false;
          _activeProgressMessage = null;
        });
      }
    }
  }

  @override
  void dispose() {
    _syncStatusSub?.cancel();
    _p2pStatusSub?.cancel();
    super.dispose();
  }

  static T? _tryRead<T>(BuildContext context) {
    try {
      return context.read<T?>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  static T? _tryWatch<T>(BuildContext context) {
    try {
      return context.watch<T?>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  String? _resolveActiveTripId({
    required SyncService? syncService,
    required LocalStorageService? storage,
    required List<SyncMutation> pendingMutations,
  }) {
    if (widget.tripId != null && widget.tripId!.trim().isNotEmpty) {
      return widget.tripId!.trim();
    }
    for (final m in pendingMutations) {
      final tId = (m.tripId ?? m.payload['tripId'] ?? '').toString().trim();
      if (tId.isNotEmpty) return tId;
    }
    final trips = storage?.getSavedTrips() ?? const [];
    if (trips.isNotEmpty) {
      final firstId = trips.first['id']?.toString().trim();
      if (firstId != null && firstId.isNotEmpty) return firstId;
    }
    return null;
  }

  Future<void> _launchQrSync(
    BuildContext context, {
    required String? resolvedTripId,
    required SyncService? syncService,
    required LocalStorageService? storage,
  }) async {
    HapticHelper.selection();
    if (resolvedTripId == null || resolvedTripId.isEmpty) {
      setState(() {
        _lastError = 'Open a trip first to exchange Mutual QR offline records.';
      });
      return;
    }

    CascadeOfflineSyncOrchestrator? orchestrator =
        _tryRead<CascadeOfflineSyncOrchestrator>(context);
    CascadeOfflineSyncOrchestrator? ephemeralOrchestrator;

    if (orchestrator == null && syncService != null && storage != null) {
      final ble = BleDiscoveryService();
      final p2p = P2PSyncService(storage, syncService, bleService: ble);
      final conn = ConnectivityService(
        overrideOnlineForTesting: false,
        enableNativeNetworkEvents: false,
      );
      ephemeralOrchestrator = CascadeOfflineSyncOrchestrator(
        bleLayer: BleGattSyncLayer(
          bleService: ble,
          syncService: syncService,
          storage: storage,
        ),
        lanLayer: NearbyLanAutoLayer(
          p2pService: p2p,
          syncService: syncService,
          storage: storage,
        ),
        syncService: syncService,
        connectivity: conn,
        storage: storage,
      );
      orchestrator = ephemeralOrchestrator;
    }

    if (orchestrator == null) {
      setState(() {
        _lastError = 'Offline sync orchestrator is not initialized yet.';
      });
      return;
    }

    orchestrator.triggerQrSync();
    await OfflineQrSyncSheet.show(
      context,
      tripId: resolvedTripId,
      orchestrator: orchestrator,
    );
    ephemeralOrchestrator?.dispose();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final syncService = _tryWatch<SyncService>(context);
    final p2pService = _tryWatch<P2PSyncService>(context);
    final storage = _tryWatch<LocalStorageService>(context);

    final pendingMutations = widget.tripId != null
        ? (syncService?.getPendingMutationsForTrip(widget.tripId!) ?? [])
        : (syncService?.getPendingMutations(includeQuarantined: false) ?? []);
    final pendingCount = pendingMutations.length;
    final quarantinedCount = syncService?.quarantinedCount ?? 0;
    final syncStatus = syncService?.currentStatus ?? SyncStatus.offline;
    final nearbyPeers = p2pService?.activePeers ?? [];
    final nearbyCount = nearbyPeers.length;

    final isCloudOnline =
        syncStatus != SyncStatus.offline &&
        syncStatus != SyncStatus.reconnecting;
    final isP2PAvailable = nearbyCount > 0;
    final resolvedTripId = _resolveActiveTripId(
      syncService: syncService,
      storage: storage,
      pendingMutations: pendingMutations,
    );
    final String? ledgerFingerprint =
        (resolvedTripId != null && storage != null)
        ? TripSyncSecurityGuard.computeTripLedgerSnapshot(
            storage: storage,
            tripId: resolvedTripId,
          ).fingerprint
        : null;

    final sheetBg = isDark ? AppColors.darkSurfaceCard : _bgLight;
    final cardBg = isDark ? AppColors.darkSurfaceSubtle : Colors.white;
    final borderColor = isDark
        ? AppColors.darkBorderSubtle
        : const Color(0xFFE2E8F0);
    final inkPrimary = isDark ? AppColors.darkTextPrimary : _inkLight;
    final inkSecondary = isDark
        ? AppColors.darkTextSecondary
        : const Color(0xFF475569);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
      ),
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: AppRadius.topSheetBorder,
        border: Border(top: BorderSide(color: borderColor)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.20),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 12, bottom: 8),
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: borderColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            // ── Header ───────────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: _tealPrimary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: const Icon(
                      Icons.sync_rounded,
                      color: _tealPrimary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Offline Synchronization',
                          style: AppTypography.titleMedium(isDark: isDark)
                              .copyWith(
                                fontWeight: FontWeight.w700,
                                color: inkPrimary,
                              ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Keep trip expenses and balances identical without internet.',
                          softWrap: true,
                          style: AppTypography.bodySmall(isDark: isDark)
                              .copyWith(
                                color: inkSecondary,
                                height: 1.35,
                              ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                    color: inkSecondary,
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: borderColor),

            // ── Responsive Body ──────────────────────────────────────────────
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_activeProgressMessage != null)
                      _buildLiveProgressBanner(isDark, cardBg),
                    if (_lastError != null)
                      _buildErrorBanner(isDark),

                    _buildStatusOverviewCard(
                      isDark: isDark,
                      cardBg: cardBg,
                      borderColor: borderColor,
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                      pendingCount: pendingCount,
                      quarantinedCount: quarantinedCount,
                      nearbyCount: nearbyCount,
                      isCloudOnline: isCloudOnline,
                      lastSyncTime: p2pService?.lastSyncTimestamp,
                      ledgerFingerprint: ledgerFingerprint,
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    if (syncService != null &&
                        syncService.isSessionExpired &&
                        syncService.requiresManualAuthRecovery) ...[
                      Container(
                        key: const Key('offline_sync_auth_recovery_card'),
                        margin: const EdgeInsets.only(bottom: AppSpacing.lg),
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF2B2010)
                              : const Color(0xFFFFFBEB),
                          borderRadius: AppRadius.cardBorder,
                          border: Border.all(
                            color: const Color(0xFFD97706).withValues(alpha: 0.35),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              syncService.lastErrorMessage ??
                                  'Your session has expired. Sign in or restore with your Kith ID to synchronize your changes.',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white : const Color(0xFF78350F),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            FilledButton.icon(
                              onPressed: () {
                                final goRouter = GoRouter.maybeOf(context);
                                Navigator.of(context).maybePop();
                                if (goRouter != null) {
                                  goRouter.go('/onboarding');
                                } else {
                                  AppRouter.goSafely('/onboarding');
                                }
                              },
                              icon: const Icon(Icons.vpn_key_rounded, size: 17),
                              label: const Text(
                                'Sign In / Restore with Kith ID',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: _tealPrimary,
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    if (quarantinedCount > 0 && syncService != null) ...[
                      _buildSyncIssuesReviewCard(
                        context,
                        isDark: isDark,
                        cardBg: cardBg,
                        borderColor: borderColor,
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                        syncService: syncService,
                        isCloudOnline: isCloudOnline,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                    ],

                    if (isCloudOnline && pendingCount == 0 && quarantinedCount == 0)
                      _buildAllSyncedBannerCard(
                        isDark: isDark,
                        cardBg: cardBg,
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                      )
                    else ...[
                      Text(
                        'CHOOSE HOW TO SYNC OFFLINE',
                        style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 0.9,
                          fontWeight: FontWeight.w700,
                          color: inkSecondary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),

                      // ── Card A: Instant QR Sync (Primary Quick Action) ────────
                      _buildQrSyncCard(
                        context,
                        isDark: isDark,
                        cardBg: cardBg,
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                        resolvedTripId: resolvedTripId,
                        syncService: syncService,
                        storage: storage,
                      ),
                      const SizedBox(height: AppSpacing.md),

                      // ── Card B: Step-by-Step Hotspot & Nearby Sync ────────────
                      _buildHotspotGuideCard(
                        isDark: isDark,
                        cardBg: cardBg,
                        borderColor: borderColor,
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                        isP2PAvailable: isP2PAvailable,
                        nearbyPeers: nearbyPeers,
                        p2pService: p2pService,
                      ),
                    ],

                    if (pendingCount > 0) ...[
                      const SizedBox(height: AppSpacing.lg),
                      _buildPendingOperationsSection(
                        isDark: isDark,
                        cardBg: cardBg,
                        borderColor: borderColor,
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                        mutations: pendingMutations,
                      ),
                    ],

                    const SizedBox(height: AppSpacing.lg),
                    AppButton(
                      text: 'Close',
                      isFullWidth: true,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveProgressBanner(bool isDark, Color cardBg) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: _tealPrimary.withValues(alpha: isDark ? 0.16 : 0.08),
        borderRadius: AppRadius.mdBorder,
        border: Border.all(color: _tealPrimary.withValues(alpha: 0.30)),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: _tealPrimary,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              _activeProgressMessage!,
              softWrap: true,
              style: AppTypography.bodySmall(isDark: isDark).copyWith(
                fontWeight: FontWeight.w600,
                color: _tealPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(bool isDark) {
    final errColor = isDark
        ? AppColors.negativeRedDark
        : AppColors.negativeRedLight;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: errColor.withValues(alpha: isDark ? 0.16 : 0.09),
        borderRadius: AppRadius.mdBorder,
        border: Border.all(color: errColor.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, color: errColor, size: 18),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              _lastError!,
              softWrap: true,
              style: AppTypography.bodySmall(isDark: isDark).copyWith(
                color: errColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            icon: Icon(Icons.close, size: 16, color: errColor),
            onPressed: () => setState(() => _lastError = null),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusOverviewCard({
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required Color inkPrimary,
    required Color inkSecondary,
    required int pendingCount,
    required int quarantinedCount,
    required int nearbyCount,
    required bool isCloudOnline,
    required DateTime? lastSyncTime,
    required String? ledgerFingerprint,
  }) {
    final statusColor = pendingCount > 0
        ? const Color(0xFFD97706)
        : (quarantinedCount > 0 ? AppColors.negativeRedLight : _emeraldVerified);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isCloudOnline
                          ? Icons.cloud_done_rounded
                          : Icons.cloud_off_rounded,
                      size: 14,
                      color: statusColor,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isCloudOnline ? 'Internet Online' : 'Offline Mode',
                      style: TextStyle(
                        fontSize: 12,
                        color: statusColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (ledgerFingerprint != null)
                Container(
                  key: const Key('offline_sync_sheet_fingerprint_badge'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _emeraldVerified.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    border: Border.all(
                      color: _emeraldVerified.withValues(alpha: 0.30),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.verified_rounded,
                        size: 13,
                        color: _emeraldVerified,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        ledgerFingerprint,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: _emeraldVerified,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          KithSafeTextScale(
            child: Row(
              children: [
                _buildOverviewMetric(
                  label: 'Pending',
                  value: '$pendingCount',
                  color: pendingCount > 0
                      ? const Color(0xFFD97706)
                      : _emeraldVerified,
                  inkSecondary: inkSecondary,
                ),
                Container(width: 1, height: 32, color: borderColor),
                _buildOverviewMetric(
                  label: 'Nearby Peers',
                  value: '$nearbyCount',
                  color: nearbyCount > 0 ? _tealPrimary : inkSecondary,
                  inkSecondary: inkSecondary,
                ),
                Container(width: 1, height: 32, color: borderColor),
                _buildOverviewMetric(
                  label: 'Sync Issues',
                  value: '$quarantinedCount',
                  color: quarantinedCount > 0
                      ? AppColors.negativeRedLight
                      : _emeraldVerified,
                  inkSecondary: inkSecondary,
                  onTap: (quarantinedCount > 0 && isCloudOnline)
                      ? () {
                          final svc = _tryRead<SyncService>(context);
                          if (svc != null) _triggerSelfHealingRetry(svc);
                        }
                      : null,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            lastSyncTime != null
                ? 'Last synced at ${DateFormat('h:mm a').format(lastSyncTime)} • Saved safely in local SQLite.'
                : 'Changes are saved safely in local SQLite and sync automatically.',
            softWrap: true,
            style: TextStyle(
              fontSize: 12,
              color: inkSecondary,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewMetric({
    required String label,
    required String value,
    required Color color,
    required Color inkSecondary,
    VoidCallback? onTap,
  }) {
    final child = Column(
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: inkSecondary,
          ),
        ),
      ],
    );
    return Expanded(
      child: onTap != null
          ? InkWell(
              onTap: onTap,
              borderRadius: AppRadius.smBorder,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: child,
              ),
            )
          : child,
    );
  }

  Widget _buildQrSyncCard(
    BuildContext context, {
    required bool isDark,
    required Color cardBg,
    required Color inkPrimary,
    required Color inkSecondary,
    required String? resolvedTripId,
    required SyncService? syncService,
    required LocalStorageService? storage,
  }) {
    return Container(
      key: const Key('offline_sync_qr_card'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(
          color: _tealPrimary.withValues(alpha: 0.45),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: _tealPrimary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: const Icon(
                  Icons.qr_code_2_rounded,
                  color: _tealPrimary,
                  size: 22,
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Instant QR Sync',
                          style: AppTypography.titleSmall(isDark: isDark)
                              .copyWith(
                                fontWeight: FontWeight.w700,
                                color: inkPrimary,
                              ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _emeraldVerified.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'RECOMMENDED',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: _emeraldVerified,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Instant 2-way mutual offline sync (Device A <-> Device B) without hotspot setup.',
                      softWrap: true,
                      style: AppTypography.bodySmall(isDark: isDark).copyWith(
                        color: inkSecondary,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          ElevatedButton.icon(
            key: const Key('offline_sync_qr_button'),
            onPressed: () => _launchQrSync(
              context,
              resolvedTripId: resolvedTripId,
              syncService: syncService,
              storage: storage,
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: _tealPrimary,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
            label: const Text(
              'Scan or Show QR',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHotspotGuideCard({
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required Color inkPrimary,
    required Color inkSecondary,
    required bool isP2PAvailable,
    required List<NearbyPeer> nearbyPeers,
    required P2PSyncService? p2pService,
  }) {
    return Container(
      key: const Key('offline_sync_hotspot_card'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('offline_sync_hotspot_toggle'),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: () {
              HapticHelper.selection();
              setState(
                () => _showHotspotInstructions = !_showHotspotInstructions,
              );
            },
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _tealPrimary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: const Icon(
                    Icons.wifi_tethering_rounded,
                    color: _tealPrimary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Step-by-Step Hotspot & Nearby Sync',
                        softWrap: true,
                        style: AppTypography.titleSmall(isDark: isDark)
                            .copyWith(
                              fontWeight: FontWeight.w700,
                              color: inkPrimary,
                            ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isP2PAvailable
                            ? '${nearbyPeers.length} trip mate${nearbyPeers.length > 1 ? 's' : ''} discovered nearby on local network.'
                            : 'Tap to see the 3-step Bluetooth & mobile hotspot guide (no internet needed).',
                        softWrap: true,
                        style: AppTypography.bodySmall(isDark: isDark).copyWith(
                          color: inkSecondary,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  _showHotspotInstructions
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  color: inkSecondary,
                ),
              ],
            ),
          ),
          if (isP2PAvailable) ...[
            const SizedBox(height: AppSpacing.sm),
            for (final peer in nearbyPeers)
              Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurfaceCard : _bgLight,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 13,
                      backgroundColor: _tealPrimary.withValues(alpha: 0.15),
                      child: Text(
                        peer.displayName.isNotEmpty
                            ? peer.displayName[0].toUpperCase()
                            : '?',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: _tealPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        peer.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodySmall(isDark: isDark).copyWith(
                          fontWeight: FontWeight.w600,
                          color: inkPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      peer.transport.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: _emeraldVerified,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          AnimatedSize(
            duration: KithMotionDurations.panelExpand,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _showHotspotInstructions
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: AppSpacing.md),
                      Divider(height: 1, color: borderColor),
                      const SizedBox(height: AppSpacing.md),
                      _buildStepTile(
                        stepNumber: '1',
                        title: 'Bluetooth & Location ON',
                        description:
                            'Enable Bluetooth and Location services on both devices for peer discovery.',
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      _buildStepTile(
                        stepNumber: '2',
                        title: 'Connect to Same Mobile Hotspot',
                        description:
                            'Turn on Hotspot on one phone and join with the other — no internet data required.',
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      _buildStepTile(
                        stepNumber: '3',
                        title: 'Keep Kith Open Nearby',
                        description:
                            'Keep both phones awake on the trip screen while verified records reconcile.',
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _SettingsShortcutChip(
                            icon: Icons.bluetooth_rounded,
                            label: 'Bluetooth',
                            onTap: () =>
                                _openSystemSettings('openBluetoothSettings'),
                          ),
                          _SettingsShortcutChip(
                            icon: Icons.location_on_rounded,
                            label: 'Location',
                            onTap: () =>
                                _openSystemSettings('openLocationSettings'),
                          ),
                          _SettingsShortcutChip(
                            icon: Icons.wifi_tethering_rounded,
                            label: 'Hotspot / Wi-Fi',
                            onTap: () =>
                                _openSystemSettings('openWifiSettings'),
                          ),
                          if (p2pService != null)
                            _SettingsShortcutChip(
                              icon: Icons.radar_rounded,
                              label: 'Find Nearby Devices',
                              onTap: () async {
                                HapticHelper.light();
                                setState(() {
                                  _activeProgressMessage =
                                      'Scanning nearby Bluetooth & Hotspot peers...';
                                });
                                await PermissionService.requestNearbyPermissions();
                                p2pService.startDiscoverySession(
                                  timeout: const Duration(seconds: 45),
                                );
                                await Future<void>.delayed(
                                  const Duration(milliseconds: 600),
                                );
                                if (mounted) {
                                  setState(() => _activeProgressMessage = null);
                                }
                              },
                            ),
                        ],
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildStepTile({
    required String stepNumber,
    required String title,
    required String description,
    required Color inkPrimary,
    required Color inkSecondary,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _tealPrimary.withValues(alpha: 0.14),
            shape: BoxShape.circle,
          ),
          child: Text(
            stepNumber,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: _tealPrimary,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Step $stepNumber: $title',
                softWrap: true,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: inkPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                description,
                softWrap: true,
                style: TextStyle(
                  fontSize: 12,
                  color: inkSecondary,
                  height: 1.38,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPendingOperationsSection({
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required Color inkPrimary,
    required Color inkSecondary,
    required List<SyncMutation> mutations,
  }) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () =>
                setState(() => _showPendingChanges = !_showPendingChanges),
            child: Row(
              children: [
                Icon(
                  Icons.history_toggle_off_rounded,
                  size: 18,
                  color: inkSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Pending Changes (${mutations.length})',
                    style: AppTypography.bodySmall(isDark: isDark).copyWith(
                      fontWeight: FontWeight.w700,
                      color: inkPrimary,
                    ),
                  ),
                ),
                Icon(
                  _showPendingChanges ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: inkSecondary,
                ),
              ],
            ),
          ),
          if (_showPendingChanges) ...[
            const SizedBox(height: AppSpacing.sm),
            Divider(height: 1, color: borderColor),
            const SizedBox(height: AppSpacing.xs),
            for (final m in mutations.take(15))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFFD97706),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _formatMutationTitle(m),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: inkPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      DateFormat('h:mm a').format(m.createdAt),
                      style: TextStyle(fontSize: 11, color: inkSecondary),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  String _formatMutationTitle(SyncMutation m) {
    switch (m.type) {
      case MutationType.addExpense:
        return 'Add expense: ${m.payload['title'] ?? 'Expense'}';
      case MutationType.updateExpense:
        return 'Edit expense: ${m.payload['title'] ?? 'Expense'}';
      case MutationType.deleteExpense:
        return 'Delete expense ${m.payload['expenseId'] ?? m.payload['id'] ?? ''}';
      case MutationType.createTrip:
        return 'Create trip: ${m.payload['name'] ?? 'Trip'}';
      case MutationType.joinTrip:
        return 'Join trip';
      case MutationType.addMember:
        return 'Add member: ${m.payload['displayName'] ?? 'Member'}';
      case MutationType.updateTripLifecycle:
        return 'Update trip status';
      case MutationType.recordTripSettlement:
        return 'Record settlement';
      default:
        return m.type.name;
    }
  }

  Widget _buildAllSyncedBannerCard({
    required bool isDark,
    required Color cardBg,
    required Color inkPrimary,
    required Color inkSecondary,
  }) {
    return Container(
      key: const Key('offline_sync_all_synced_card'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: _emeraldVerified.withValues(alpha: isDark ? 0.14 : 0.07),
        borderRadius: AppRadius.cardBorder,
        border: Border.all(
          color: _emeraldVerified.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.check_circle_rounded,
            color: _emeraldVerified,
            size: 24,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'All changes synced with cloud ✓',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Your trips, expenses, and balances are backed up and up to date.',
                  style: TextStyle(
                    fontSize: 12,
                    color: inkSecondary,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSyncIssuesReviewCard(
    BuildContext context, {
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required Color inkPrimary,
    required Color inkSecondary,
    required SyncService syncService,
    required bool isCloudOnline,
  }) {
    final issues = syncService.getQuarantinedMutations();
    return Container(
      key: const Key('offline_sync_issues_review_card'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(
          color: AppColors.negativeRedLight.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.sync_problem_rounded,
                color: AppColors.negativeRedLight,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${issues.length} change${issues.length == 1 ? '' : 's'} need attention',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final item in issues.take(10))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.04)
                      : const Color(0xFFF8FAFC),
                  borderRadius: AppRadius.smBorder,
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _formatMutationTitle(item),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.lastError?.trim().isNotEmpty == true
                          ? item.lastError!
                          : 'Waiting for cloud connection to retry.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: inkSecondary,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  text: _isRetryingIssues ? 'Retrying...' : 'Retry Now',
                  isLoading: _isRetryingIssues,
                  onPressed: isCloudOnline && !_isRetryingIssues
                      ? () => _triggerSelfHealingRetry(syncService)
                      : null,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: OutlinedButton(
                  onPressed: _isRetryingIssues
                      ? null
                      : () async {
                          await syncService.clearQuarantinedMutations();
                          if (mounted) setState(() {});
                        },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.negativeRedLight,
                    side: BorderSide(
                      color: AppColors.negativeRedLight.withValues(alpha: 0.4),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text(
                    'Discard Stale',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _openSystemSettings(String method) {
    HapticHelper.selection();
    const channel = MethodChannel('kith/settings');
    channel.invokeMethod(method).catchError((_) {});
  }
}

class _SettingsShortcutChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SettingsShortcutChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: Icon(icon, size: 15, color: const Color(0xFF0D9488)),
      label: Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Color(0xFF0D9488),
        ),
      ),
      backgroundColor: const Color(0xFF0D9488).withValues(alpha: 0.08),
      side: BorderSide(
        color: const Color(0xFF0D9488).withValues(alpha: 0.25),
      ),
      onPressed: onTap,
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/services/connectivity_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/kith_components.dart';
import '../../../../core/widgets/member_avatar.dart';
import '../../../../data/repositories/trip_repository.dart';
import '../../../../data/services/local_storage_service.dart';
import '../../../../data/services/sync_service.dart';
import '../../../../data/sync/mutual_qr_reconciliation_service.dart';
import '../../../../data/sync/trip_sync_security_guard.dart';
import '../../../../domain/models/trip.dart';
import '../../../../domain/models/trip_member.dart';
import '../../../../domain/models/trip_sync_status.dart';
import '../../../viewmodels/auth_viewmodel.dart';
import '../../../viewmodels/home_viewmodel.dart';
import '../../../viewmodels/trip_detail_viewmodel.dart';
import 'offline_qr_sync_sheet.dart';

enum _CompletionSheetMode {
  checklist,
  offlineSweep,
  masterQr,
  waitingForSync,
}

/// Smart Hybrid Trip Completion Sheet.
///
/// Supports:
/// - Per-member sync status checklist (`Synced ✓` vs `Unverified / Offline`)
///   with each member's latest `LEDGER-XXXXXX` fingerprint.
/// - 1-tap **"Complete Trip Now"** when all non-skipped members are synced.
/// - **Offline Host Sweep ("Scan Friends' QRs to Merge")** with `[Scan QR]` /
///   `[Skip Member]` per unverified member, followed by a **Final Master QR**.
/// - **Online Push + WebSocket ("Notify Friends & Wait for Sync")** with
///   live `Mark Synced / Skip` and `End Trip Now` controls.
/// - **"End Trip Now (Force Complete)"** with confirmation dialog.
class TripCompletionSheet extends StatefulWidget {
  final String tripId;
  final VoidCallback? onTripCompleted;
  final MutualQrScannerBuilder? scannerBuilder;
  final MutualQrReconciliationService? mutualQrService;
  final TripSyncStatus? initialSyncStatus;

  const TripCompletionSheet({
    super.key,
    required this.tripId,
    this.onTripCompleted,
    this.scannerBuilder,
    this.mutualQrService,
    this.initialSyncStatus,
  });

  static Future<bool?> show(
    BuildContext context, {
    required String tripId,
    VoidCallback? onTripCompleted,
    MutualQrScannerBuilder? scannerBuilder,
    MutualQrReconciliationService? mutualQrService,
    TripSyncStatus? initialSyncStatus,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor:
          isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.topSheetBorder),
      builder: (_) => TripCompletionSheet(
        tripId: tripId,
        onTripCompleted: onTripCompleted,
        scannerBuilder: scannerBuilder,
        mutualQrService: mutualQrService,
        initialSyncStatus: initialSyncStatus,
      ),
    );
  }

  @override
  State<TripCompletionSheet> createState() => _TripCompletionSheetState();
}

class _TripCompletionSheetState extends State<TripCompletionSheet> {
  _CompletionSheetMode _mode = _CompletionSheetMode.checklist;
  bool _isLoading = true;
  bool _isCompleting = false;
  bool _isNotifying = false;
  bool _isScanningActive = false;
  String? _errorMessage;
  String? _sweepFeedback;

  Trip? _trip;
  TripSyncStatus? _syncStatus;
  String _localFingerprint = 'LEDGER-000000';
  MutualQrPayload? _masterQrPayload;
  MobileScannerController? _scannerController;

  final Set<String> _syncedMemberIds = <String>{};
  final Set<String> _skippedMemberIds = <String>{};
  final Map<String, String> _memberFingerprints = <String, String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadReadiness());
  }

  @override
  void dispose() {
    _scannerController?.dispose();
    super.dispose();
  }

  MutualQrReconciliationService? _resolveQrService(BuildContext context) {
    if (widget.mutualQrService != null) return widget.mutualQrService;
    final storage = Provider.of<LocalStorageService?>(context, listen: false);
    final syncService = Provider.of<SyncService?>(context, listen: false);
    if (storage == null || syncService == null) return null;
    return MutualQrReconciliationService(
      storage: storage,
      syncService: syncService,
    );
  }

  List<TripMember> get _activeMembers {
    final trip = _trip;
    if (trip == null) return const [];
    return trip.members
        .where((m) => !m.isMerged)
        .toList();
  }

  List<TripMember> get _unverifiedMembers {
    return _activeMembers
        .where(
          (m) =>
              !_syncedMemberIds.contains(m.id) &&
              !_skippedMemberIds.contains(m.id),
        )
        .toList();
  }

  bool get _allResolved => _unverifiedMembers.isEmpty;

  Future<void> _loadReadiness() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final tripRepo = context.read<TripRepository>();
    final authVm = Provider.of<AuthViewModel?>(context, listen: false);
    final storage = Provider.of<LocalStorageService?>(context, listen: false);
    final syncService = Provider.of<SyncService?>(context, listen: false);
    final currentUserId = authVm?.currentUser?.id ?? '';

    Trip? trip = tripRepo.getCachedTrips().where((t) => t.id == widget.tripId).firstOrNull;
    if (storage != null) {
      _localFingerprint = TripSyncSecurityGuard.computeTripLedgerSnapshot(
        storage: storage,
        tripId: widget.tripId,
      ).fingerprint;
    }

    TripSyncStatus? status = widget.initialSyncStatus;
    if (status == null) {
      try {
        if (syncService != null && syncService.hasPendingMutationsForTrip(widget.tripId)) {
          await syncService.flushQueue(tripRepo.apiClient, force: true);
        }
        status = await tripRepo.getTripSyncStatus(widget.tripId);
      } catch (_) {
        // Offline or unreachable — gracefully fall back to local checklist.
      }
    }

    if (!mounted) return;
    _trip = trip;
    _syncStatus = status;

    final nextSynced = <String>{};
    for (final m in _activeMembers) {
      final serverInfo = status?.participants
          .where((p) => p.memberId == m.id)
          .firstOrNull;
      final isOwnerOrSelf =
          m.userId == currentUserId || m.userId == trip?.creatorId;
      final isSynced = isOwnerOrSelf ||
          m.isVirtual ||
          (serverInfo != null && serverInfo.isSynced);
      if (isSynced) {
        nextSynced.add(m.id);
        _memberFingerprints[m.id] = _localFingerprint;
      }
    }

    setState(() {
      _syncedMemberIds
        ..clear()
        ..addAll(nextSynced);
      _isLoading = false;
    });
  }

  Future<void> _handleScanQrPayload(
    String rawQr, {
    TripMember? targetMember,
  }) async {
    final qrService = _resolveQrService(context);
    if (qrService == null) {
      setState(() => _errorMessage = 'QR sync service unavailable.');
      return;
    }
    final authVm = Provider.of<AuthViewModel?>(context, listen: false);
    final storage = Provider.of<LocalStorageService?>(context, listen: false);
    final currentUserId = authVm?.currentUser?.id;

    try {
      final outcome = await qrService.importAndReconcileQrPayload(
        rawQr,
        expectedTripId: widget.tripId,
        currentUserId: currentUserId,
        stageDelay: Duration.zero,
      );

      if (!mounted) return;
      final newFingerprint = outcome.localFingerprint;
      _localFingerprint = newFingerprint;

      final resolvedMember = targetMember ?? _unverifiedMembers.firstOrNull;

      if (resolvedMember != null) {
        _syncedMemberIds.add(resolvedMember.id);
        _memberFingerprints[resolvedMember.id] = newFingerprint;
      }

      if (storage != null) {
        context.read<TripDetailViewModel?>()?.hydrateLocally(
              widget.tripId,
              currentUserId ?? '',
            );
      }

      HapticHelper.success();
      setState(() {
        _isScanningActive = false;
        _errorMessage = null;
        _sweepFeedback =
            'Merged ${outcome.appliedCount} change(s) • $newFingerprint';
        if (_allResolved) {
          _mode = _CompletionSheetMode.masterQr;
          unawaited(_generateMasterQr());
        }
      });
    } on InvalidTripSyncSignatureException catch (e) {
      if (!mounted) return;
      setState(() {
        _isScanningActive = false;
        _errorMessage = 'Security check failed: ${e.message}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isScanningActive = false;
        _errorMessage = 'Could not read QR: $e';
      });
    }
  }

  Future<void> _generateMasterQr() async {
    final qrService = _resolveQrService(context);
    if (qrService == null) return;
    final authVm = Provider.of<AuthViewModel?>(context, listen: false);
    try {
      final payload = await qrService.buildPhase1QrPayload(
        tripId: widget.tripId,
        senderId: authVm?.currentUser?.id,
      );
      if (!mounted) return;
      setState(() {
        _masterQrPayload = payload;
        _localFingerprint = payload.ledgerFingerprint;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Failed to build Master QR: $e');
    }
  }

  void _skipMember(TripMember member) {
    HapticHelper.light();
    setState(() {
      _skippedMemberIds.add(member.id);
      _syncedMemberIds.remove(member.id);
      _isScanningActive = false;
      _sweepFeedback = 'Skipped ${member.displayName}';
      if (_mode == _CompletionSheetMode.offlineSweep && _allResolved) {
        _mode = _CompletionSheetMode.masterQr;
        unawaited(_generateMasterQr());
      }
    });
  }

  void _markMemberSynced(TripMember member) {
    HapticHelper.light();
    setState(() {
      _skippedMemberIds.remove(member.id);
      _syncedMemberIds.add(member.id);
      _memberFingerprints[member.id] = _localFingerprint;
    });
  }

  Future<void> _notifyFriendsAndWait() async {
    setState(() {
      _isNotifying = true;
      _errorMessage = null;
    });

    final tripRepo = context.read<TripRepository>();
    try {
      await tripRepo.requestCompletionSync(
        tripId: widget.tripId,
        unSyncedMemberIds: _unverifiedMembers.map((m) => m.id).toList(),
        skippedMemberIds: _skippedMemberIds.toList(),
      );
      if (!mounted) return;
      HapticHelper.success();
      setState(() {
        _isNotifying = false;
        _mode = _CompletionSheetMode.waitingForSync;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isNotifying = false;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _confirmForceComplete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('End Trip Now?'),
        content: Text(
          _unverifiedMembers.isEmpty
              ? 'All remaining members are accounted for. Close this trip now?'
              : '${_unverifiedMembers.length} member(s) have not synced yet. '
                  'Closing now locks new expenses while keeping Settle Up active.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFD97706),
            ),
            child: const Text('End Trip Now'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _completeTrip(forceComplete: true);
    }
  }

  Future<void> _completeTrip({required bool forceComplete}) async {
    setState(() {
      _isCompleting = true;
      _errorMessage = null;
    });

    final tripRepo = context.read<TripRepository>();
    final connectivity =
        Provider.of<ConnectivityService?>(context, listen: false);
    final isOnline = connectivity?.isOnline ?? true;

    try {
      final completed = await tripRepo.completeTrip(
        tripId: widget.tripId,
        completionMode:
            forceComplete ? 'FORCED_WITH_PENDING_SYNC' : 'NORMAL',
        expectedRevision: _syncStatus?.currentRevision,
        isOwnerOnline: isOnline,
        skippedMemberIds: _skippedMemberIds.toList(),
        forceComplete: forceComplete,
      );

      if (!mounted) return;
      final authVm = Provider.of<AuthViewModel?>(context, listen: false);
      final userId = authVm?.currentUser?.id ?? '';
      Provider.of<TripDetailViewModel?>(context, listen: false)
          ?.hydrateLocally(completed.id, userId);
      if (userId.isNotEmpty) {
        Provider.of<HomeViewModel?>(context, listen: false)
            ?.updateTripInPlace(completed, userId);
      }

      HapticHelper.success();
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
      widget.onTripCompleted?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isCompleting = false;
        _errorMessage = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.2)
                        : const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _buildHeader(isDark),
              const SizedBox(height: 14),
              if (_errorMessage != null) ...[
                _buildBanner(
                  _errorMessage!,
                  color: const Color(0xFFDC2626),
                  icon: Icons.error_outline_rounded,
                  isDark: isDark,
                ),
                const SizedBox(height: 12),
              ],
              if (_sweepFeedback != null) ...[
                _buildBanner(
                  _sweepFeedback!,
                  color: const Color(0xFF0D9488),
                  icon: Icons.verified_rounded,
                  isDark: isDark,
                ),
                const SizedBox(height: 12),
              ],
              if (_isLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_mode == _CompletionSheetMode.offlineSweep)
                _buildOfflineSweepBody(isDark)
              else if (_mode == _CompletionSheetMode.masterQr)
                _buildMasterQrBody(isDark)
              else
                _buildChecklistBody(isDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    final title = switch (_mode) {
      _CompletionSheetMode.checklist => 'Complete Trip',
      _CompletionSheetMode.offlineSweep => "Scan Friends' QRs",
      _CompletionSheetMode.masterQr => 'Final Master QR',
      _CompletionSheetMode.waitingForSync => 'Waiting for Friends',
    };
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Ledger $_localFingerprint',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0D9488),
                ),
              ),
            ],
          ),
        ),
        if (_mode != _CompletionSheetMode.checklist)
          TextButton(
            onPressed: () {
              setState(() {
                _mode = _CompletionSheetMode.checklist;
                _isScanningActive = false;
              });
            },
            child: const Text('Checklist'),
          ),
      ],
    );
  }

  Widget _buildBanner(
    String message, {
    required Color color,
    required IconData icon,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChecklistBody(bool isDark) {
    final members = _activeMembers;
    final allReady = _allResolved;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_mode == _CompletionSheetMode.waitingForSync) ...[
          _buildBanner(
            'Push & live sync prompt sent to un-synced friends. '
            'You can mark anyone synced/skipped or end the trip anytime.',
            color: const Color(0xFF0D9488),
            icon: Icons.notifications_active_rounded,
            isDark: isDark,
          ),
          const SizedBox(height: 12),
        ],
        KithCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              for (int i = 0; i < members.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    color: isDark
                        ? AppColors.darkBorderSubtle
                        : const Color(0xFFF1F5F9),
                  ),
                _buildMemberChecklistRow(members[i], isDark),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (allReady) ...[
          AppButton(
            text: _isCompleting ? 'Completing...' : 'Complete Trip Now',
            icon: Icons.check_circle_rounded,
            isFullWidth: true,
            isLoading: _isCompleting,
            onPressed: _isCompleting
                ? null
                : () => _completeTrip(forceComplete: false),
          ),
        ] else ...[
          AppButton(
            text: "Scan Friends' QRs to Merge",
            icon: Icons.qr_code_scanner_rounded,
            isFullWidth: true,
            onPressed: _isCompleting
                ? null
                : () {
                    setState(() {
                      _mode = _CompletionSheetMode.offlineSweep;
                      _isScanningActive = false;
                      _errorMessage = null;
                    });
                  },
          ),
          const SizedBox(height: 10),
          AppButton(
            text: _isNotifying
                ? 'Notifying Friends...'
                : 'Notify Friends & Wait for Sync',
            icon: Icons.notifications_active_outlined,
            variant: AppButtonVariant.outline,
            isFullWidth: true,
            isLoading: _isNotifying,
            onPressed: (_isNotifying || _isCompleting)
                ? null
                : _notifyFriendsAndWait,
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: _isCompleting ? null : _confirmForceComplete,
            icon: const Icon(
              Icons.bolt_rounded,
              size: 18,
              color: Color(0xFFD97706),
            ),
            label: const Text(
              'End Trip Now (Force Complete)',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: Color(0xFFD97706),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildMemberChecklistRow(TripMember member, bool isDark) {
    final isSynced = _syncedMemberIds.contains(member.id);
    final isSkipped = _skippedMemberIds.contains(member.id);
    final fingerprint = _memberFingerprints[member.id] ?? _localFingerprint;

    final Color badgeColor = isSynced
        ? const Color(0xFF16A34A)
        : (isSkipped ? const Color(0xFF64748B) : const Color(0xFFD97706));
    final String badgeText = isSynced
        ? 'Synced ✓'
        : (isSkipped ? 'Skipped' : 'Unverified / Offline');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          MemberAvatar(
            name: member.displayName,
            avatarUrl: member.avatarUrl,
            size: 36,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  member.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isSynced ? fingerprint : badgeText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: badgeColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (_mode == _CompletionSheetMode.waitingForSync && !isSynced && !isSkipped)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => _markMemberSynced(member),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('Mark Synced'),
                ),
                TextButton(
                  onPressed: () => _skipMember(member),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('Skip'),
                ),
              ],
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                badgeText,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: badgeColor,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildOfflineSweepBody(bool isDark) {
    final remaining = _unverifiedMembers;
    if (remaining.isEmpty) {
      return _buildMasterQrBody(isDark);
    }
    final activeMember = remaining.first;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Remaining unverified members (${remaining.length})',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: isDark
                ? AppColors.darkTextSecondary
                : const Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 10),
        if (_isScanningActive) ...[
          SizedBox(
            height: 220,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: widget.scannerBuilder != null
                  ? widget.scannerBuilder!(
                      context,
                      (raw) => _handleScanQrPayload(
                        raw,
                        targetMember: activeMember,
                      ),
                    )
                  : MobileScanner(
                      controller: _scannerController ??=
                          MobileScannerController(
                        detectionSpeed: DetectionSpeed.noDuplicates,
                        formats: const [BarcodeFormat.qrCode],
                      ),
                      onDetect: (capture) {
                        final raw = capture.barcodes.firstOrNull?.rawValue;
                        if (raw != null && raw.isNotEmpty) {
                          unawaited(
                            _handleScanQrPayload(
                              raw,
                              targetMember: activeMember,
                            ),
                          );
                        }
                      },
                    ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        for (final member in remaining) ...[
          KithCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                MemberAvatar(
                  name: member.displayName,
                  avatarUrl: member.avatarUrl,
                  size: 34,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    member.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    setState(() => _isScanningActive = true);
                  },
                  child: const Text('Scan QR'),
                ),
                TextButton(
                  onPressed: () => _skipMember(member),
                  child: const Text(
                    'Skip Member',
                    style: TextStyle(color: Color(0xFFD97706)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildMasterQrBody(bool isDark) {
    final masterPayload = _masterQrPayload;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildBanner(
          'All reachable members merged! Have friends scan this Final Master QR '
          'to receive the unified $_localFingerprint ledger.',
          color: const Color(0xFF16A34A),
          icon: Icons.verified_rounded,
          isDark: isDark,
        ),
        const SizedBox(height: 16),
        Center(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: masterPayload == null
                ? const SizedBox(
                    width: 180,
                    height: 180,
                    child: Center(child: CircularProgressIndicator()),
                  )
                : QrImageView(
                    data: masterPayload.qrString,
                    version: QrVersions.auto,
                    size: 196,
                    backgroundColor: Colors.white,
                  ),
          ),
        ),
        const SizedBox(height: 16),
        AppButton(
          text: _isCompleting ? 'Completing...' : 'Complete Trip Now',
          icon: Icons.check_circle_rounded,
          isFullWidth: true,
          isLoading: _isCompleting,
          onPressed: _isCompleting
              ? null
              : () => _completeTrip(
                    forceComplete: _skippedMemberIds.isNotEmpty,
                  ),
        ),
      ],
    );
  }
}

/// In-app popup shown to trip members when the host broadcasts
/// `TRIP_COMPLETION_REQUESTED` (`"Host is closing [Trip Name] — Sync your expenses now"`).
class TripCompletionSyncPrompt {
  static Future<void> show(
    BuildContext context, {
    required String tripId,
    required String tripName,
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => _TripCompletionSyncDialog(
        tripId: tripId,
        tripName: tripName,
      ),
    );
  }
}

class _TripCompletionSyncDialog extends StatefulWidget {
  final String tripId;
  final String tripName;

  const _TripCompletionSyncDialog({
    required this.tripId,
    required this.tripName,
  });

  @override
  State<_TripCompletionSyncDialog> createState() =>
      _TripCompletionSyncDialogState();
}

class _TripCompletionSyncDialogState extends State<_TripCompletionSyncDialog> {
  bool _isSyncing = false;
  String? _statusText;

  Future<void> _flushNow() async {
    setState(() {
      _isSyncing = true;
      _statusText = null;
    });
    final tripRepo = context.read<TripRepository>();
    final syncService = Provider.of<SyncService?>(context, listen: false);
    try {
      if (syncService != null) {
        await syncService.flushQueue(tripRepo.apiClient, force: true);
      }
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSyncing = false;
        _statusText = 'Sync failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Sync Your Expenses'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Host is closing ${widget.tripName} — Sync your expenses now',
          ),
          if (_statusText != null) ...[
            const SizedBox(height: 10),
            Text(
              _statusText!,
              style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _isSyncing ? null : () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
        FilledButton.icon(
          onPressed: _isSyncing ? null : _flushNow,
          icon: _isSyncing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.sync_rounded, size: 18),
          label: Text(_isSyncing ? 'Syncing...' : 'Sync Now'),
        ),
      ],
    );
  }
}

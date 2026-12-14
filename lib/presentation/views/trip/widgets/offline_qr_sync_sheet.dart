import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/design_system/kith_motion.dart';
import '../../../../core/design_system/kith_responsive.dart';
import '../../../../core/design_system/relic_primitives.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../data/sync/cascade_offline_sync_orchestrator.dart';
import '../../../../data/sync/mutual_qr_reconciliation_service.dart';
import '../../../../data/sync/trip_sync_security_guard.dart';
import '../../../../domain/engine/deterministic_ledger_reconciler.dart';
import 'qr_sync_result_cartoon_dialog.dart';

/// Optional custom scanner widget builder (primarily for widget testing without
/// requiring physical camera channels).
typedef MutualQrScannerBuilder =
    Widget Function(
      BuildContext context,
      Future<void> Function(String rawCode) onCodeDetected,
    );

enum _MutualQrSheetStage {
  modeChooser,
  phase1Share,
  scanPeer,
  step2ReturnShare,
  verifiedConverged,
}

/// Guided 2-Step Mutual QR Reconciliation Sheet (`Phase 1 Share -> Scan -> Step 2 Delta Return -> A = B Verified`).
///
/// Secured end-to-end by [TripSyncSecurityGuard] HMAC-SHA256 + CTR encryption
/// and backed by [DeterministicLedgerReconciler] so both offline phones
/// converge to identically ordered expenses/settlements and identical
/// integer-paise balances (`LEDGER-XXXXXX`).
class OfflineQrSyncSheet extends StatefulWidget {
  final String tripId;
  final CascadeOfflineSyncOrchestrator orchestrator;
  final MutualQrReconciliationService? mutualQrService;
  final MutualQrScannerBuilder? scannerBuilder;
  final Duration syncStageAnimationDuration;
  final bool initialScanTab;
  final bool showResultCartoonDialogs;

  const OfflineQrSyncSheet({
    super.key,
    required this.tripId,
    required this.orchestrator,
    this.mutualQrService,
    this.scannerBuilder,
    this.syncStageAnimationDuration = const Duration(milliseconds: 400),
    this.initialScanTab = false,
    this.showResultCartoonDialogs = true,
  });

  static Future<void> show(
    BuildContext context, {
    required String tripId,
    required CascadeOfflineSyncOrchestrator orchestrator,
    MutualQrReconciliationService? mutualQrService,
    bool initialScanTab = false,
  }) {
    return showKithModalBottomSheet<void>(
      context: context,
      builder: (_) => OfflineQrSyncSheet(
        tripId: tripId,
        orchestrator: orchestrator,
        mutualQrService: mutualQrService,
        initialScanTab: initialScanTab,
      ),
    );
  }

  @override
  State<OfflineQrSyncSheet> createState() => _OfflineQrSyncSheetState();
}

class _OfflineQrSyncSheetState extends State<OfflineQrSyncSheet>
    with SingleTickerProviderStateMixin {
  final QrPageAssembler _assembler = QrPageAssembler();
  final TextEditingController _manualCodeController = TextEditingController();
  late final AnimationController _progressController;
  MobileScannerController? _scannerController;

  _MutualQrSheetStage _stage = _MutualQrSheetStage.modeChooser;
  bool _isLoading = true;
  bool _isImporting = false;
  bool _showManualPaste = false;
  bool _isTorchOn = false;
  bool _isCameraPausedForNext = false;
  int _pageIndex = 0;
  int _scannedPeerCount = 0;
  int _totalNewExpensesMerged = 0;

  MutualQrPayload? _activeQrPayload;
  MutualQrReconciliationOutcome? _lastOutcome;
  MutualQrReconciliationOutcome? _pendingOutcome;
  LedgerReconciliationSnapshot? _localSnapshot;
  Map<String, String> _memberNamesById = const {};
  String? _errorBanner;
  String? _verifiedHeadlineOverride;
  String? _lastScannedRaw;
  double _syncProgress = 0.0;
  String? _syncProgressStage;

  MobileScannerController _ensureScannerController() {
    return _scannerController ??= MobileScannerController(
      detectionSpeed: DetectionSpeed.noDuplicates,
      formats: const [BarcodeFormat.qrCode],
      returnImage: false,
    );
  }

  MutualQrReconciliationService get _service =>
      widget.mutualQrService ?? widget.orchestrator.mutualQrService;

  @override
  void initState() {
    super.initState();
    if (widget.initialScanTab) {
      _stage = _MutualQrSheetStage.scanPeer;
    } else {
      _stage = _MutualQrSheetStage.modeChooser;
    }
    _progressController = AnimationController(
      vsync: this,
      duration: widget.syncStageAnimationDuration,
    );
    _progressController.addListener(_onProgressTick);
    _progressController.addStatusListener(_onProgressStatus);
    unawaited(_loadPhase1Share(preserveCurrentStage: true));
  }

  void _onProgressTick() {
    if (!mounted || !_isImporting) return;
    final t = _progressController.value;
    final double targetPct;
    final String label;
    if (t < 0.35) {
      targetPct = 0.25;
      label = 'Verifying trip membership & HMAC signature...';
    } else if (t < 0.70) {
      targetPct = 0.60;
      label = 'Merging & deduplicating trip expenses...';
    } else if (t < 1.0) {
      targetPct = 0.90;
      label = 'Sorting timeline & recalculating paise balances...';
    } else {
      targetPct = 1.0;
      final fp =
          _pendingOutcome?.localFingerprint ??
          _localSnapshot?.fingerprint ??
          '';
      label = 'Synced & Verified (A = B) • Code: $fp ✓';
    }
    if (_syncProgress != targetPct || _syncProgressStage != label) {
      setState(() {
        _syncProgress = targetPct;
        _syncProgressStage = label;
      });
    }
  }

  void _onProgressStatus(AnimationStatus status) {
    if (!mounted || status != AnimationStatus.completed) return;
    final outcome = _pendingOutcome;
    if (outcome == null) return;
    _pendingOutcome = null;
    unawaited(HapticFeedback.mediumImpact());
    if (_scannerController != null) {
      unawaited(_scannerController!.stop().catchError((_) {}));
    }
    setState(() {
      _isImporting = false;
      _isCameraPausedForNext = true;
      _scannedPeerCount += 1;
      _totalNewExpensesMerged += outcome.appliedCount;
      _lastOutcome = outcome;
      _localSnapshot = outcome.snapshot;
      _memberNamesById = _loadMemberNames();
      _pageIndex = 0;
      if (outcome.isVerifiedIdentical) {
        _syncProgress = 1.0;
        _syncProgressStage =
            'Synced & Verified (A = B) • Code: ${outcome.localFingerprint} ✓';
        _activeQrPayload = null;
        _stage = _MutualQrSheetStage.verifiedConverged;
      } else {
        _syncProgress = 0.90;
        _syncProgressStage = outcome.statusBanner;
        _activeQrPayload = outcome.returnDeltaQr;
        _stage = _MutualQrSheetStage.step2ReturnShare;
      }
    });

    if (widget.showResultCartoonDialogs) {
      if (outcome.isVerifiedIdentical) {
        unawaited(
          QrSyncResultCartoonDialog.show(
            context,
            resultState: QrSyncResultState.fullTwoWayComplete,
            fingerprint: outcome.localFingerprint,
            onDone: () {
              if (mounted) Navigator.of(context).maybePop();
            },
          ),
        );
      } else {
        final summary = outcome.appliedCount > 0
            ? '+${outcome.appliedCount} new expense${outcome.appliedCount == 1 ? '' : 's'} merged'
            : "Already up to date with friend's QR";
        unawaited(
          QrSyncResultCartoonDialog.show(
            context,
            resultState: QrSyncResultState.scanSuccessOneWay,
            summaryText: summary,
            fingerprint: outcome.localFingerprint,
            onShowMyQrNow: () {
              if (!mounted) return;
              setState(() {
                _stage = outcome.returnDeltaQr != null
                    ? _MutualQrSheetStage.step2ReturnShare
                    : _MutualQrSheetStage.phase1Share;
              });
            },
            onDone: () {
              if (mounted) Navigator.of(context).maybePop();
            },
          ),
        );
      }
    }
  }

  void _resumeCameraForNext() {
    HapticFeedback.selectionClick();
    _assembler.reset();
    setState(() {
      _lastScannedRaw = null;
      _errorBanner = null;
      _isCameraPausedForNext = false;
      _syncProgress = 0.0;
      _syncProgressStage = null;
      _stage = _MutualQrSheetStage.scanPeer;
    });
    if (_scannerController != null) {
      unawaited(_scannerController!.start().catchError((_) {}));
    }
  }

  @override
  void didUpdateWidget(covariant OfflineQrSyncSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tripId != widget.tripId ||
        oldWidget.orchestrator != widget.orchestrator ||
        oldWidget.mutualQrService != widget.mutualQrService) {
      _progressController.reset();
      _pendingOutcome = null;
      _isImporting = false;
      _assembler.reset();
      _lastScannedRaw = null;
      _lastOutcome = null;
      _activeQrPayload = null;
      unawaited(_loadPhase1Share());
    }
  }

  @override
  void dispose() {
    _progressController.removeListener(_onProgressTick);
    _progressController.removeStatusListener(_onProgressStatus);
    _progressController.dispose();
    _scannerController?.dispose();
    _manualCodeController.dispose();
    super.dispose();
  }

  Future<void> _loadPhase1Share({bool preserveCurrentStage = false}) async {
    setState(() {
      _isLoading = true;
      _errorBanner = null;
      _pageIndex = 0;
    });
    try {
      final memberMap = _loadMemberNames();
      final payload = await _service.buildPhase1QrPayload(
        tripId: widget.tripId,
      );
      if (!mounted) return;
      setState(() {
        _memberNamesById = memberMap;
        _activeQrPayload = payload;
        _localSnapshot = payload.snapshot;
        if (!preserveCurrentStage) {
          _stage = _MutualQrSheetStage.phase1Share;
        }
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorBanner = 'Unable to prepare Mutual QR: $e';
      });
    }
  }

  Map<String, String> _loadMemberNames() {
    final trips = _service.storage.getSavedTrips();
    for (final raw in trips) {
      if (raw['id']?.toString() != widget.tripId) continue;
      final members = raw['members'];
      if (members is! List) break;
      final names = <String, String>{};
      for (final m in members.whereType<Map>()) {
        final id = m['id']?.toString() ?? '';
        final displayName =
            m['displayName']?.toString() ?? m['name']?.toString() ?? '';
        if (id.isNotEmpty && displayName.isNotEmpty) {
          names[id] = displayName;
        }
      }
      return names;
    }
    return const {};
  }

  Future<void> _handleScannedRawCode(String rawCode) async {
    if (_isImporting) return;
    final trimmed = MutualQrReconciliationService.normalizeQrRawCode(rawCode);
    if (trimmed.isEmpty || trimmed == _lastScannedRaw) return;

    // Case A — Short Verification / Ledger Fingerprint Code (e.g. LEDGER-9AB51B or 9AB51B)
    final shortCheck = _service.verifyShortVerificationCode(
      widget.tripId,
      trimmed,
    );
    if (shortCheck.isShortCode) {
      _assembler.reset();
      if (shortCheck.isMatch) {
        unawaited(HapticFeedback.mediumImpact());
        if (!mounted) return;
        setState(() {
          _isImporting = false;
          _errorBanner = null;
          _lastScannedRaw = trimmed;
          _localSnapshot = shortCheck.snapshot;
          _memberNamesById = _loadMemberNames();
          _syncProgress = 1.0;
          _verifiedHeadlineOverride =
              'Verified: Both Phones Match (A = B) • Code: ${shortCheck.localFingerprint} ✓';
          _syncProgressStage = _verifiedHeadlineOverride;
          _activeQrPayload = null;
          _stage = _MutualQrSheetStage.verifiedConverged;
        });
      } else {
        if (!mounted) return;
        setState(() {
          _isImporting = false;
          _lastScannedRaw = null;
          _syncProgress = 0.0;
          _syncProgressStage = null;
          _errorBanner =
              "Ledgers differ — scan your friend's full QR code (or tap 'Share QR' on their phone) to transfer missing expenses.";
        });
      }
      return;
    }

    // Case B — Full Encoded QR Payload (kith_mqr:..., KITHQR1:..., or Base64)
    final assembled = _assembler.addScannedCode(trimmed);
    if (assembled == null) {
      _lastScannedRaw = trimmed;
      if (mounted) {
        setState(() {
          _errorBanner = null;
        });
      }
      return;
    }

    setState(() {
      _isImporting = true;
      _errorBanner = null;
      _verifiedHeadlineOverride = null;
      _pendingOutcome = null;
      _syncProgress = 0.25;
      _syncProgressStage = 'Verifying trip membership & HMAC signature...';
    });

    try {
      final outcome = await _service.importAndReconcileQrPayload(
        assembled,
        expectedTripId: widget.tripId,
      );
      if (!mounted) return;
      _lastScannedRaw = trimmed;
      _pendingOutcome = outcome;

      if (widget.syncStageAnimationDuration == Duration.zero) {
        _onProgressStatus(AnimationStatus.completed);
      } else {
        unawaited(_progressController.forward(from: 0.0));
      }
    } on InvalidTripSyncSignatureException catch (e) {
      _progressController.reset();
      _pendingOutcome = null;
      _assembler.reset();
      if (!mounted) return;
      final reason = 'Security Check Rejected: ${e.message}';
      setState(() {
        _isImporting = false;
        _syncProgress = 0.0;
        _syncProgressStage = null;
        _lastScannedRaw = null;
        _errorBanner = reason;
      });
      if (widget.showResultCartoonDialogs) {
        unawaited(
          QrSyncResultCartoonDialog.show(
            context,
            resultState: QrSyncResultState.scanError,
            errorReason: reason,
            onTryAgain: _resumeCameraForNext,
          ),
        );
      }
    } on FormatException {
      _progressController.reset();
      _pendingOutcome = null;
      _assembler.reset();
      if (!mounted) return;
      const reason =
          "Invalid sync code — scan your friend's full QR code or enter a valid 6-character LEDGER-XXXXXX code.";
      setState(() {
        _isImporting = false;
        _syncProgress = 0.0;
        _syncProgressStage = null;
        _lastScannedRaw = null;
        _errorBanner = reason;
      });
      if (widget.showResultCartoonDialogs) {
        unawaited(
          QrSyncResultCartoonDialog.show(
            context,
            resultState: QrSyncResultState.scanError,
            errorReason: reason,
            onTryAgain: _resumeCameraForNext,
          ),
        );
      }
    } catch (e) {
      _progressController.reset();
      _pendingOutcome = null;
      _assembler.reset();
      if (!mounted) return;
      final reason = 'Could not verify QR code: $e';
      setState(() {
        _isImporting = false;
        _syncProgress = 0.0;
        _syncProgressStage = null;
        _lastScannedRaw = null;
        _errorBanner = reason;
      });
      if (widget.showResultCartoonDialogs) {
        unawaited(
          QrSyncResultCartoonDialog.show(
            context,
            resultState: QrSyncResultState.scanError,
            errorReason: reason,
            onTryAgain: _resumeCameraForNext,
          ),
        );
      }
    }
  }

  void _confirmStep2ScannedBack() {
    HapticFeedback.mediumImpact();
    final fp = _localSnapshot?.fingerprint ?? '';
    setState(() {
      _syncProgress = 1.0;
      _syncProgressStage =
          'Synced & Verified (A = B) • Code: $fp ✓';
      _stage = _MutualQrSheetStage.verifiedConverged;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceBg =
        isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard;
    final borderSubtle =
        isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle;
    final maxSheetHeight = MediaQuery.of(context).size.height * 0.88;

    return KithResponsiveShell(
      maxWidth: KithBreakpoints.maxSheetWidth,
      child: Container(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
      decoration: BoxDecoration(
        color: surfaceBg,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.xxl),
        ),
        border: Border(top: BorderSide(color: borderSubtle)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.only(
            left: AppSpacing.md,
            right: AppSpacing.md,
            top: AppSpacing.sm,
            bottom: MediaQuery.of(context).viewInsets.bottom + AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: AppSpacing.md),
                  decoration: BoxDecoration(
                    color: borderSubtle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              _buildHeader(isDark),
              if (_stage == _MutualQrSheetStage.modeChooser ||
                  _stage == _MutualQrSheetStage.phase1Share ||
                  _stage == _MutualQrSheetStage.scanPeer) ...[
                const SizedBox(height: AppSpacing.md),
                _buildModeToggle(isDark),
              ],
              if (_errorBanner != null) ...[
                const SizedBox(height: AppSpacing.md),
                _buildErrorBanner(isDark),
              ],
              const SizedBox(height: AppSpacing.md),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: _buildBody(isDark),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    final textPrimary =
        isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final accent = isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary;
    final fingerprint = _localSnapshot?.fingerprint;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.emeraldPrimary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Icon(Icons.qr_code_2_rounded, color: accent, size: 22),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Offline QR Sync',
                style: AppTypography.titleLarge(isDark: isDark).copyWith(
                  color: textPrimary,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Zero-duplicate offline ledger merge',
                style: AppTypography.bodySmall(isDark: isDark).copyWith(
                  color: textSecondary,
                ),
              ),
            ],
          ),
        ),
        if (fingerprint != null) ...[
          const SizedBox(width: AppSpacing.xs),
          Container(
            key: const Key('mutual_qr_fingerprint_badge'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.emeraldPrimary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(
                color: AppColors.emeraldPrimary.withValues(alpha: 0.28),
              ),
            ),
            child: Text(
              fingerprint,
              style: AppTypography.badgeText(color: accent).copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              ),
            ),
          ),
        ],
        IconButton(
          key: const Key('qr_how_it_works_info_btn'),
          tooltip: 'How Offline QR Sync works',
          icon: Icon(
            Icons.info_outline_rounded,
            color: textSecondary,
            size: 22,
          ),
          onPressed: () => QrSyncHowItWorksDialog.show(context),
        ),
      ],
    );
  }

  Widget _buildModeToggle(bool isDark) {
    final isShare = _stage == _MutualQrSheetStage.phase1Share;
    return RelicSegmentedTabs<int>(
      items: const [0, 1],
      selectedItem: isShare ? 0 : 1,
      itemKeyBuilder: (idx) =>
          idx == 0 ? const Key('qr_tab_share') : const Key('qr_tab_scan'),
      labelBuilder: (idx) => idx == 0 ? 'Share QR' : "Scan Friend's QR",
      iconBuilder: (idx) =>
          idx == 0 ? Icons.qr_code_rounded : Icons.qr_code_scanner_rounded,
      onSelected: (idx) {
        if (idx == 0) {
          if (!isShare) {
            unawaited(_loadPhase1Share());
          }
        } else {
          _resumeCameraForNext();
        }
      },
    );
  }

  Widget _buildSequentialScanPill(bool isDark) {
    final fp = _localSnapshot?.fingerprint ?? '';
    return RelicCard(
      key: const Key('sequential_qr_progress_pill'),
      padding: const EdgeInsets.all(12),
      borderColor: RelicColors.teal.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                size: 18,
                color: RelicColors.emerald,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "$_scannedPeerCount scanned • Tap 'Scan Next' to scan another friend",
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : RelicColors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$_totalNewExpensesMerged new merged • Code: $fp',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white70 : RelicColors.mutedInk,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: RelicButton(
                  key: const Key('qr_scan_next_button'),
                  label: 'Scan Next',
                  icon: Icons.qr_code_scanner_rounded,
                  height: 40,
                  borderRadius: 12,
                  onPressed: _resumeCameraForNext,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: RelicButton(
                  key: const Key('qr_scan_done_button'),
                  label: 'Done (A = B)',
                  variant: RelicButtonVariant.outlined,
                  height: 40,
                  borderRadius: 12,
                  onPressed: () {
                    setState(() {
                      _syncProgress = 1.0;
                      _syncProgressStage =
                          'Synced & Verified (A = B) • Code: $fp ✓';
                      _stage = _MutualQrSheetStage.verifiedConverged;
                    });
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(bool isDark) {
    final errorColor =
        isDark ? AppColors.negativeRedDark : AppColors.negativeRedLight;
    return Container(
      key: const Key('mutual_qr_error_banner'),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: errorColor.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: errorColor.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_outlined, color: errorColor, size: 18),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              _errorBanner!,
              style: AppTypography.bodySmall(isDark: isDark).copyWith(
                color: errorColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(bool isDark) {
    if (_isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.emeraldPrimary),
        ),
      );
    }

    switch (_stage) {
      case _MutualQrSheetStage.modeChooser:
        return _buildModeChooser(isDark);
      case _MutualQrSheetStage.phase1Share:
        return Column(
          key: const ValueKey('qr_stage_share'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('qr_back_to_chooser_btn'),
                onPressed: () => setState(() => _stage = _MutualQrSheetStage.modeChooser),
                icon: const Icon(Icons.arrow_back_rounded, size: 16),
                label: const Text('Back'),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF0F172A),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                ),
              ),
            ),
            _buildQrDisplayView(
              isDark: isDark,
              payload: _activeQrPayload,
              isStep2Delta: false,
            ),
          ],
        );
      case _MutualQrSheetStage.scanPeer:
        return Column(
          key: const ValueKey('qr_stage_scan'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('qr_back_to_chooser_btn'),
                onPressed: () => setState(() => _stage = _MutualQrSheetStage.modeChooser),
                icon: const Icon(Icons.arrow_back_rounded, size: 16),
                label: const Text('Back'),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF0F172A),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                ),
              ),
            ),
            _buildScanView(isDark),
          ],
        );
      case _MutualQrSheetStage.step2ReturnShare:
        return _buildQrDisplayView(
          isDark: isDark,
          payload: _activeQrPayload,
          isStep2Delta: true,
        );
      case _MutualQrSheetStage.verifiedConverged:
        return _buildVerifiedConvergedView(isDark);
    }
  }

  Widget _buildModeChooser(bool isDark) {
    return Column(
      key: const ValueKey('qr_stage_mode_chooser'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _QuickShareModeCard(
          cardKey: const Key('qr_mode_receive_card'),
          icon: Icons.qr_code_scanner_rounded,
          accentColor: const Color(0xFF0D9488),
          title: "Receive Data (Scan Friend's QR)",
          subtitle:
              "Scan your friend's QR to pull their expenses & settlements",
          isDark: isDark,
          onTap: _resumeCameraForNext,
        ),
        const SizedBox(height: 12),
        _QuickShareModeCard(
          cardKey: const Key('qr_mode_share_card'),
          icon: Icons.qr_code_2_rounded,
          accentColor: const Color(0xFF0F172A),
          title: 'Share My QR to Sync',
          subtitle:
              'Show your trip QR so your friend can scan your records',
          isDark: isDark,
          onTap: () => unawaited(_loadPhase1Share()),
        ),
      ],
    );
  }

  Widget _buildQrDisplayView({
    required bool isDark,
    required MutualQrPayload? payload,
    required bool isStep2Delta,
  }) {
    if (payload == null) {
      return Center(
        child: TextButton.icon(
          onPressed: _loadPhase1Share,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Generate Sync QR'),
        ),
      );
    }

    final safeIdx = _pageIndex.clamp(0, payload.pages.length - 1);
    final currentQrData = payload.pages[safeIdx];
    final textPrimary =
        isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final borderSubtle =
        isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle;
    final accent = isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary;
    final missingCount = _lastOutcome?.missingCountForPeer ?? payload.includedMutationCount;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isStep2Delta && _scannedPeerCount > 0) ...[
          _buildSequentialScanPill(isDark),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (isStep2Delta) ...[
          Container(
            key: const Key('mutual_qr_step2_banner'),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: AppColors.emeraldPrimary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: AppColors.emeraldPrimary.withValues(alpha: 0.30),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.swap_horiz_rounded, color: accent, size: 20),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    'Step 2: Let Friend Scan Back ($missingCount missing ${missingCount == 1 ? 'item' : 'items'})',
                    style: AppTypography.titleSmall(isDark: isDark).copyWith(
                      color: accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            "You imported your friend's records. Have them scan this Delta QR so both phones hold the exact same ledger.",
            style: AppTypography.bodySmall(isDark: isDark).copyWith(
              color: textSecondary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        Center(
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: borderSubtle),
            ),
            child: QrImageView(
              data: currentQrData,
              version: QrVersions.auto,
              errorCorrectionLevel: QrErrorCorrectLevel.M,
              padding: const EdgeInsets.all(16),
              size: context.kithQrFrameSize,
              backgroundColor: Colors.white,
              gapless: true,
            ),
          ),
        ),
        if (payload.isPaginated) ...[
          const SizedBox(height: AppSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: safeIdx > 0
                    ? () => setState(() => _pageIndex = safeIdx - 1)
                    : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Text(
                'Page ${safeIdx + 1} of ${payload.pages.length}',
                style: AppTypography.bodySmall(isDark: isDark).copyWith(
                  color: textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              IconButton(
                onPressed: safeIdx < payload.pages.length - 1
                    ? () => setState(() => _pageIndex = safeIdx + 1)
                    : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        Container(
          padding: const EdgeInsets.all(AppSpacing.sm),
          decoration: BoxDecoration(
            color: isDark
                ? AppColors.darkSurfaceElevated
                : AppColors.lightBackground,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: borderSubtle),
          ),
          child: Row(
            children: [
              Icon(Icons.verified_user_outlined, color: accent, size: 18),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  isStep2Delta
                      ? 'Code: ${payload.ledgerFingerprint} • Delta packet ($missingCount ${missingCount == 1 ? 'mutation' : 'mutations'})'
                      : 'Code: ${payload.ledgerFingerprint} • ${payload.includedMutationCount} local ${payload.includedMutationCount == 1 ? 'record' : 'records'} ready',
                  style: AppTypography.bodySmall(isDark: isDark).copyWith(
                    color: textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (isStep2Delta) ...[
          const SizedBox(height: AppSpacing.md),
          ElevatedButton.icon(
            key: const Key('mutual_qr_confirm_step2_button'),
            onPressed: _confirmStep2ScannedBack,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.emeraldPrimary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
            label: Text(
              'Friend Scanned Back — Verify ${payload.ledgerFingerprint}',
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          TextButton(
            onPressed: () {
              _assembler.reset();
              setState(() {
                _lastScannedRaw = null;
                _stage = _MutualQrSheetStage.scanPeer;
              });
            },
            child: const Text('Scan Another QR'),
          ),
        ] else ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            "Ask your trip mate to scan this QR first, then switch to Scan Friend's QR if they also added expenses offline.",
            style: AppTypography.bodySmall(isDark: isDark).copyWith(
              color: textSecondary,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }

  Widget _buildScanView(bool isDark) {
    final borderSubtle =
        isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final accent = isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary;
    final expectedTotal = _assembler.expectedTotalPages;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_scannedPeerCount > 0) ...[
          _buildSequentialScanPill(isDark),
          const SizedBox(height: AppSpacing.sm),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Container(
            height: 240,
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: borderSubtle),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (widget.scannerBuilder != null)
                  widget.scannerBuilder!(context, _handleScannedRawCode)
                else
                  MobileScanner(
                    controller: _ensureScannerController(),
                    errorBuilder: (context, error) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            'Camera unavailable (${error.errorCode.name}). Use "Paste Sync Code Instead" below.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      );
                    },
                    onDetect: (capture) {
                      if (_isCameraPausedForNext) return;
                      for (final barcode in capture.barcodes) {
                        final raw = barcode.rawValue;
                        if (raw != null && raw.trim().isNotEmpty) {
                          final normalized = MutualQrReconciliationService.normalizeQrRawCode(raw);
                          if (normalized.isNotEmpty) {
                            unawaited(_handleScannedRawCode(normalized));
                            break;
                          }
                        }
                      }
                    },
                  ),
                IgnorePointer(
                  child: Center(
                    child: Container(
                      width: context.kithQrFrameSize * 0.85,
                      height: context.kithQrFrameSize * 0.85,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: const Color(0xFF0D9488).withValues(alpha: 0.85),
                          width: 2.5,
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.scannerBuilder == null)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Material(
                      color: Colors.black54,
                      shape: const CircleBorder(),
                      child: IconButton(
                        key: const Key('qr_torch_toggle_button'),
                        tooltip: _isTorchOn ? 'Turn off flashlight' : 'Turn on flashlight',
                        icon: Icon(
                          _isTorchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
                          color: _isTorchOn ? const Color(0xFFFBBF24) : Colors.white,
                          size: 20,
                        ),
                        onPressed: () async {
                          unawaited(HapticFeedback.lightImpact());
                          try {
                            await _ensureScannerController().toggleTorch();
                            if (mounted) {
                              setState(() => _isTorchOn = !_isTorchOn);
                            }
                          } catch (_) {}
                        },
                      ),
                    ),
                  ),
                if (_isImporting)
                  Container(
                    color: Colors.black54,
                    child: const Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFF0D9488),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_isImporting) ...[
          const SizedBox(height: AppSpacing.sm),
          _buildSyncProgressCard(isDark: isDark),
        ],
        if (expectedTotal != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Scanned ${_assembler.collectedCount} of $expectedTotal QR pages...',
            textAlign: TextAlign.center,
            style: AppTypography.bodySmall(isDark: isDark).copyWith(
              color: accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        Align(
          alignment: Alignment.center,
          child: TextButton.icon(
            key: const Key('qr_toggle_manual_paste_button'),
            onPressed: () {
              setState(() {
                _showManualPaste = !_showManualPaste;
              });
            },
            icon: Icon(
              _showManualPaste ? Icons.expand_less : Icons.content_paste_rounded,
              size: 18,
            ),
            label: Text(
              _showManualPaste ? 'Hide Manual Code' : 'Paste Sync Code Instead',
            ),
          ),
        ),
        if (_showManualPaste) ...[
          const SizedBox(height: AppSpacing.xs),
          TextField(
            key: const Key('qr_manual_import_field'),
            controller: _manualCodeController,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: 'Paste kith_mqr:... / KITHQR1:... or LEDGER-XXXXXX',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              isDense: true,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          ElevatedButton(
            key: const Key('qr_manual_import_button'),
            onPressed: _isImporting
                ? null
                : () => _handleScannedRawCode(_manualCodeController.text),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.emeraldPrimary,
              foregroundColor: Colors.white,
            ),
            child: const Text('Verify & Merge Code'),
          ),
        ],
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Only verified trip members with matching HMAC-SHA256 keys are accepted.',
          textAlign: TextAlign.center,
          style: AppTypography.bodySmall(isDark: isDark).copyWith(
            color: textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildVerifiedConvergedView(bool isDark) {
    final snapshot =
        _lastOutcome?.snapshot ??
        _localSnapshot ??
        _service.computeTripReconciliationSnapshot(widget.tripId);
    final fingerprint = snapshot.fingerprint;
    final textPrimary =
        isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final borderSubtle =
        isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle;
    final accent = isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_scannedPeerCount > 0) ...[
          _buildSequentialScanPill(isDark),
          const SizedBox(height: AppSpacing.sm),
        ],
        _buildSyncProgressCard(
          isDark: isDark,
          overrideProgress: 1.0,
          overrideLabel:
              'Synced & Verified (A = B) • Code: $fingerprint ✓',
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          key: const Key('mutual_qr_verified_banner'),
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.emeraldPrimary.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(
              color: AppColors.emeraldPrimary.withValues(alpha: 0.35),
            ),
          ),
          child: Column(
            children: [
              Icon(Icons.verified_rounded, color: accent, size: 38),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '$fingerprint • A = B Verified ✓',
                style: AppTypography.titleMedium(isDark: isDark).copyWith(
                  color: accent,
                  fontWeight: FontWeight.w800,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                _verifiedHeadlineOverride ??
                    'Verified: Both Phones Identical (A = B) • Code: $fingerprint',
                style: AppTypography.bodySmall(isDark: isDark).copyWith(
                  color: textPrimary,
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                '${snapshot.sortedExpenses.length} ordered expenses • ${snapshot.sortedSettlements.length} settlements',
                style: AppTypography.bodySmall(isDark: isDark).copyWith(
                  color: textSecondary,
                ),
              ),
            ],
          ),
        ),
        if (snapshot.netBalancesInPaise.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          Container(
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.darkSurfaceElevated
                  : AppColors.lightBackground,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Converged Member Balances',
                  style: AppTypography.bodySmall(isDark: isDark).copyWith(
                    color: textSecondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                for (final entry in snapshot.netBalancesInPaise.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _memberNamesById[entry.key] ?? entry.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodySmall(isDark: isDark)
                                .copyWith(color: textPrimary),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Text(
                          _formatNetPaise(entry.value),
                          style: AppTypography.moneySmall(
                            isDark: isDark,
                            overrideColor: entry.value > 0
                                ? accent
                                : (entry.value < 0
                                      ? (isDark
                                            ? AppColors.negativeRedDark
                                            : AppColors.negativeRedLight)
                                      : textSecondary),
                          ).copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: RelicButton(
                key: const Key('qr_verified_scan_next_button'),
                label: 'Scan Next',
                icon: Icons.qr_code_scanner_rounded,
                variant: RelicButtonVariant.outlined,
                onPressed: _resumeCameraForNext,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: RelicButton(
                key: const Key('qr_verified_done_button'),
                label: 'Done',
                icon: Icons.check_rounded,
                onPressed: () {
                  try {
                    context.read<CascadeOfflineSyncOrchestrator>();
                  } catch (_) {}
                  Navigator.of(context).pop();
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSyncProgressCard({
    required bool isDark,
    double? overrideProgress,
    String? overrideLabel,
  }) {
    final targetProgress = (overrideProgress ?? _syncProgress).clamp(0.0, 1.0);
    final label =
        overrideLabel ??
        _syncProgressStage ??
        'Verifying trip membership & HMAC signature...';
    final isComplete = targetProgress >= 1.0;
    final barColor = isComplete
        ? const Color(0xFF16A34A)
        : const Color(0xFF0D9488);
    final bgColor = isDark
        ? AppColors.darkSurfaceElevated
        : const Color(0xFFF8FAFC);
    final borderColor = isComplete
        ? const Color(0xFF16A34A).withValues(alpha: 0.35)
        : const Color(0xFF0D9488).withValues(alpha: 0.28);
    final inkPrimary = isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A);

    return Container(
      key: overrideProgress == null
          ? const Key('mutual_qr_sync_progress_card')
          : null,
      padding: const EdgeInsets.all(AppSpacing.sm + 2),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: borderColor),
      ),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: targetProgress),
        duration: const Duration(milliseconds: 160),
        builder: (context, animatedVal, _) {
          final pct = (targetProgress * 100).round();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      key: overrideProgress == null
                          ? const Key('mutual_qr_sync_progress_label')
                          : null,
                      softWrap: true,
                      style: AppTypography.bodySmall(isDark: isDark).copyWith(
                        color: inkPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    '$pct%',
                    key: overrideProgress == null
                        ? const Key('mutual_qr_sync_progress_percent')
                        : null,
                    style: AppTypography.badgeText(color: barColor).copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  key: overrideProgress == null
                      ? const Key('mutual_qr_sync_progress_bar')
                      : null,
                  value: animatedVal,
                  minHeight: 7,
                  backgroundColor: barColor.withValues(alpha: 0.14),
                  color: barColor,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static String _formatNetPaise(int paise) {
    if (paise == 0) return 'Settled';
    final absPaise = paise.abs();
    final rupees = absPaise ~/ 100;
    final decimals = (absPaise % 100).toString().padLeft(2, '0');
    final prefix = paise > 0 ? '+₹' : '-₹';
    return '$prefix$rupees.$decimals';
  }
}

class _QuickShareModeCard extends StatelessWidget {
  final Key cardKey;
  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final bool isDark;
  final VoidCallback onTap;

  const _QuickShareModeCard({
    required this.cardKey,
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TactilePressable(
      key: cardKey,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: accentColor.withValues(alpha: 0.25),
            width: 1.2,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: accentColor, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? const Color(0xFFF8FAFC)
                          : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark
                          ? const Color(0xFFCBD5E1)
                          : const Color(0xFF475569),
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              color: isDark ? Colors.white54 : const Color(0xFF64748B),
            ),
          ],
        ),
      ),
    );
  }
}



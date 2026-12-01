import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../data/sync/cascade_offline_sync_orchestrator.dart';
import '../../../../data/sync/sync_cascade_stage.dart';
import 'offline_qr_sync_sheet.dart';

/// Layer 3 — Inline Guided Hotspot / Wi-Fi Handshake Card.
///
/// Shown inside [TripDetailView] only when:
/// - [CascadeOfflineSyncOrchestrator.stage] == [SyncCascadeStage.needsLocalNetworkAction]
/// - Device is offline
///
/// Provides a calm, non-intrusive expandable banner with:
/// - Live Bluetooth / Location / Wi-Fi status indicators
/// - 1-tap system settings shortcuts
/// - Host / Join hotspot buttons
/// - Link to Layer 4 QR fallback
class InlineNearbySyncCard extends StatefulWidget {
  final String tripId;

  const InlineNearbySyncCard({
    super.key,
    required this.tripId,
  });

  @override
  State<InlineNearbySyncCard> createState() => _InlineNearbySyncCardState();
}

class _InlineNearbySyncCardState extends State<InlineNearbySyncCard>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;
  bool _isScanningHotspot = false;
  String? _hotspotStatusText;
  bool _hotspotSyncSuccess = false;
  late AnimationController _animController;
  late Animation<double> _expandAnimation;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _expandAnimation = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeInOut,
    );
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  void _toggleExpand() {
    HapticFeedback.selectionClick();
    setState(() => _expanded = !_expanded);
    if (_expanded) {
      _animController.forward();
    } else {
      _animController.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: AppColors.cardSurface,
          border: Border.all(color: AppColors.borderSubtle),
          borderRadius: AppRadius.cardBorder,
          boxShadow: [
            BoxShadow(
              color: AppColors.emeraldPrimary.withValues(alpha: 0.06),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── Collapsed banner ──────────────────────────────────────────
            InkWell(
              onTap: _toggleExpand,
              borderRadius: AppRadius.cardBorder,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: AppColors.emeraldPrimary.withValues(alpha: 0.1),
                        borderRadius: AppRadius.smBorder,
                      ),
                      child: const Icon(
                        Icons.wifi_find_rounded,
                        size: 18,
                        color: AppColors.emeraldPrimary,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Trip mates nearby?',
                            style: AppTypography.bodySmall(isDark: isDark).copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Tap for 1-step Hotspot sync',
                            style: AppTypography.caption(isDark: isDark).copyWith(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.5)
                                  : AppColors.inkPrimary.withValues(alpha: 0.55),
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 280),
                      child: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: AppColors.emeraldPrimary,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Expanded dual chooser: QR vs Step-by-Step Hotspot ──────────
            SizeTransition(
              sizeFactor: _expandAnimation,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  0,
                  AppSpacing.md,
                  AppSpacing.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Divider(height: 1, color: AppColors.borderSubtle),
                    const SizedBox(height: AppSpacing.md),

                    // Option A: Instant QR Sync
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.sm + 4),
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppColors.darkSurfaceElevated
                            : const Color(0xFFF8FAFC),
                        borderRadius: AppRadius.mdBorder,
                        border: Border.all(
                          color: const Color(0xFF0D9488).withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.qr_code_2_rounded,
                                size: 20,
                                color: Color(0xFF0D9488),
                              ),
                              const SizedBox(width: AppSpacing.xs + 2),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Instant QR Sync',
                                      style: AppTypography.bodySmall(
                                        isDark: isDark,
                                      ).copyWith(fontWeight: FontWeight.w700),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Scan or show QR to sync offline expenses immediately (Device A <-> Device B).',
                                      softWrap: true,
                                      style: AppTypography.caption(
                                        isDark: isDark,
                                      ).copyWith(height: 1.35),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          ElevatedButton.icon(
                            key: const Key('inline_sync_qr_button'),
                            onPressed: () => _openQrFallback(context),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0D9488),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              shape: RoundedRectangleBorder(
                                borderRadius: AppRadius.buttonBorder,
                              ),
                            ),
                            icon: const Icon(
                              Icons.qr_code_scanner_rounded,
                              size: 16,
                            ),
                            label: const Text(
                              'Scan or Show QR',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    // Option B: 3-Step Hotspot Guide + Live Scan & Sync Now
                    Text(
                      'Step-by-Step Hotspot & Nearby Sync:',
                      style: AppTypography.caption(isDark: isDark).copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    _ChecklistRow(
                      icon: Icons.bluetooth_rounded,
                      label: 'Step 1: Bluetooth & Location ON',
                      isDark: isDark,
                      onSettings: _openBluetoothSettings,
                    ),
                    _ChecklistRow(
                      icon: Icons.wifi_tethering_rounded,
                      label:
                          'Step 2: Connect to Same Mobile Hotspot (no internet needed)',
                      isDark: isDark,
                      onSettings: _openWifiSettings,
                    ),
                    _ChecklistRow(
                      icon: Icons.location_on_rounded,
                      label: 'Step 3: Keep Kith Open Nearby',
                      isDark: isDark,
                      onSettings: _openLocationSettings,
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        key: const Key('hotspot_scan_and_sync_button'),
                        onPressed: _isScanningHotspot
                            ? null
                            : () => _scanHotspotAndSync(context),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.emeraldPrimary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: AppRadius.buttonBorder,
                          ),
                          elevation: 0,
                        ),
                        icon: _isScanningHotspot
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.wifi_tethering_rounded, size: 18),
                        label: Text(
                          _isScanningHotspot
                              ? 'Scanning Hotspot...'
                              : 'Scan Hotspot & Sync Now',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),

                    if (_hotspotStatusText != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: _hotspotSyncSuccess
                              ? AppColors.emeraldPrimary.withValues(alpha: 0.1)
                              : const Color(0xFFF59E0B).withValues(alpha: 0.1),
                          borderRadius: AppRadius.smBorder,
                          border: Border.all(
                            color: _hotspotSyncSuccess
                                ? AppColors.emeraldPrimary.withValues(alpha: 0.3)
                                : const Color(0xFFF59E0B).withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          _hotspotStatusText!,
                          style: AppTypography.caption(isDark: isDark).copyWith(
                            fontWeight: FontWeight.w600,
                            color: _hotspotSyncSuccess
                                ? AppColors.emeraldPrimary
                                : (isDark
                                    ? const Color(0xFFFBBF24)
                                    : const Color(0xFFB45309)),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.sm),

                    Row(
                      children: [
                        Expanded(
                          child: _HotspotButton(
                            label: 'Host Hotspot',
                            icon: Icons.wifi_tethering_rounded,
                            onTap: _openWifiSettings,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: _HotspotButton(
                            label: 'Join Hotspot',
                            icon: Icons.wifi_rounded,
                            outlined: true,
                            onTap: _openWifiSettings,
                          ),
                        ),
                      ],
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

  void _openBluetoothSettings() {
    HapticFeedback.selectionClick();
    const channel = MethodChannel('kith/settings');
    channel.invokeMethod('openBluetoothSettings').catchError((_) {});
  }

  void _openLocationSettings() {
    HapticFeedback.selectionClick();
    const channel = MethodChannel('kith/settings');
    channel.invokeMethod('openLocationSettings').catchError((_) {});
  }

  void _openWifiSettings() {
    HapticFeedback.selectionClick();
    const channel = MethodChannel('kith/settings');
    channel.invokeMethod('openWifiSettings').catchError((_) {});
  }

  Future<void> _scanHotspotAndSync(BuildContext context) async {
    HapticFeedback.selectionClick();
    final orchestrator = context.read<CascadeOfflineSyncOrchestrator>();
    setState(() {
      _isScanningHotspot = true;
      _hotspotSyncSuccess = false;
      _hotspotStatusText = 'Scanning hotspot subnet...';
    });

    final result = await orchestrator.scanHotspotAndSync(
      tripId: widget.tripId,
      onProgress: (msg) {
        if (mounted) {
          setState(() => _hotspotStatusText = msg);
        }
      },
    );

    if (!mounted) return;
    setState(() {
      _isScanningHotspot = false;
      _hotspotSyncSuccess = result.success;
      if (result.success) {
        final fp = result.ledgerFingerprint ?? '';
        _hotspotStatusText =
            'Synced & Verified (A = B)${fp.isNotEmpty ? ' • $fp' : ''} ✓';
      } else {
        _hotspotStatusText = result.errorMessage ??
            'No trip mates found on hotspot yet. Ensure both phones opened the same trip.';
      }
    });
  }

  void _openQrFallback(BuildContext context) {
    HapticFeedback.selectionClick();
    final orchestrator = context.read<CascadeOfflineSyncOrchestrator>();
    orchestrator.triggerQrSync();

    OfflineQrSyncSheet.show(
      context,
      tripId: widget.tripId,
      orchestrator: orchestrator,
    );
  }
}

// ── Private helper widgets ─────────────────────────────────────────────────

class _ChecklistRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isDark;
  final VoidCallback onSettings;

  const _ChecklistRow({
    required this.icon,
    required this.label,
    required this.isDark,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.emeraldPrimary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: AppTypography.caption(isDark: isDark).copyWith(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.7)
                    : AppColors.inkPrimary.withValues(alpha: 0.75),
              ),
            ),
          ),
          GestureDetector(
            onTap: onSettings,
            child: Text(
              'Settings →',
              style: AppTypography.caption(isDark: isDark).copyWith(
                color: AppColors.emeraldPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HotspotButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool outlined;

  const _HotspotButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.outlined = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: AppRadius.buttonBorder,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: outlined ? Colors.transparent : AppColors.emeraldPrimary,
          border: Border.all(
            color: AppColors.emeraldPrimary,
            width: 1.5,
          ),
          borderRadius: AppRadius.buttonBorder,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 14,
              color: outlined ? AppColors.emeraldPrimary : Colors.white,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                style: AppTypography.caption(isDark: false).copyWith(
                  color: outlined ? AppColors.emeraldPrimary : Colors.white,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

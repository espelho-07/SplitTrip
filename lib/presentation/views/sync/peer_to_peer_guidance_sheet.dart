import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/design_system/motion.dart';
import '../../../core/services/p2p_hardware_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/member_avatar.dart';
import '../../../core/widgets/tactile_pressable.dart';
import '../../../data/services/p2p_sync_service.dart';
import '../../../data/services/sync_service.dart';
import '../../../domain/models/trip.dart';
import '../../widgets/progress/kith_success_toast.dart';

/// Guided Nearby Peer-to-Peer setup & live radar bottom sheet.
///
/// Auto-starts [BleDiscoveryService] advertising & scanning alongside Wi-Fi/Hotspot
/// P2P discovery when opened, displays live Bluetooth, Location, and Wi-Fi/Hotspot
/// readiness checks inside 3 clear setup steps, lists discovered nearby trip mates,
/// and stops BLE cleanly on close unless background mesh was already explicitly active.
class PeerToPeerGuidanceSheet extends StatefulWidget {
  final Trip trip;
  final SyncService syncService;
  final P2PSyncService p2pService;
  final P2PHardwareService? hardwareService;
  final bool? isBackgroundMeshActive;
  final VoidCallback? onSyncCompleted;

  const PeerToPeerGuidanceSheet({
    super.key,
    required this.trip,
    required this.syncService,
    required this.p2pService,
    this.hardwareService,
    this.isBackgroundMeshActive,
    this.onSyncCompleted,
  });

  static Future<void> show(
    BuildContext context, {
    required Trip trip,
    required SyncService syncService,
    required P2PSyncService p2pService,
    P2PHardwareService? hardwareService,
    bool? isBackgroundMeshActive,
    VoidCallback? onSyncCompleted,
  }) {
    HapticHelper.light();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PeerToPeerGuidanceSheet(
        trip: trip,
        syncService: syncService,
        p2pService: p2pService,
        hardwareService: hardwareService,
        isBackgroundMeshActive: isBackgroundMeshActive,
        onSyncCompleted: onSyncCompleted,
      ),
    );
  }

  @override
  State<PeerToPeerGuidanceSheet> createState() =>
      _PeerToPeerGuidanceSheetState();
}

class _PeerToPeerGuidanceSheetState extends State<PeerToPeerGuidanceSheet>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _radarController;
  late final P2PHardwareService _hardwareService;
  late final bool _keepBackgroundMeshOnClose;

  StreamSubscription<List<NearbyPeer>>? _peersSub;
  StreamSubscription<P2PStatus>? _statusSub;
  List<NearbyPeer> _peers = [];
  P2PHardwareStatus _hardwareStatus = const P2PHardwareStatus();
  bool _isSyncing = false;
  bool _hasCompletedSync = false;
  int _syncedExpensesCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();

    _keepBackgroundMeshOnClose =
        widget.isBackgroundMeshActive ?? widget.p2pService.isStarted;
    _hardwareService = widget.hardwareService ?? P2PHardwareService();
    _peers = widget.p2pService.activePeers;

    _peersSub = widget.p2pService.peersStream.listen((peers) {
      if (mounted) {
        setState(() => _peers = peers);
      }
    });
    _statusSub = widget.p2pService.statusStream.listen((_) {
      if (mounted) setState(() {});
    });

    unawaited(_refreshHardwareReadiness());
    unawaited(widget.p2pService.startGuidedDiscovery(targetTripId: widget.trip.id));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.hardwareService == null) {
      try {
        final injected = Provider.of<P2PHardwareService?>(context, listen: false);
        if (injected != null && !identical(injected, _hardwareService)) {
          _hardwareService = injected;
          unawaited(_refreshHardwareReadiness());
        }
      } catch (_) {}
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_refreshHardwareReadiness());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _radarController.dispose();
    _peersSub?.cancel();
    _statusSub?.cancel();
    if (!_keepBackgroundMeshOnClose) {
      unawaited(widget.p2pService.stop());
    }
    super.dispose();
  }

  Future<void> _refreshHardwareReadiness() async {
    final status = await _hardwareService.checkStatus();
    if (mounted) {
      setState(() => _hardwareStatus = status);
    }
  }

  Future<void> _handleEnableBluetooth() async {
    HapticHelper.light();
    await _hardwareService.requestPermissions();
    var status = await _hardwareService.checkStatus();
    if (!status.isBluetoothReady) {
      await _hardwareService.openBluetoothSettings();
      status = await _hardwareService.checkStatus();
    }
    if (mounted) {
      setState(() => _hardwareStatus = status);
    }
    if (status.isBluetoothReady) {
      unawaited(
        widget.p2pService.startGuidedDiscovery(targetTripId: widget.trip.id),
      );
    }
  }

  Future<void> _handleEnableLocation() async {
    HapticHelper.light();
    await _hardwareService.requestPermissions();
    var status = await _hardwareService.checkStatus();
    if (!status.isLocationReady) {
      await _hardwareService.openLocationSettings();
      status = await _hardwareService.checkStatus();
    }
    if (mounted) {
      setState(() => _hardwareStatus = status);
    }
    if (status.isLocationReady) {
      unawaited(
        widget.p2pService.startGuidedDiscovery(targetTripId: widget.trip.id),
      );
    }
  }

  Future<void> _handleOpenWifiSettings() async {
    HapticHelper.light();
    await _hardwareService.openWifiSettings();
    await _refreshHardwareReadiness();
  }

  Future<void> _handleStartNearbySync() async {
    if (_isSyncing) return;
    HapticHelper.medium();
    setState(() => _isSyncing = true);

    try {
      await _refreshHardwareReadiness();
      await widget.p2pService.startGuidedDiscovery(targetTripId: widget.trip.id);
      final res = await widget.p2pService.syncAllNearbyPeers(
        targetTripId: widget.trip.id,
      );
      final totalExchanged = res.operationsSent + res.operationsReceived;
      if (mounted) {
        setState(() {
          _isSyncing = false;
          _hasCompletedSync = true;
          _syncedExpensesCount = totalExchanged;
        });
        if (totalExchanged > 0) {
          HapticHelper.success();
          KithSuccessToast.show(
            context,
            'Synced $totalExchanged expense${totalExchanged == 1 ? '' : 's'} via P2P',
          );
        }
        widget.onSyncCompleted?.call();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reducedMotion = AppMotion.prefersReducedMotion(context);
    if (reducedMotion && _radarController.isAnimating) {
      _radarController.stop();
    } else if (!reducedMotion && !_radarController.isAnimating) {
      _radarController.repeat();
    }

    final sheetBg = isDark ? AppColors.darkSurfaceElevated : AppColors.cardSurface;
    final cardBg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final radarBg = isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;
    final borderColor = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final titleColor = isDark ? Colors.white : AppColors.inkPrimary;
    final secondaryColor =
        isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;

    final currentDeviceId = widget.p2pService.deviceId;
    final tripPeers = _peers
        .where(
          (p) =>
              p.deviceId != currentDeviceId &&
              (p.sharedTripIds.isEmpty || p.sharedTripIds.contains(widget.trip.id)),
        )
        .toList();

    final currentUserName =
        widget.p2pService.storage.getSavedUser()?['displayName']?.toString() ??
            'You';
    final pendingCount =
        widget.syncService.getPendingCountForTrip(widget.trip.id);

    return DraggableScrollableSheet(
      initialChildSize: 0.86,
      minChildSize: 0.55,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x22000000),
                blurRadius: 28,
                offset: Offset(0, -6),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: 10),
                // Top 36x4 drag pill
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : AppColors.borderStrong,
                    borderRadius: BorderRadius.circular(100),
                  ),
                ),
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 14, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Nearby Peer-to-Peer Sync',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                color: titleColor,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Sync expenses directly with trip mates around you—zero internet required.',
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.35,
                                color: secondaryColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TactilePressable(
                        pressedScale: 0.92,
                        semanticsLabel: 'Close',
                        onTap: () => Navigator.of(context).pop(),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: radarBg,
                            border: Border.all(color: borderColor),
                          ),
                          child: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: titleColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    children: [
                      // A. Animated Radar Card (#F7F7F7)
                      _buildRadarCard(
                        radarBg: radarBg,
                        borderColor: borderColor,
                        titleColor: titleColor,
                        secondaryColor: secondaryColor,
                        currentUserName: currentUserName,
                        tripPeers: tripPeers,
                      ),
                      const SizedBox(height: 20),

                      // B. Interactive 3-Step Setup Guide
                      Text(
                        'QUICK SETUP CHECKLIST',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                          color: secondaryColor,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _buildStepCard(
                        stepNumber: 1,
                        title: 'Turn on Bluetooth & Location',
                        instruction:
                            'Both you and your trip mates must enable Bluetooth and Location so Kith can discover each other nearby.',
                        cardBg: cardBg,
                        borderColor: borderColor,
                        titleColor: titleColor,
                        secondaryColor: secondaryColor,
                        trailingContent: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _buildHardwarePill(
                              key: const ValueKey('p2p_enable_bluetooth_btn'),
                              ready: _hardwareStatus.isBluetoothReady,
                              readyLabel: 'Bluetooth Ready',
                              notReadyLabel: 'Bluetooth Off',
                              onEnable: _handleEnableBluetooth,
                              isDark: isDark,
                            ),
                            _buildHardwarePill(
                              key: const ValueKey('p2p_enable_location_btn'),
                              ready: _hardwareStatus.isLocationReady,
                              readyLabel: 'Location Ready',
                              notReadyLabel: 'Location Off',
                              onEnable: _handleEnableLocation,
                              isDark: isDark,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      _buildStepCard(
                        stepNumber: 2,
                        title: 'Connect to the Same Wi-Fi or Mobile Hotspot',
                        instruction:
                            'Turn ON Mobile Hotspot on any one phone and have other trip mates connect to it (or join the same local Wi-Fi). Mobile data does NOT need to be active.',
                        cardBg: cardBg,
                        borderColor: borderColor,
                        titleColor: titleColor,
                        secondaryColor: secondaryColor,
                        trailingContent: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (_hardwareStatus.wifiOrHotspotConnected)
                              _buildStatusChip(
                                label: 'Connected to Local Wi-Fi/Hotspot',
                                color: AppColors.airbnbSuccess,
                                icon: Icons.check_circle_rounded,
                                isDark: isDark,
                              )
                            else ...[
                              _buildStatusChip(
                                label: 'Not on Wi-Fi/Hotspot',
                                color: secondaryColor,
                                icon: Icons.wifi_off_rounded,
                                isDark: isDark,
                              ),
                              TactilePressable(
                                key: const ValueKey('p2p_open_wifi_settings_btn'),
                                pressedScale: 0.96,
                                onTap: _handleOpenWifiSettings,
                                child: Text(
                                  'Open Wi-Fi Settings',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.rauschPrimary,
                                    decoration: TextDecoration.underline,
                                    decorationColor: AppColors.rauschPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      _buildStepCard(
                        stepNumber: 3,
                        title: 'Keep Kith Open Within 10 Meters',
                        instruction:
                            "Ask your trip mates to open this same trip and tap 'Continue with Peer-to-Peer'. Expenses will merge automatically without duplicates.",
                        cardBg: cardBg,
                        borderColor: borderColor,
                        titleColor: titleColor,
                        secondaryColor: secondaryColor,
                      ),
                      const SizedBox(height: 20),

                      // C. Live Discovered Peers & Sync Progress List
                      Row(
                        children: [
                          Text(
                            'NEARBY TRIP MATES (${tripPeers.length})',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.7,
                              color: secondaryColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (tripPeers.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: radarBg,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: borderColor),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.radar_rounded,
                                size: 22,
                                color: secondaryColor,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'Waiting for nearby trip mates to open this trip...',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: secondaryColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Container(
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: borderColor),
                          ),
                          child: Column(
                            children: List.generate(tripPeers.length, (i) {
                              final peer = tripPeers[i];
                              final statusText = _peerStatusLabel(
                                peer,
                                pendingCount,
                              );
                              final isUpToDate = statusText == 'Up to date ✓';
                              return Column(
                                children: [
                                  if (i > 0)
                                    Divider(height: 1, color: borderColor),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 12,
                                    ),
                                    child: Row(
                                      children: [
                                        MemberAvatar(
                                          name: peer.displayName,
                                          size: 38,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                peer.displayName,
                                                style: TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: titleColor,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                peer.isBleOnly
                                                    ? 'Discovered via Bluetooth LE'
                                                    : 'Local Wi-Fi / Hotspot ready',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: secondaryColor,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          statusText,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: isUpToDate
                                                ? (isDark
                                                    ? AppColors.positiveGreenDark
                                                    : AppColors.airbnbSuccess)
                                                : AppColors.rauschPrimary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }),
                          ),
                        ),
                    ],
                  ),
                ),

                // Bottom Primary Button
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                  decoration: BoxDecoration(
                    color: sheetBg,
                    border: Border(top: BorderSide(color: borderColor)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TactilePressable(
                          pressedScale: 0.98,
                          semanticsLabel:
                              _hasCompletedSync ? 'Done' : 'Start Nearby Sync',
                          onTap: _isSyncing
                              ? null
                              : (_hasCompletedSync
                                  ? () => Navigator.of(context).pop()
                                  : _handleStartNearbySync),
                          child: Container(
                            height: 50,
                            decoration: BoxDecoration(
                              color: AppColors.rauschPrimary,
                              borderRadius: BorderRadius.circular(100),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x280F172A),
                                  blurRadius: 12,
                                  offset: Offset(0, 4),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: _isSyncing
                                ? const KithBouncingDotsLoader(
                                    dotColor: Colors.white,
                                    elevatedPill: false,
                                    dotSize: 6,
                                    spacing: 5,
                                    padding: EdgeInsets.zero,
                                  )
                                : Text(
                                    _hasCompletedSync
                                        ? 'Done'
                                        : 'Start Nearby Sync',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildRadarCard({
    required Color radarBg,
    required Color borderColor,
    required Color titleColor,
    required Color secondaryColor,
    required String currentUserName,
    required List<NearbyPeer> tripPeers,
  }) {
    final bool hasPeers = tripPeers.isNotEmpty;
    final Color ringBase = (_hasCompletedSync || hasPeers)
        ? AppColors.airbnbSuccess
        : AppColors.rauschPrimary;

    final String headline;
    if (_hasCompletedSync && _syncedExpensesCount > 0) {
      headline =
          'Synced $_syncedExpensesCount expense${_syncedExpensesCount == 1 ? '' : 's'} seamlessly';
    } else if (_hasCompletedSync) {
      headline = hasPeers
          ? 'Found ${tripPeers.length} trip mate${tripPeers.length == 1 ? '' : 's'} nearby!'
          : 'Nearby discovery active';
    } else if (hasPeers) {
      headline =
          'Found ${tripPeers.length} trip mate${tripPeers.length == 1 ? '' : 's'} nearby!';
    } else {
      headline = 'Scanning for nearby trip mates...';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      decoration: BoxDecoration(
        color: radarBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Column(
        children: [
          SizedBox(
            height: 112,
            width: 112,
            child: AnimatedBuilder(
              animation: _radarController,
              builder: (_, _) {
                final v = _radarController.value;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    _buildPulseRing(ringBase, v, 56, 108),
                    _buildPulseRing(ringBase, (v + 0.5) % 1.0, 56, 108),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                        border: Border.all(
                          color: ringBase.withValues(alpha: 0.45),
                          width: 2,
                        ),
                      ),
                      child: MemberAvatar(
                        name: currentUserName,
                        size: 46,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Text(
            headline,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _isSyncing
                ? 'Merging trip expenses cleanly without duplicates...'
                : 'Bluetooth Low Energy + Local Wi-Fi/Hotspot',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: secondaryColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPulseRing(Color color, double t, double minSize, double maxSize) {
    final size = minSize + (maxSize - minSize) * t;
    final opacity = (1.0 - t).clamp(0.0, 1.0) * 0.35;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: opacity * 0.3),
        border: Border.all(
          color: color.withValues(alpha: opacity),
          width: 1.5,
        ),
      ),
    );
  }

  Widget _buildStepCard({
    required int stepNumber,
    required String title,
    required String instruction,
    required Color cardBg,
    required Color borderColor,
    required Color titleColor,
    required Color secondaryColor,
    Widget? trailingContent,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.inkPrimary,
            ),
            alignment: Alignment.center,
            child: Text(
              '$stepNumber',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  instruction,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.38,
                    color: secondaryColor,
                  ),
                ),
                if (trailingContent != null) ...[
                  const SizedBox(height: 10),
                  trailingContent,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHardwarePill({
    required Key key,
    required bool ready,
    required String readyLabel,
    required String notReadyLabel,
    required VoidCallback onEnable,
    required bool isDark,
  }) {
    if (ready) {
      return _buildStatusChip(
        label: readyLabel,
        color: AppColors.airbnbSuccess,
        icon: Icons.check_circle_rounded,
        isDark: isDark,
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            notReadyLabel,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary,
            ),
          ),
          const SizedBox(width: 8),
          TactilePressable(
            key: key,
            pressedScale: 0.94,
            onTap: onEnable,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.inkPrimary,
                borderRadius: BorderRadius.circular(100),
              ),
              child: const Text(
                'Enable',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusChip({
    required String label,
    required Color color,
    required IconData icon,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.16 : 0.1),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  String _peerStatusLabel(NearbyPeer peer, int pendingLocalCount) {
    if (peer.isSyncing || _isSyncing) {
      if (pendingLocalCount > 0) {
        return 'Exchanging $pendingLocalCount expense${pendingLocalCount == 1 ? '' : 's'}...';
      }
      return 'Connecting...';
    }
    if (peer.lastSyncedAt != null) {
      return 'Up to date ✓';
    }
    return 'Connecting...';
  }
}

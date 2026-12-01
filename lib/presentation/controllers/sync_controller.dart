import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/config/feature_flags.dart';
import '../../core/network/api_client.dart';
import '../../core/services/connectivity_service.dart';
import '../../core/services/p2p_hardware_service.dart';
import '../../core/utils/haptic_feedback_helper.dart';
import '../../core/widgets/offline_sync_choice_dialog.dart';
import '../../data/services/p2p_sync_service.dart';
import '../../data/services/sync_service.dart';
import '../../domain/models/trip.dart';
import '../views/sync/peer_to_peer_guidance_sheet.dart';
import '../widgets/progress/kith_success_toast.dart';

/// Outcome of executing [SyncController.handleSyncNowTap].
enum SmartSyncBranch {
  cloudSynced,
  keptLocally,
  openedPeerToPeer,
}

/// Smart Connectivity-Aware Sync Gate controller.
///
/// Always performs a real 2s server reachability probe when the user taps
/// `"Sync Now"` — immediately syncing with the cloud when reachable, or offering
/// the offline Peer-to-Peer guided walkthrough when offline.
class SyncController extends ChangeNotifier {
  bool _isProbingOrSyncing = false;
  bool get isProbingOrSyncing => _isProbingOrSyncing;

  Future<SmartSyncBranch> handleSyncNowTap(
    BuildContext context, {
    required Trip trip,
    SyncService? syncService,
    P2PSyncService? p2pService,
    ConnectivityService? connectivityService,
    ApiClient? apiClient,
    P2PHardwareService? hardwareService,
    Future<void> Function()? onCloudPull,
    VoidCallback? onSyncCompleted,
  }) async {
    if (_isProbingOrSyncing) return SmartSyncBranch.keptLocally;

    final resolvedSync =
        syncService ?? Provider.of<SyncService>(context, listen: false);
    final resolvedP2P =
        p2pService ?? Provider.of<P2PSyncService>(context, listen: false);
    final resolvedConn = connectivityService ??
        ConnectivityService.maybeOf(context);
    final resolvedApi = apiClient ??
        _tryRead<ApiClient>(context) ??
        resolvedConn?.apiClient;

    HapticHelper.light();
    _isProbingOrSyncing = true;
    notifyListeners();

    bool isReachable = false;
    try {
      if (resolvedConn != null) {
        isReachable = await resolvedConn.probeServerReachability(
          timeout: const Duration(seconds: 2),
        );
      } else if (resolvedApi != null) {
        isReachable = await resolvedApi.checkServerReachability(
          timeout: const Duration(seconds: 2),
        );
      }
    } catch (_) {
      isReachable = false;
    }

    if (isReachable) {
      try {
        resolvedConn?.reportConnectivity(true);
        resolvedSync.handleConnectivityChange(true);
        if (resolvedApi != null) {
          await resolvedSync.flushQueue(resolvedApi, force: true);
        }
        if (onCloudPull != null) {
          await onCloudPull();
        }
      } finally {
        _isProbingOrSyncing = false;
        notifyListeners();
      }

      if (context.mounted) {
        HapticHelper.success();
        KithSuccessToast.show(context, 'Synced with cloud');
        onSyncCompleted?.call();
      }
      return SmartSyncBranch.cloudSynced;
    }

    // Branch B: Internet is NOT available
    resolvedConn?.reportConnectivity(false);
    resolvedSync.handleConnectivityChange(false);
    _isProbingOrSyncing = false;
    notifyListeners();

    if (!context.mounted) return SmartSyncBranch.keptLocally;

    final choice = await OfflineSyncChoiceDialog.show(context);
    if (choice == OfflineSyncChoice.continueWithP2P && context.mounted) {
      final bleActiveInFlags =
          FeatureFlags.readOrDefault(context).enableBleMeshSync;
      await PeerToPeerGuidanceSheet.show(
        context,
        trip: trip,
        syncService: resolvedSync,
        p2pService: resolvedP2P,
        hardwareService: hardwareService,
        isBackgroundMeshActive: bleActiveInFlags && resolvedP2P.isStarted,
        onSyncCompleted: onSyncCompleted,
      );
      return SmartSyncBranch.openedPeerToPeer;
    }

    return SmartSyncBranch.keptLocally;
  }

  T? _tryRead<T>(BuildContext context) {
    try {
      return Provider.of<T>(context, listen: false);
    } catch (_) {
      return null;
    }
  }
}

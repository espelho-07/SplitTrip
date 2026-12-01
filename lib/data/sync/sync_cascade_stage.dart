/// Represents the current stage of the 4-layer cascade offline sync pipeline.
///
/// For trips with 2+ real devices/accounts, the orchestrator progresses:
/// idle → layer1Ble → layer2NearbyLan → needsLocalNetworkAction → layer4Qr
/// At any point it may jump to [synced] when cloud flush completes.
///
/// For Solo / Virtual-Only trips (`hasOtherRealDevices == false`), all nearby
/// P2P layers (BLE, LAN/Nearby, Hotspot, QR) are bypassed and sync routes solely
/// through cloud backup ([cloudBackupOnly] when offline, [synced] when online).
enum SyncCascadeStage {
  /// No sync activity in progress (online or no pending mutations).
  idle,

  /// Solo / Virtual-Only trip offline: saved locally, queued solely for cloud backup.
  cloudBackupOnly,

  /// Layer 1: Silently advertising/scanning BLE for trip mates.
  layer1Ble,

  /// Layer 2: Attempting high-speed mDNS/LAN or Nearby Connections auto-sync.
  layer2NearbyLan,

  /// Layer 2 timed out / BLE failed — inline guidance card should be shown.
  /// This triggers the [InlineNearbySyncCard] in TripDetailView.
  needsLocalNetworkAction,

  /// Layer 4: QR code share/scan sheet is active.
  layer4Qr,

  /// All pending mutations have been flushed (via any layer or cloud).
  synced,
}

extension SyncCascadeStageX on SyncCascadeStage {
  bool get isActive =>
      this == SyncCascadeStage.layer1Ble ||
      this == SyncCascadeStage.layer2NearbyLan;

  bool get needsUserGuidance =>
      this == SyncCascadeStage.needsLocalNetworkAction;

  bool get isQrActive => this == SyncCascadeStage.layer4Qr;

  bool get isCloudBackupOnly => this == SyncCascadeStage.cloudBackupOnly;
}

import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

/// Live local device hardware readiness snapshot for guided Nearby P2P sync.
@immutable
class P2PHardwareStatus {
  final bool bluetoothSupported;
  final bool bluetoothEnabled;
  final bool hasBluetoothPermissions;
  final bool locationEnabled;
  final bool hasLocationPermission;
  final bool wifiOrHotspotConnected;

  const P2PHardwareStatus({
    this.bluetoothSupported = false,
    this.bluetoothEnabled = false,
    this.hasBluetoothPermissions = false,
    this.locationEnabled = false,
    this.hasLocationPermission = false,
    this.wifiOrHotspotConnected = false,
  });

  bool get isBluetoothReady => bluetoothEnabled && hasBluetoothPermissions;
  bool get isLocationReady => locationEnabled && hasLocationPermission;
  bool get isWifiOrHotspotReady => wifiOrHotspotConnected;
  bool get isAllReady =>
      isBluetoothReady && isLocationReady && isWifiOrHotspotReady;

  factory P2PHardwareStatus.fromMap(Map<dynamic, dynamic> map) {
    return P2PHardwareStatus(
      bluetoothSupported: map['bluetoothSupported'] == true,
      bluetoothEnabled: map['bluetoothEnabled'] == true,
      hasBluetoothPermissions: map['hasBluetoothPermissions'] == true,
      locationEnabled: map['locationEnabled'] == true,
      hasLocationPermission: map['hasLocationPermission'] == true,
      wifiOrHotspotConnected: map['wifiOrHotspotConnected'] == true,
    );
  }

  P2PHardwareStatus copyWith({
    bool? bluetoothSupported,
    bool? bluetoothEnabled,
    bool? hasBluetoothPermissions,
    bool? locationEnabled,
    bool? hasLocationPermission,
    bool? wifiOrHotspotConnected,
  }) {
    return P2PHardwareStatus(
      bluetoothSupported: bluetoothSupported ?? this.bluetoothSupported,
      bluetoothEnabled: bluetoothEnabled ?? this.bluetoothEnabled,
      hasBluetoothPermissions:
          hasBluetoothPermissions ?? this.hasBluetoothPermissions,
      locationEnabled: locationEnabled ?? this.locationEnabled,
      hasLocationPermission:
          hasLocationPermission ?? this.hasLocationPermission,
      wifiOrHotspotConnected:
          wifiOrHotspotConnected ?? this.wifiOrHotspotConnected,
    );
  }
}

/// Checks Bluetooth, Location, P2P permissions, and local Wi-Fi/Hotspot status,
/// and invokes native runtime permission prompts or OS settings pages safely.
class P2PHardwareService {
  static const MethodChannel _channel =
      MethodChannel('com.nirniq.kith/ble_discovery');

  final Future<P2PHardwareStatus> Function()? checkStatusOverride;
  final Future<void> Function()? requestPermissionsOverride;
  final Future<void> Function()? openBluetoothSettingsOverride;
  final Future<void> Function()? openLocationSettingsOverride;
  final Future<void> Function()? openWifiSettingsOverride;

  P2PHardwareService({
    this.checkStatusOverride,
    this.requestPermissionsOverride,
    this.openBluetoothSettingsOverride,
    this.openLocationSettingsOverride,
    this.openWifiSettingsOverride,
  });

  static P2PHardwareService ofOrDefault(BuildContext context) {
    try {
      return Provider.of<P2PHardwareService?>(context, listen: false) ??
          P2PHardwareService();
    } catch (_) {
      return P2PHardwareService();
    }
  }

  /// Queries live Bluetooth, Location, and Wi-Fi/Hotspot readiness.
  Future<P2PHardwareStatus> checkStatus() async {
    final override = checkStatusOverride;
    if (override != null) {
      return override();
    }

    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getHardwareStatus',
      );
      if (raw != null) {
        return P2PHardwareStatus.fromMap(raw);
      }
    } catch (_) {}

    // Fallback check via permission_handler if platform channel is unavailable
    bool hasBt = false;
    bool hasLoc = false;
    try {
      final scan = await Permission.bluetoothScan.isGranted;
      final adv = await Permission.bluetoothAdvertise.isGranted;
      final conn = await Permission.bluetoothConnect.isGranted;
      hasBt = scan && adv && conn;
    } catch (_) {}
    try {
      hasLoc = await Permission.locationWhenInUse.isGranted;
    } catch (_) {}

    return P2PHardwareStatus(
      hasBluetoothPermissions: hasBt,
      hasLocationPermission: hasLoc,
    );
  }

  /// Requests Bluetooth (Scan/Advertise/Connect) and fine Location permissions.
  Future<void> requestPermissions() async {
    final override = requestPermissionsOverride;
    if (override != null) {
      await override();
      return;
    }

    try {
      await [
        Permission.bluetoothScan,
        Permission.bluetoothAdvertise,
        Permission.bluetoothConnect,
        Permission.locationWhenInUse,
      ].request();
    } catch (_) {}

    try {
      await _channel.invokeMethod('requestP2PPermissions');
    } catch (_) {}
  }

  Future<void> openBluetoothSettings() async {
    final override = openBluetoothSettingsOverride;
    if (override != null) {
      await override();
      return;
    }
    try {
      await _channel.invokeMethod('openBluetoothSettings');
    } catch (_) {
      try {
        await openAppSettings();
      } catch (_) {}
    }
  }

  Future<void> openLocationSettings() async {
    final override = openLocationSettingsOverride;
    if (override != null) {
      await override();
      return;
    }
    try {
      await _channel.invokeMethod('openLocationSettings');
    } catch (_) {
      try {
        await openAppSettings();
      } catch (_) {}
    }
  }

  Future<void> openWifiSettings() async {
    final override = openWifiSettingsOverride;
    if (override != null) {
      await override();
      return;
    }
    try {
      await _channel.invokeMethod('openWifiSettings');
    } catch (_) {
      try {
        await openAppSettings();
      } catch (_) {}
    }
  }
}

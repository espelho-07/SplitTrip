import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../state/v3_social_controller.dart';

/// Bridges Kith v3 live trip & footprint telemetry to Android AppWidgets
/// via SharedPreferences + `com.nirniq.kith/widgets` MethodChannel.
class V3WidgetSyncService {
  static const MethodChannel _channel = MethodChannel('com.nirniq.kith/widgets');
  static const String snapshotPrefsKey = 'kith_v3_widget_snapshot';

  const V3WidgetSyncService._();

  static Future<void> syncFromController(V3SocialController controller) async {
    try {
      final activeTrip = controller.activeUpcomingTrip;
      final balanceInPaise = activeTrip != null
          ? controller.currentUserNetPaiseForTrip(activeTrip)
          : 0;
      final visitedCount = controller.footprintPins.isNotEmpty
          ? controller.footprintPins.length
          : controller.trips.map((t) => t.name).toSet().length;

      final lastSpot = controller.allPosts.isNotEmpty
          ? controller.allPosts.first.destinationName
          : (activeTrip?.name ?? 'Goa');

      final daysToGo = activeTrip != null
          ? activeTrip.startedAt.difference(DateTime.now()).inDays
          : 0;
      final countdownLabel = activeTrip == null
          ? 'Plan next trip'
          : (daysToGo > 0 ? 'In $daysToGo days' : 'Live now');

      final payload = <String, dynamic>{
        'activeTripId': activeTrip?.id ?? '',
        'activeTripName': activeTrip?.name ?? 'Goa Trip',
        'activeTripDates': activeTrip != null
            ? '${activeTrip.startedAt.day}–${activeTrip.startedAt.day + 3} Dec'
            : '12–15 Dec',
        'activeTripEmoji': activeTrip?.emoji ?? '🏖️',
        'netBalanceInPaise': balanceInPaise,
        'visitedCitiesCount': visitedCount,
        'countdownLabel': countdownLabel,
        'lastPinnedSpot': lastSpot,
        'updatedAt': DateTime.now().toIso8601String(),
      };

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(snapshotPrefsKey, jsonEncode(payload));
      await _channel.invokeMethod<bool>('updateWidgets');
    } catch (e) {
      debugPrint('[V3WidgetSyncService] syncFromController notice: $e');
    }
  }

  static Future<bool> isPinningSupported() async {
    try {
      final supported = await _channel.invokeMethod<bool>('isPinningSupported');
      return supported ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestPinWidget(String type) async {
    try {
      final pinned = await _channel.invokeMethod<bool>(
        'requestPinWidget',
        <String, dynamic>{'type': type},
      );
      return pinned ?? false;
    } catch (_) {
      return false;
    }
  }
}

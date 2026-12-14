import 'dart:async';
import 'package:flutter/foundation.dart';
import 'location_service.dart';

/// Immutable snapshot of background-captured expense timestamp and venue.
class BackgroundExpenseContext {
  final DateTime timestamp;
  final String? locationName;
  final double? latitude;
  final double? longitude;

  const BackgroundExpenseContext({
    required this.timestamp,
    this.locationName,
    this.latitude,
    this.longitude,
  });
}

/// Silently captures exact DateTime + optional GPS/venue name in the background
/// so AddExpenseView stays uncluttered and saving an expense is never blocked.
class BackgroundExpenseContextService {
  static final BackgroundExpenseContextService _defaultInstance =
      BackgroundExpenseContextService();
  static BackgroundExpenseContextService? _testOverride;

  static BackgroundExpenseContextService get instance =>
      _testOverride ?? _defaultInstance;

  @visibleForTesting
  static void setInstanceForTesting(BackgroundExpenseContextService? override) {
    _testOverride = override;
  }

  final Future<BackgroundExpenseContext> Function(Duration timeout)?
      _captureOverride;

  BackgroundExpenseContextService({
    Future<BackgroundExpenseContext> Function(Duration timeout)?
        captureOverride,
  }) : _captureOverride = captureOverride;

  Future<BackgroundExpenseContext> captureContext({
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    final now = DateTime.now();
    if (_captureOverride != null) {
      try {
        return await _captureOverride(timeout).timeout(
          timeout,
          onTimeout: () => BackgroundExpenseContext(timestamp: now),
        );
      } catch (_) {
        return BackgroundExpenseContext(timestamp: now);
      }
    }

    try {
      final result = await LocationService()
          .getCurrentPlaceWithCoords()
          .timeout(timeout);
      return BackgroundExpenseContext(
        timestamp: now,
        locationName: result.placeName,
        latitude: result.latitude,
        longitude: result.longitude,
      );
    } catch (_) {
      return BackgroundExpenseContext(timestamp: now);
    }
  }
}

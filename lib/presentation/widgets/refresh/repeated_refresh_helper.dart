import 'package:flutter/foundation.dart';

enum RefreshContextKey {
  tripDetail,
  tripsHome,
  paymentsHistory,
  profileNotifications,
}

/// Detects repeated pull-to-refresh gestures (2+ within 12 seconds) on a screen
/// and enforces a 15-minute cooldown so context-aware cartoon helpers never spam.
class RepeatedRefreshHelperTracker {
  static const Duration triggerWindow = Duration(seconds: 12);
  static const Duration cooldownDuration = Duration(minutes: 15);

  static final RepeatedRefreshHelperTracker _instance =
      RepeatedRefreshHelperTracker();
  static RepeatedRefreshHelperTracker get instance => _instance;

  final Map<RefreshContextKey, List<DateTime>> _refreshHistory = {};
  final Map<RefreshContextKey, DateTime> _lastTriggeredAt = {};

  @visibleForTesting
  DateTime Function()? nowProvider;

  bool recordRefreshAndShouldShowHelper(
    RefreshContextKey key, {
    DateTime? now,
  }) {
    final ts = now ?? (nowProvider?.call() ?? DateTime.now());
    final lastTriggered = _lastTriggeredAt[key];
    if (lastTriggered != null &&
        ts.difference(lastTriggered) < cooldownDuration) {
      return false;
    }

    final list = _refreshHistory.putIfAbsent(key, () => <DateTime>[]);
    list.removeWhere((t) => ts.difference(t) > triggerWindow);
    list.add(ts);

    if (list.length >= 2) {
      list.clear();
      _lastTriggeredAt[key] = ts;
      return true;
    }
    return false;
  }

  @visibleForTesting
  void reset() {
    _refreshHistory.clear();
    _lastTriggeredAt.clear();
    nowProvider = null;
  }
}

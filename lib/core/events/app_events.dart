/// Typed application-level event hierarchy for cross-ViewModel reactive state sync.
///
/// Emitted by repositories after successful local mutations so ViewModels
/// can refresh without polling or tight coupling.
library;

import '../../domain/models/expense.dart';
import '../../domain/models/trip.dart';

/// Base event class — all events carry a creation timestamp.
abstract class AppEvent {
  final DateTime timestamp;
  AppEvent() : timestamp = DateTime.now();
}

/// Emitted after a new expense is successfully persisted locally.
class ExpenseCreatedEvent extends AppEvent {
  final String tripId;
  final Expense expense;
  ExpenseCreatedEvent({required this.tripId, required this.expense});
}

/// Emitted after an existing expense is updated locally.
class ExpenseUpdatedEvent extends AppEvent {
  final String tripId;
  final Expense expense;
  ExpenseUpdatedEvent({required this.tripId, required this.expense});
}

/// Emitted after an expense is soft-deleted locally.
class ExpenseDeletedEvent extends AppEvent {
  final String tripId;
  final String expenseId;
  ExpenseDeletedEvent({required this.tripId, required this.expenseId});
}

/// Emitted after a new trip is created and locally persisted.
class TripCreatedEvent extends AppEvent {
  final Trip trip;
  TripCreatedEvent({required this.trip});
}

/// Emitted after a trip is successfully joined and locally persisted.
class TripJoinedEvent extends AppEvent {
  final Trip trip;
  TripJoinedEvent({required this.trip});
}

/// Emitted after an existing trip's metadata or membership is updated locally.
class TripUpdatedEvent extends AppEvent {
  final Trip trip;
  TripUpdatedEvent({required this.trip});
}

/// Emitted after a settlement is recorded locally.
class SettlementRecordedEvent extends AppEvent {
  final String tripId;
  SettlementRecordedEvent({required this.tripId});
}

/// Emitted after background outbox flush completes for one or more offline changes.
class OutboxSyncedEvent extends AppEvent {
  final int syncedCount;
  OutboxSyncedEvent({required this.syncedCount});
}

/// Emitted after nearby P2P/BLE mesh exchange applies remote trip updates.
class MeshSyncCompletedEvent extends AppEvent {
  final String tripId;
  final int appliedCount;
  MeshSyncCompletedEvent({required this.tripId, required this.appliedCount});
}

/// Emitted when a trip is permanently deleted by its creator (locally or via remote sync).
class TripDeletedEvent extends AppEvent {
  final String tripId;
  final String? deletedBy;
  TripDeletedEvent({required this.tripId, this.deletedBy});
}

/// Emitted when expired completed-trip notifications are purged.
class NotificationsPurgedEvent extends AppEvent {
  final int purgedCount;
  NotificationsPurgedEvent({required this.purgedCount});
}

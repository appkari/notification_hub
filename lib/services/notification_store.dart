import '../database/app_database.dart';
import '../models/message_key.dart' show MessageKey;

abstract class NotificationStore {
  Future<List<Notification>> getAllNotifications();

  /// Adds an active row, or rewrites the stored one when [entry] has a row id
  /// that exists already. Active rows are told apart by row id, never by
  /// package and id: an app can reuse an id for another message.
  Future<void> insertNotification(NotificationsCompanion entry);

  /// Deletes one active row; other rows of the same package and id stay.
  Future<void> deleteNotificationRow(int rowId);

  Future<void> clearNotifications();

  Future<List<NotificationHistoryData>> getAllHistory();

  Future<void> insertHistory(NotificationHistoryCompanion entry);

  Future<void> deleteHistory(String packageName, String id);

  Future<void> clearHistory();

  Future<void> deleteHistoryOlderThan(DateTime cutoff);

  /// Deletes older, unsaved history with per-app rules in one transaction.
  /// Apps in [overrideCutoffs] use their own cutoff (null keeps everything);
  /// all other apps use [defaultCutoff] (null keeps everything).
  Future<void> pruneHistory({
    DateTime? defaultCutoff,
    Map<String, DateTime?> overrideCutoffs,
  });

  Future<List<Notification>> getPaginatedNotifications(int offset, int limit);

  /// Sets the saved flag on the active and history rows for this package+id.
  /// An app can reuse an id; see [MessageStore] to target one message.
  Future<void> setSaved(String packageName, String id, bool saved);

  /// Moves [entries] back to the active table as new rows and removes the
  /// history row of each message (see [MessageKey]), in one transaction. A
  /// message that is active already is not added again.
  Future<void> restoreFromHistory(List<NotificationsCompanion> entries);
}

/// Optional capability of a store: add history rows from a backup in one
/// transaction. Kept apart from [NotificationStore] so simple stores need not
/// implement it; the provider falls back to plain inserts for those.
abstract interface class HistoryImporter {
  /// Adds [entries] to history without touching rows that already exist (in
  /// history or in the active table) for the same package and id. Returns how
  /// many were added.
  Future<int> importHistory(List<NotificationHistoryCompanion> entries);
}

/// Optional capability of a store: act on one message when an app has reused
/// an id. [NotificationStore.setSaved] and [NotificationStore.deleteHistory]
/// act on every row of a package and id; these two act on the one message
/// named by [MessageKey]. The provider falls back to the package and id
/// methods for stores without it.
abstract interface class MessageStore {
  /// Sets the saved flag on this message only (active row or history row).
  Future<void> setMessageSaved(MessageKey key, bool saved);

  /// Deletes this message from history; other messages with the same package
  /// and id stay.
  Future<void> deleteHistoryMessage(MessageKey key);
}

/// Optional capability of a store: keep the snooze and quiet-hours hold of an
/// active row with the row itself (columns `snoozed_until`, `held_until`), so
/// a crash cannot leave them out of step with the messages. Stores without it
/// keep both in SharedPreferences (the schema 9 way); the provider falls back
/// to that.
abstract interface class DeadlineStore {
  /// Sets (epoch millis) or clears (null) the snooze of these row ids.
  Future<void> setSnoozes(Map<int, int?> changes);

  /// Sets (epoch millis) or clears (null) the quiet-hours hold of these rows.
  Future<void> setHolds(Map<int, int?> changes);
}

/// Optional capability of a store: search messages in the database instead of
/// in memory.
abstract interface class MessageSearch {
  /// Active messages whose title, text or app name contain [query].
  Future<List<Notification>> searchNotifications(String query, {int limit});

  /// Archived messages (history) matching [query] the same way.
  Future<List<NotificationHistoryData>> searchHistory(
    String query, {
    int limit,
  });
}

class DriftNotificationStore
    implements
        NotificationStore,
        HistoryImporter,
        MessageStore,
        DeadlineStore,
        MessageSearch {
  DriftNotificationStore([AppDatabase? database])
    : _database = database ?? AppDatabase();

  final AppDatabase _database;

  @override
  Future<void> clearHistory() => _database.clearHistory();

  @override
  Future<void> clearNotifications() => _database.clearNotifications();

  @override
  Future<void> deleteHistory(String packageName, String id) =>
      _database.deleteHistory(packageName, id);

  @override
  Future<void> deleteHistoryOlderThan(DateTime cutoff) =>
      _database.deleteHistoryOlderThan(cutoff);

  @override
  Future<void> pruneHistory({
    DateTime? defaultCutoff,
    Map<String, DateTime?> overrideCutoffs = const {},
  }) => _database.pruneHistory(
    defaultCutoff: defaultCutoff,
    overrideCutoffs: overrideCutoffs,
  );

  @override
  Future<void> deleteNotificationRow(int rowId) =>
      _database.deleteNotificationRow(rowId);

  @override
  Future<List<NotificationHistoryData>> getAllHistory() =>
      _database.getAllHistory();

  @override
  Future<List<Notification>> getAllNotifications() =>
      _database.getAllNotifications();

  @override
  Future<List<Notification>> getPaginatedNotifications(int offset, int limit) =>
      _database.getPaginatedNotifications(offset, limit);

  @override
  Future<void> insertHistory(NotificationHistoryCompanion entry) =>
      _database.insertHistory(entry);

  @override
  Future<void> insertNotification(NotificationsCompanion entry) =>
      _database.insertNotification(entry);

  @override
  Future<void> setSaved(String packageName, String id, bool saved) =>
      _database.setSaved(packageName, id, saved);

  @override
  Future<void> setMessageSaved(MessageKey key, bool saved) =>
      _database.setMessageSaved(key, saved);

  @override
  Future<void> deleteHistoryMessage(MessageKey key) =>
      _database.deleteHistoryMessage(key);

  @override
  Future<int> importHistory(List<NotificationHistoryCompanion> entries) =>
      _database.importHistory(entries);

  @override
  Future<void> restoreFromHistory(List<NotificationsCompanion> entries) =>
      _database.restoreFromHistory(entries);

  @override
  Future<void> setSnoozes(Map<int, int?> changes) =>
      _database.setSnoozes(changes);

  @override
  Future<void> setHolds(Map<int, int?> changes) => _database.setHolds(changes);

  @override
  Future<List<Notification>> searchNotifications(
    String query, {
    int limit = 500,
  }) => _database.searchNotifications(query, limit: limit);

  @override
  Future<List<NotificationHistoryData>> searchHistory(
    String query, {
    int limit = 500,
  }) => _database.searchHistory(query, limit: limit);
}

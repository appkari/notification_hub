import '../database/app_database.dart';

abstract class NotificationStore {
  Future<List<Notification>> getAllNotifications();

  Future<void> insertNotification(NotificationsCompanion entry);

  Future<void> deleteNotification(String packageName, String id);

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
  Future<void> setSaved(String packageName, String id, bool saved);

  /// Moves [entries] back to the active table and removes the history rows
  /// with the same package and id, in one transaction.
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

class DriftNotificationStore implements NotificationStore, HistoryImporter {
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
  Future<void> deleteNotification(String packageName, String id) =>
      _database.deleteNotification(packageName, id);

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
  Future<int> importHistory(List<NotificationHistoryCompanion> entries) =>
      _database.importHistory(entries);

  @override
  Future<void> restoreFromHistory(List<NotificationsCompanion> entries) =>
      _database.restoreFromHistory(entries);
}

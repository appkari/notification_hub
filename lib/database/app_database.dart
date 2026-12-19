import 'package:drift/drift.dart';
import 'package:drift/native.dart' show NativeDatabase;
import 'package:path/path.dart' as p show join;
import 'package:path_provider/path_provider.dart'
    show getApplicationDocumentsDirectory;
import 'dart:io' show File;

part 'app_database.g.dart';

class Notifications extends Table {
  TextColumn get id => text()();
  TextColumn get packageName => text()();
  TextColumn get appName => text()();
  TextColumn get title => text()();
  TextColumn get body => text()();
  DateTimeColumn get timestamp => dateTime()();
  TextColumn get iconData => text().nullable()();
  BoolColumn get isRemoved => boolean().withDefault(const Constant(false))();
  TextColumn get key => text().nullable()();
  BoolColumn get hasContentIntent =>
      boolean().withDefault(const Constant(false))();
  TextColumn get channelId => text().nullable()();
  TextColumn get channelName => text().nullable()();

  /// Bookmarked by the user. Saved rows survive history pruning and clearing.
  BoolColumn get saved => boolean().withDefault(const Constant(false))();

  /// Identity is the app plus its Android id: ids are not unique across apps.
  @override
  Set<Column> get primaryKey => {packageName, id};
}

class NotificationHistory extends Table {
  TextColumn get id => text()();
  TextColumn get packageName => text()();
  TextColumn get appName => text()();
  TextColumn get title => text()();
  TextColumn get body => text()();
  DateTimeColumn get timestamp => dateTime()();
  TextColumn get iconData => text().nullable()();
  BoolColumn get isRemoved => boolean().withDefault(const Constant(false))();
  TextColumn get key => text().nullable()();
  BoolColumn get hasContentIntent =>
      boolean().withDefault(const Constant(false))();
  TextColumn get channelId => text().nullable()();
  TextColumn get channelName => text().nullable()();

  /// When the entry was moved to history. Retention counts from here, not from
  /// the time the notification was posted. Null only for rows written before
  /// schema 6 on a path that did not backfill; readers fall back to timestamp.
  DateTimeColumn get archivedAt => dateTime().nullable()();

  /// Bookmarked by the user. Saved rows survive history pruning and clearing.
  BoolColumn get saved => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {packageName, id};
}

@DriftDatabase(tables: [Notifications, NotificationHistory])
class AppDatabase extends _$AppDatabase {
  AppDatabase({QueryExecutor? executor}) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
      // Fresh installs need the same indexes the upgrade path adds.
      await _createIndexes(m);
      await _createArchivedIndex(m);
    },
    // Drift does not wrap onUpgrade in a transaction, so do it here: a failure
    // anywhere rolls back and leaves the old tables untouched.
    onUpgrade:
        (Migrator m, int from, int to) => transaction(() async {
          if (from < 2) {
            await m.addColumn(notifications, notifications.key);
            await m.addColumn(notificationHistory, notificationHistory.key);
          }
          if (from < 3) {
            await m.addColumn(notifications, notifications.hasContentIntent);
            await m.addColumn(
              notificationHistory,
              notificationHistory.hasContentIntent,
            );
          }
          if (from < 4) {
            await m.addColumn(notifications, notifications.channelId);
            await m.addColumn(notifications, notifications.channelName);
            await m.addColumn(
              notificationHistory,
              notificationHistory.channelId,
            );
            await m.addColumn(
              notificationHistory,
              notificationHistory.channelName,
            );
          }
          if (from < 5) {
            // Only the original three indexes: archived_at does not exist yet.
            await _createIndexes(m);
          }
          if (from < 6) {
            // Primary key is now (package_name, id) and history gets
            // archived_at. Each alterTable creates the new table, copies every
            // row, drops the old one and renames the new one.
            // ignore: experimental_member_use
            // The tables are rebuilt from the current definition, so `saved`
            // (added in 7) is a new column here and must not be copied.
            await m.alterTable(
              // ignore: experimental_member_use
              TableMigration(notifications, newColumns: [notifications.saved]),
            );
            await m.alterTable(
              // ignore: experimental_member_use
              TableMigration(
                notificationHistory,
                newColumns: [notificationHistory.saved],
                columnTransformer: {
                  notificationHistory.archivedAt: notificationHistory.timestamp,
                },
              ),
            );
            // Dropping the old tables dropped their indexes.
            await _createIndexes(m);
            await _createArchivedIndex(m);
          }
          if (from == 6) {
            // Databases created before 6 already got `saved` in the rebuild
            // above. No index uses the new column, so nothing else is needed.
            await m.addColumn(notifications, notifications.saved);
            await m.addColumn(notificationHistory, notificationHistory.saved);
          }
        }),
  );

  Future<void> _createArchivedIndex(Migrator m) => m.createIndex(
    Index(
      'idx_history_archived_at',
      'CREATE INDEX IF NOT EXISTS idx_history_archived_at ON notification_history (archived_at DESC)',
    ),
  );

  Future<void> _createIndexes(Migrator m) async {
    await m.createIndex(
      Index(
        'idx_notifications_timestamp',
        'CREATE INDEX IF NOT EXISTS idx_notifications_timestamp ON notifications (timestamp DESC)',
      ),
    );
    await m.createIndex(
      Index(
        'idx_notifications_package',
        'CREATE INDEX IF NOT EXISTS idx_notifications_package ON notifications (package_name)',
      ),
    );
    await m.createIndex(
      Index(
        'idx_history_timestamp',
        'CREATE INDEX IF NOT EXISTS idx_history_timestamp ON notification_history (timestamp DESC)',
      ),
    );
  }

  // Notification CRUD
  Future<List<Notification>> getAllNotifications() =>
      (select(notifications)..orderBy([
        (t) => OrderingTerm(expression: t.timestamp, mode: OrderingMode.desc),
      ])).get();
  Future<void> insertNotification(NotificationsCompanion entry) =>
      into(notifications).insertOnConflictUpdate(entry);
  Future<void> deleteNotification(String packageName, String id) =>
      (delete(notifications)..where(
        (tbl) => tbl.packageName.equals(packageName) & tbl.id.equals(id),
      )).go();
  Future<void> clearNotifications() => delete(notifications).go();

  // History CRUD
  Future<List<NotificationHistoryData>> getAllHistory() =>
      (select(notificationHistory)..orderBy([
        (t) => OrderingTerm(
          expression: coalesce<DateTime>([t.archivedAt, t.timestamp]),
          mode: OrderingMode.desc,
        ),
      ])).get();
  Future<void> insertHistory(NotificationHistoryCompanion entry) =>
      into(notificationHistory).insertOnConflictUpdate(entry);
  Future<void> deleteHistory(String packageName, String id) =>
      (delete(notificationHistory)..where(
        (tbl) => tbl.packageName.equals(packageName) & tbl.id.equals(id),
      )).go();

  /// Clears history except saved entries.
  Future<void> clearHistory() =>
      (delete(notificationHistory)
        ..where((tbl) => tbl.saved.equals(false))).go();

  /// Deletes entries archived before [cutoff]. The posting time is ignored, so
  /// an old notification that was just archived is kept for the full period.
  /// Saved entries are never deleted.
  Future<void> deleteHistoryOlderThan(DateTime cutoff) =>
      (delete(notificationHistory)
        ..where((tbl) => _deletableBefore(tbl, cutoff))).go();

  /// Like [deleteHistoryOlderThan], for one app only.
  Future<void> deleteHistoryOlderThanForPackage(
    String packageName,
    DateTime cutoff,
  ) =>
      (delete(notificationHistory)..where(
        (tbl) =>
            tbl.packageName.equals(packageName) & _deletableBefore(tbl, cutoff),
      )).go();

  /// Applies per-app retention in one transaction.
  ///
  /// Each entry of [overrideCutoffs] is one app with its own rule: a cutoff
  /// deletes that app's older entries, null keeps them forever. Every other
  /// app is pruned with [defaultCutoff], or kept when it is null. Saved
  /// entries are never deleted.
  Future<void> pruneHistory({
    DateTime? defaultCutoff,
    Map<String, DateTime?> overrideCutoffs = const {},
  }) {
    return transaction(() async {
      for (final entry in overrideCutoffs.entries) {
        final cutoff = entry.value;
        if (cutoff != null) {
          await deleteHistoryOlderThanForPackage(entry.key, cutoff);
        }
      }
      if (defaultCutoff != null) {
        await (delete(notificationHistory)..where(
          (tbl) =>
              tbl.packageName.isNotIn(overrideCutoffs.keys) &
              _deletableBefore(tbl, defaultCutoff),
        )).go();
      }
    });
  }

  Expression<bool> _deletableBefore(
    $NotificationHistoryTable tbl,
    DateTime cutoff,
  ) =>
      tbl.saved.equals(false) &
      (tbl.archivedAt.isSmallerThanValue(cutoff) |
          (tbl.archivedAt.isNull() & tbl.timestamp.isSmallerThanValue(cutoff)));

  /// Bookmarks or un-bookmarks a notification wherever it lives now.
  Future<void> setSaved(String packageName, String id, bool saved) {
    return transaction(() async {
      await (update(notifications)..where(
        (tbl) => tbl.packageName.equals(packageName) & tbl.id.equals(id),
      )).write(NotificationsCompanion(saved: Value(saved)));
      await (update(notificationHistory)..where(
        (tbl) => tbl.packageName.equals(packageName) & tbl.id.equals(id),
      )).write(NotificationHistoryCompanion(saved: Value(saved)));
    });
  }

  /// Adds history rows in one transaction, never replacing an existing row of
  /// either table. Returns how many were added.
  Future<int> importHistory(List<NotificationHistoryCompanion> entries) {
    return transaction(() async {
      final taken = <String>{
        for (final r in await select(notifications).get())
          '${r.packageName}|${r.id}',
        for (final r in await select(notificationHistory).get())
          '${r.packageName}|${r.id}',
      };
      final fresh = [
        for (final e in entries)
          if (taken.add('${e.packageName.value}|${e.id.value}')) e,
      ];
      await batch(
        (b) => b.insertAll(
          notificationHistory,
          fresh,
          mode: InsertMode.insertOrIgnore,
        ),
      );
      return fresh.length;
    });
  }

  // Restore notifications from history in a single transaction
  Future<void> restoreFromHistory(List<NotificationsCompanion> entries) {
    return transaction(() async {
      for (final entry in entries) {
        await into(notifications).insertOnConflictUpdate(entry);
        await (delete(notificationHistory)..where(
          (tbl) =>
              tbl.packageName.equals(entry.packageName.value) &
              tbl.id.equals(entry.id.value),
        )).go();
      }
    });
  }

  // Add pagination support for notifications
  Future<List<Notification>> getPaginatedNotifications(int offset, int limit) {
    return (select(notifications)
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.timestamp, mode: OrderingMode.desc),
          ])
          ..limit(limit, offset: offset))
        .get();
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, 'app_db.sqlite'));

    // Ensure the database directory exists
    if (!dbFolder.existsSync()) {
      await dbFolder.create(recursive: true);
    }

    return NativeDatabase(file);
  });
}

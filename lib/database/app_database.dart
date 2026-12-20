import 'package:drift/drift.dart';
import 'package:drift/native.dart' show NativeDatabase;
import 'package:path/path.dart' as p show join;
import 'package:path_provider/path_provider.dart'
    show getApplicationDocumentsDirectory;
import 'dart:io' show File;

import '../models/message_key.dart' show MessageKey;
import 'legacy_deadlines.dart'
    show LegacyDeadlineSource, LegacyDeadlines, PrefsLegacyDeadlineSource;
import 'message_rows.dart';

export 'legacy_deadlines.dart'
    show
        LegacyDeadlineSource,
        LegacyDeadlines,
        PrefsLegacyDeadlineSource,
        legacyHeldKey,
        legacySnoozedKey;
export 'message_rows.dart';

part 'app_database.g.dart';

/// The two states of a stored message.
const messageStateActive = 'active';
const messageStateArchived = 'archived';

/// Every stored message, active or archived (schema 10).
///
/// Until schema 9 active notifications and history were two tables with the
/// same columns and a message was copied between them on dismiss, undo, import
/// and restore. Now a message is one row and `state` says where it is shown:
/// dismiss and undo change `state` on the same row.
@DataClassName('StoredMessage')
@TableIndex(name: 'idx_messages_state_timestamp', columns: {#state, #timestamp})
@TableIndex(
  name: 'idx_messages_state_archived_at',
  columns: {#state, #archivedAt},
)
@TableIndex(name: 'idx_messages_package_id', columns: {#packageName, #id})
class Messages extends Table {
  /// Row identity. The provider hands out the values for active rows (clock
  /// microseconds, never reused, see `NotificationProvider`); a row keeps its
  /// identity when it is archived and again when it is restored. Rows that the
  /// database numbers itself (imports, migrated history) get values above every
  /// stored one. Package plus id is not unique: an app can reuse an id, and a
  /// message is told apart by [MessageKey] (package, id, title, text, time to
  /// the second).
  IntColumn get rowId => integer().autoIncrement()();
  TextColumn get id => text()();
  TextColumn get packageName => text()();
  TextColumn get appName => text()();
  TextColumn get title => text()();
  TextColumn get body => text()();
  DateTimeColumn get timestamp => dateTime()();
  BoolColumn get isRemoved => boolean().withDefault(const Constant(false))();
  TextColumn get key => text().nullable()();
  BoolColumn get hasContentIntent =>
      boolean().withDefault(const Constant(false))();
  TextColumn get channelId => text().nullable()();
  TextColumn get channelName => text().nullable()();

  /// Bookmarked by the user. Saved rows survive history pruning and clearing.
  BoolColumn get saved => boolean().withDefault(const Constant(false))();

  /// `active` (the notification list) or `archived` (history).
  TextColumn get state =>
      text()
          .withDefault(const Constant('active'))
          // ignore: recursive_getters
          .check(state.isIn(const ['active', 'archived']))();

  /// When the entry was archived. Retention counts from here, not from the time
  /// the notification was posted. Null for active rows.
  DateTimeColumn get archivedAt => dateTime().nullable()();

  /// Epoch millis until which a snooze rule hides the row; null when it is not
  /// snoozed. Only active rows have one.
  IntColumn get snoozedUntil => integer().nullable()();

  /// Epoch millis until which quiet hours hold the row back; null when it is
  /// not held. Only active rows have one.
  IntColumn get heldUntil => integer().nullable()();
}

/// The icon of an app, one per package. Rows of `messages` do not carry one.
class AppIcons extends Table {
  TextColumn get package => text()();
  TextColumn get icon => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {package};
}

@DriftDatabase(tables: [Messages, AppIcons])
class AppDatabase extends _$AppDatabase {
  AppDatabase({QueryExecutor? executor, LegacyDeadlineSource? legacyDeadlines})
    : _legacyDeadlines = legacyDeadlines ?? const PrefsLegacyDeadlineSource(),
      super(executor ?? _openConnection());

  final LegacyDeadlineSource _legacyDeadlines;

  @override
  int get schemaVersion => 10;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
    },
    onUpgrade: (Migrator m, int from, int to) async {
      // Read before the transaction: SharedPreferences cannot be read inside
      // it, and a failure here must leave the database untouched at its old
      // version (the next start tries again).
      final legacy = from == 9 ? await _legacyDeadlines.read() : null;
      // Drift does not wrap onUpgrade in a transaction, so do it here: a
      // failure anywhere rolls back, leaves the old tables untouched and the
      // version number where it was.
      await transaction(() async {
        if (from < 9) {
          // Schema 9 gave active notifications a row id instead of the
          // (package_name, id) key. The stored notifications and history of
          // every older version are dropped, by decision (the old data is not
          // worth a rebuild); schema 10 then starts with the new tables.
          // Rules, settings, exclusions and the blocked log are not in this
          // database and are not touched.
          await customStatement('DROP TABLE IF EXISTS notifications');
          await customStatement('DROP TABLE IF EXISTS notification_history');
          await m.createAll();
        } else if (from == 9) {
          await _migrateFrom9(m, legacy!);
        }
        // Same transaction as the copy: the new shape and its version number
        // are committed together or not at all (drift writes the number again
        // after this callback, which then changes nothing).
        // LOAD-BEARING: without this line a kill between the commit and
        // drift's own version write would leave schema 10 tables under
        // user_version 9, and the next start would try to migrate again from
        // tables that are gone.
        await customStatement('PRAGMA user_version = 10');
      });
      if (legacy != null) {
        // After the commit. A crash or failure here leaves two keys that
        // nothing reads; the provider removes them on its next start.
        try {
          await _legacyDeadlines.clear();
        } catch (_) {}
      }
    },
  );

  /// Schema 9 to 10, inside one transaction (see [migration]).
  ///
  /// Order: create the new tables; copy active rows (keeping their row ids),
  /// then history rows (they get new row ids above every copied one); check
  /// that the counts match; move the icons into `app_icons`; apply the
  /// snooze and hold entries read from SharedPreferences; only then drop the
  /// old tables. Any exception rolls all of it back.
  Future<void> _migrateFrom9(Migrator m, LegacyDeadlines legacy) async {
    await m.createTable(messages);
    await m.createTable(appIcons);
    await m.createAll();
    await customStatement(
      'INSERT INTO messages (row_id, id, package_name, app_name, title, body, '
      'timestamp, is_removed, "key", has_content_intent, channel_id, '
      'channel_name, saved, state, archived_at) '
      'SELECT row_id, id, package_name, app_name, title, body, timestamp, '
      'is_removed, "key", has_content_intent, channel_id, channel_name, saved, '
      "'active', NULL FROM notifications ORDER BY row_id",
    );
    await customStatement(
      'INSERT INTO messages (id, package_name, app_name, title, body, '
      'timestamp, is_removed, "key", has_content_intent, channel_id, '
      'channel_name, saved, state, archived_at) '
      'SELECT id, package_name, app_name, title, body, timestamp, '
      'is_removed, "key", has_content_intent, channel_id, channel_name, saved, '
      "'archived', archived_at FROM notification_history ORDER BY row_id",
    );
    final oldCount = await _scalar(
      'SELECT (SELECT COUNT(*) FROM notifications) + '
      '(SELECT COUNT(*) FROM notification_history) AS c',
    );
    final newCount = await _scalar('SELECT COUNT(*) AS c FROM messages');
    if (oldCount != newCount) {
      throw StateError(
        'Migration to schema 10 copied $newCount of $oldCount messages',
      );
    }
    // The newest icon of each package wins.
    await customStatement(
      'WITH icons AS ('
      'SELECT package_name, icon_data, timestamp FROM notifications '
      "WHERE icon_data IS NOT NULL AND icon_data <> '' "
      'UNION ALL '
      'SELECT package_name, icon_data, timestamp FROM notification_history '
      "WHERE icon_data IS NOT NULL AND icon_data <> ''"
      ') '
      'INSERT INTO app_icons (package, icon, updated_at) '
      'SELECT i.package_name, i.icon_data, i.timestamp FROM icons i '
      'JOIN (SELECT package_name, MAX(timestamp) AS t FROM icons '
      'GROUP BY package_name) newest '
      'ON newest.package_name = i.package_name AND newest.t = i.timestamp '
      'GROUP BY i.package_name',
    );
    await _applyLegacyDeadlines(legacy);
    await customStatement('DROP TABLE notifications');
    await customStatement('DROP TABLE notification_history');
  }

  Future<int> _scalar(String sql) async =>
      (await customSelect(sql).getSingle()).read<int>('c');

  /// Writes the old snooze and hold maps into the columns. A key is
  /// `package|id#rowId`; one without `#rowId` names every active row of that
  /// package and id. Entries of rows that no longer exist are dropped.
  Future<void> _applyLegacyDeadlines(LegacyDeadlines legacy) async {
    Future<void> apply(String column, Map<String, int> entries) async {
      for (final e in entries.entries) {
        final at = e.key.lastIndexOf('#');
        final rowId = at < 0 ? null : int.tryParse(e.key.substring(at + 1));
        if (rowId != null) {
          await customUpdate(
            "UPDATE messages SET $column = ? WHERE state = 'active' "
            'AND row_id = ?',
            variables: [Variable<int>(e.value), Variable<int>(rowId)],
            updates: {messages},
          );
        } else {
          await customUpdate(
            "UPDATE messages SET $column = ? WHERE state = 'active' "
            "AND package_name || '|' || id = ?",
            variables: [Variable<int>(e.value), Variable<String>(e.key)],
            updates: {messages},
          );
        }
      }
    }

    await apply('snoozed_until', legacy.snoozed);
    await apply('held_until', legacy.held);
  }

  // Row mapping

  /// Every app icon by package. One string per package is shared by all rows
  /// of that package, so a long list does not hold a copy per row.
  Future<Map<String, String>> _icons() async => {
    for (final r in await select(appIcons).get()) r.package: r.icon,
  };

  Notification _active(StoredMessage r, Map<String, String> icons) =>
      Notification(
        rowId: r.rowId,
        id: r.id,
        packageName: r.packageName,
        appName: r.appName,
        title: r.title,
        body: r.body,
        timestamp: r.timestamp,
        iconData: icons[r.packageName],
        isRemoved: r.isRemoved,
        key: r.key,
        hasContentIntent: r.hasContentIntent,
        channelId: r.channelId,
        channelName: r.channelName,
        saved: r.saved,
        snoozedUntil: r.snoozedUntil,
        heldUntil: r.heldUntil,
      );

  NotificationHistoryData _archived(
    StoredMessage r,
    Map<String, String> icons,
  ) => NotificationHistoryData(
    rowId: r.rowId,
    id: r.id,
    packageName: r.packageName,
    appName: r.appName,
    title: r.title,
    body: r.body,
    timestamp: r.timestamp,
    iconData: icons[r.packageName],
    isRemoved: r.isRemoved,
    key: r.key,
    hasContentIntent: r.hasContentIntent,
    channelId: r.channelId,
    channelName: r.channelName,
    archivedAt: r.archivedAt,
    saved: r.saved,
  );

  /// Writes the icon of [packageName] when it is new or changed. A null or
  /// empty value is ignored: a post without an icon never erases a known one.
  Future<void> _storeIcon(String packageName, Value<String?> icon) async {
    final value = icon.present ? icon.value : null;
    if (value == null || value.isEmpty) return;
    await into(appIcons).insert(
      AppIconsCompanion.insert(
        package: packageName,
        icon: value,
        updatedAt: DateTime.now(),
      ),
      onConflict: DoUpdate(
        (old) => AppIconsCompanion(
          icon: Value(value),
          updatedAt: Value(DateTime.now()),
        ),
        where: (old) => old.icon.equals(value).not(),
      ),
    );
  }

  MessagesCompanion _fields({
    required Value<String> id,
    required Value<String> packageName,
    required Value<String> appName,
    required Value<String> title,
    required Value<String> body,
    required Value<DateTime> timestamp,
    required Value<bool> isRemoved,
    required Value<String?> key,
    required Value<bool> hasContentIntent,
    required Value<String?> channelId,
    required Value<String?> channelName,
    required Value<bool> saved,
  }) => MessagesCompanion(
    id: id,
    packageName: packageName,
    appName: appName,
    title: title,
    body: body,
    timestamp: timestamp,
    isRemoved: isRemoved,
    key: key,
    hasContentIntent: hasContentIntent,
    channelId: channelId,
    channelName: channelName,
    saved: saved,
  );

  MessagesCompanion _activeFields(NotificationsCompanion e) => _fields(
    id: e.id,
    packageName: e.packageName,
    appName: e.appName,
    title: e.title,
    body: e.body,
    timestamp: e.timestamp,
    isRemoved: e.isRemoved,
    key: e.key,
    hasContentIntent: e.hasContentIntent,
    channelId: e.channelId,
    channelName: e.channelName,
    saved: e.saved,
  );

  MessagesCompanion _archivedFields(NotificationHistoryCompanion e) => _fields(
    id: e.id,
    packageName: e.packageName,
    appName: e.appName,
    title: e.title,
    body: e.body,
    timestamp: e.timestamp,
    isRemoved: e.isRemoved,
    key: e.key,
    hasContentIntent: e.hasContentIntent,
    channelId: e.channelId,
    channelName: e.channelName,
    saved: e.saved,
  );

  MessageKey _keyOf(
    String pkg,
    String id,
    String title,
    String body,
    DateTime t,
  ) => MessageKey(
    packageName: pkg,
    id: id,
    title: title,
    body: body,
    timestamp: t,
  );

  // Active messages

  Future<List<Notification>> getAllNotifications() async {
    final rows =
        await (select(messages)
              ..where((t) => t.state.equals(messageStateActive))
              ..orderBy([
                (t) => OrderingTerm(
                  expression: t.timestamp,
                  mode: OrderingMode.desc,
                ),
                (t) =>
                    OrderingTerm(expression: t.rowId, mode: OrderingMode.desc),
              ]))
            .get();
    final icons = await _icons();
    return [for (final r in rows) _active(r, icons)];
  }

  /// Adds an active row, or rewrites it when [entry] carries a row id that is
  /// an active row already (a live update of the same notification). An entry
  /// without a row id is always a new row, whatever package and id it has. An
  /// archived row is never rewritten: an entry with its row id becomes a new
  /// row of its own.
  Future<void> insertNotification(NotificationsCompanion entry) {
    return transaction(() async {
      await _storeIcon(entry.packageName.value, entry.iconData);
      final fields = _activeFields(entry);
      if (entry.rowId.present) {
        final stored =
            await (select(messages)..where(
              (t) => t.rowId.equals(entry.rowId.value),
            )).getSingleOrNull();
        if (stored != null && stored.state == messageStateActive) {
          await (update(messages)
            ..where((t) => t.rowId.equals(stored.rowId))).write(fields);
          return;
        }
        if (stored == null) {
          await into(messages).insert(fields.copyWith(rowId: entry.rowId));
          return;
        }
      }
      await into(messages).insert(fields);
    });
  }

  /// Deletes one active row. Another row of the same package and id stays, and
  /// so does an archived row with this row id (a dismissed message is history,
  /// not an active row to delete).
  Future<void> deleteNotificationRow(int rowId) =>
      (delete(messages)..where(
        (t) => t.rowId.equals(rowId) & t.state.equals(messageStateActive),
      )).go();

  Future<void> clearNotifications() =>
      (delete(messages)..where((t) => t.state.equals(messageStateActive))).go();

  /// Sets or clears (null) the snooze deadline of active rows, in one
  /// transaction. [changes] maps a row id to epoch millis or null.
  Future<void> setSnoozes(Map<int, int?> changes) =>
      _setDeadlines(changes, snooze: true);

  /// Like [setSnoozes], for quiet-hours holds.
  Future<void> setHolds(Map<int, int?> changes) =>
      _setDeadlines(changes, snooze: false);

  Future<void> _setDeadlines(Map<int, int?> changes, {required bool snooze}) {
    return transaction(() async {
      for (final e in changes.entries) {
        final until = Value<int?>(e.value);
        await (update(messages)..where(
          (t) => t.rowId.equals(e.key) & t.state.equals(messageStateActive),
        )).write(
          snooze
              ? MessagesCompanion(snoozedUntil: until)
              : MessagesCompanion(heldUntil: until),
        );
      }
    });
  }

  // Archived messages (history)

  Future<List<NotificationHistoryData>> getAllHistory() async {
    final rows =
        await (select(messages)
              ..where((t) => t.state.equals(messageStateArchived))
              ..orderBy([
                (t) => OrderingTerm(
                  expression: coalesce<DateTime>([t.archivedAt, t.timestamp]),
                  mode: OrderingMode.desc,
                ),
                // Same second: the one stored first comes first, as before.
                (t) => OrderingTerm(expression: t.rowId),
              ]))
            .get();
    final icons = await _icons();
    return [for (final r in rows) _archived(r, icons)];
  }

  /// Archives a message. When [entry] names an active row (its row id) that
  /// row's state changes to archived, so the message is still one row. A
  /// message already archived (same package, id, title, text and time) is
  /// updated in place, so archiving the same message twice does not list it
  /// twice; any other message with the same package and id is kept as its own
  /// row. An entry that matches neither is added as a new archived row.
  Future<void> insertHistory(NotificationHistoryCompanion entry) {
    final key = _keyOf(
      entry.packageName.value,
      entry.id.value,
      entry.title.value,
      entry.body.value,
      entry.timestamp.value,
    );
    return transaction(() async {
      await _storeIcon(entry.packageName.value, entry.iconData);
      final fields = _archivedFields(entry);
      final archivedAt = entry.archivedAt;
      final same =
          await (select(messages)
                ..where(
                  (t) =>
                      t.state.equals(messageStateArchived) &
                      _sameMessage(t, key),
                )
                ..limit(1))
              .getSingleOrNull();
      if (entry.rowId.present) {
        // The dismissed active row becomes the archived row, so its id stays
        // the one the app holds (an undo restores that same id). An older
        // archived copy of the identical message is folded into it: it is
        // removed and its bookmark is kept.
        final changed = await (update(messages)..where(
          (t) =>
              t.rowId.equals(entry.rowId.value) &
              t.state.equals(messageStateActive),
        )).write(
          fields.copyWith(
            state: const Value(messageStateArchived),
            archivedAt: archivedAt,
            snoozedUntil: const Value(null),
            heldUntil: const Value(null),
          ),
        );
        if (changed > 0) {
          final copies =
              await (select(messages)..where(
                (t) =>
                    t.state.equals(messageStateArchived) &
                    _sameMessage(t, key) &
                    t.rowId.equals(entry.rowId.value).not(),
              )).get();
          if (copies.isNotEmpty) {
            await (delete(messages)..where(
              (t) =>
                  t.rowId.isIn(copies.map((r) => r.rowId)) &
                  t.state.equals(messageStateArchived),
            )).go();
            if (copies.any((r) => r.saved)) {
              await (update(messages)..where(
                (t) => t.rowId.equals(entry.rowId.value),
              )).write(const MessagesCompanion(saved: Value(true)));
            }
          }
          return;
        }
      }
      if (same != null) {
        await (update(messages)..where(
          (t) => t.rowId.equals(same.rowId),
        )).write(fields.copyWith(archivedAt: archivedAt));
        return;
      }
      await into(messages).insert(
        fields.copyWith(
          state: const Value(messageStateArchived),
          archivedAt: archivedAt,
        ),
      );
    });
  }

  Expression<bool> _sameMessage($MessagesTable t, MessageKey key) =>
      t.packageName.equals(key.packageName) &
      t.id.equals(key.id) &
      t.title.equals(key.title) &
      t.body.equals(key.body) &
      t.timestamp.equals(key.storedTimestamp);

  /// Deletes every archived row of this package and id.
  Future<void> deleteHistory(String packageName, String id) =>
      (delete(messages)..where(
        (t) =>
            t.state.equals(messageStateArchived) &
            t.packageName.equals(packageName) &
            t.id.equals(id),
      )).go();

  /// Clears history except saved entries.
  Future<void> clearHistory() =>
      (delete(messages)..where(
        (t) => t.state.equals(messageStateArchived) & t.saved.equals(false),
      )).go();

  /// Deletes entries archived before [cutoff]. The posting time is ignored, so
  /// an old notification that was just archived is kept for the full period.
  /// Saved entries are never deleted.
  Future<void> deleteHistoryOlderThan(DateTime cutoff) =>
      (delete(messages)..where((t) => _deletableBefore(t, cutoff))).go();

  /// Like [deleteHistoryOlderThan], for one app only.
  Future<void> deleteHistoryOlderThanForPackage(
    String packageName,
    DateTime cutoff,
  ) =>
      (delete(messages)..where(
        (t) => t.packageName.equals(packageName) & _deletableBefore(t, cutoff),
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
        await (delete(messages)..where(
          (t) =>
              t.packageName.isNotIn(overrideCutoffs.keys) &
              _deletableBefore(t, defaultCutoff),
        )).go();
      }
    });
  }

  Expression<bool> _deletableBefore($MessagesTable t, DateTime cutoff) =>
      t.state.equals(messageStateArchived) &
      t.saved.equals(false) &
      (t.archivedAt.isSmallerThanValue(cutoff) |
          (t.archivedAt.isNull() & t.timestamp.isSmallerThanValue(cutoff)));

  /// Bookmarks or un-bookmarks every row of this package and id, active or
  /// archived. Prefer [setMessageSaved]: an app can reuse an id.
  Future<void> setSaved(String packageName, String id, bool saved) =>
      (update(messages)..where(
        (t) => t.packageName.equals(packageName) & t.id.equals(id),
      )).write(MessagesCompanion(saved: Value(saved)));

  /// Bookmarks or un-bookmarks one message, active or archived. Another
  /// message under the same package and id is not touched.
  Future<void> setMessageSaved(MessageKey key, bool saved) => (update(messages)
    ..where(
      (t) => _sameMessage(t, key),
    )).write(MessagesCompanion(saved: Value(saved)));

  /// Deletes one message from history; others with the same id stay.
  Future<void> deleteHistoryMessage(MessageKey key) =>
      (delete(messages)..where(
        (t) => t.state.equals(messageStateArchived) & _sameMessage(t, key),
      )).go();

  /// Adds archived rows in one transaction, never replacing an existing row.
  /// A row is skipped when the same message (see [MessageKey]) is stored
  /// already, active or archived, so importing a file twice adds nothing the
  /// second time. Returns how many were added.
  Future<int> importHistory(List<NotificationHistoryCompanion> entries) {
    return transaction(() async {
      final taken = <String>{
        for (final r in await select(messages).get())
          _keyOf(r.packageName, r.id, r.title, r.body, r.timestamp).dedupeKey,
      };
      final fresh = [
        for (final e in entries)
          if (taken.add(
            _keyOf(
              e.packageName.value,
              e.id.value,
              e.title.value,
              e.body.value,
              e.timestamp.value,
            ).dedupeKey,
          ))
            e,
      ];
      for (final e in fresh) {
        await _storeIcon(e.packageName.value, e.iconData);
      }
      await batch(
        (b) => b.insertAll(messages, [
          for (final e in fresh)
            _archivedFields(e).copyWith(
              state: const Value(messageStateArchived),
              archivedAt: e.archivedAt,
            ),
        ], mode: InsertMode.insertOrIgnore),
      );
      return fresh.length;
    });
  }

  /// Brings messages back from history in one transaction: the archived row of
  /// each message (see [MessageKey]) changes its state to active and keeps its
  /// row id; the tray key of [entries] replaces the old one (undo passes none,
  /// the notification is not in the tray any more). A message that is active
  /// already is not added again, and its archived copy is removed, so a second
  /// undo of the same dismissal changes nothing. An entry with no archived row
  /// is added as a new active row. Only the restored message leaves history;
  /// others with the same id stay.
  Future<void> restoreFromHistory(List<NotificationsCompanion> entries) {
    return transaction(() async {
      for (final entry in entries) {
        final key = _keyOf(
          entry.packageName.value,
          entry.id.value,
          entry.title.value,
          entry.body.value,
          entry.timestamp.value,
        );
        final active =
            await (select(messages)
                  ..where(
                    (t) =>
                        t.state.equals(messageStateActive) &
                        _sameMessage(t, key),
                  )
                  ..limit(1))
                .getSingleOrNull();
        if (active != null) {
          await deleteHistoryMessage(key);
          continue;
        }
        final archived =
            await (select(messages)
                  ..where(
                    (t) =>
                        t.state.equals(messageStateArchived) &
                        _sameMessage(t, key),
                  )
                  ..limit(1))
                .getSingleOrNull();
        if (archived != null) {
          await (update(messages)
            ..where((t) => t.rowId.equals(archived.rowId))).write(
            MessagesCompanion(
              state: const Value(messageStateActive),
              archivedAt: const Value(null),
              key: Value(entry.key.present ? entry.key.value : null),
            ),
          );
        } else {
          await _storeIcon(entry.packageName.value, entry.iconData);
          await into(
            messages,
          ).insert(_activeFields(entry).copyWith(rowId: entry.rowId));
        }
      }
    });
  }

  // Pagination support for notifications
  Future<List<Notification>> getPaginatedNotifications(
    int offset,
    int limit,
  ) async {
    final rows =
        await (select(messages)
              ..where((t) => t.state.equals(messageStateActive))
              ..orderBy([
                (t) => OrderingTerm(
                  expression: t.timestamp,
                  mode: OrderingMode.desc,
                ),
                (t) =>
                    OrderingTerm(expression: t.rowId, mode: OrderingMode.desc),
              ])
              ..limit(limit, offset: offset))
            .get();
    final icons = await _icons();
    return [for (final r in rows) _active(r, icons)];
  }

  // Search

  /// Active messages whose title, text or app name contain [query] (SQLite
  /// LIKE: case-insensitive for ASCII, `%` and `_` in [query] are literal),
  /// newest first.
  Future<List<Notification>> searchNotifications(
    String query, {
    int limit = 500,
  }) async {
    final rows = await _search(query, messageStateActive, limit);
    final icons = await _icons();
    return [for (final r in rows) _active(r, icons)];
  }

  /// Like [searchNotifications], for history (newest archived first).
  Future<List<NotificationHistoryData>> searchHistory(
    String query, {
    int limit = 500,
  }) async {
    final rows = await _search(query, messageStateArchived, limit);
    final icons = await _icons();
    return [for (final r in rows) _archived(r, icons)];
  }

  Future<List<StoredMessage>> _search(
    String query,
    String state,
    int limit,
  ) async {
    final text = query.trim();
    if (text.isEmpty) return const [];
    final pattern =
        '%${text.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
    final order =
        state == messageStateActive
            ? 'timestamp DESC, row_id DESC'
            : 'COALESCE(archived_at, timestamp) DESC';
    final found =
        await customSelect(
          'SELECT row_id FROM messages WHERE state = ? AND ('
          "title LIKE ?2 ESCAPE '\\' OR body LIKE ?2 ESCAPE '\\' "
          "OR app_name LIKE ?2 ESCAPE '\\') ORDER BY $order LIMIT ?3",
          variables: [
            Variable<String>(state),
            Variable<String>(pattern),
            Variable<int>(limit),
          ],
          readsFrom: {messages},
        ).get();
    final ids = [for (final r in found) r.read<int>('row_id')];
    if (ids.isEmpty) return const [];
    final byId = {
      for (final r
          in await (select(messages)..where((t) => t.rowId.isIn(ids))).get())
        r.rowId: r,
    };
    return [
      for (final id in ids)
        if (byId[id] case final row?) row,
    ];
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

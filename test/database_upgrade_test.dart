import 'dart:ffi' show DynamicLibrary;
import 'dart:io' show Platform;

import 'package:drift/drift.dart' show GeneratedDatabase;
import 'package:drift_dev/api/migrations_native.dart' show SchemaVerifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' as db;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

import 'generated_migrations/schema.dart' show GeneratedHelper;

// Upgrade harness (#129). From schema 9 onward an upgrade must keep every
// notification, history entry and bookmark. Dropping a table is not allowed.
//
// How to extend when a new schema version N is added:
//  1. Bump `schemaVersion` and write the migration step in `app_database.dart`.
//  2. Run `dart run drift_dev schema dump lib/database/app_database.dart drift_schemas/`
//     and `dart run drift_dev schema generate drift_schemas/ test/generated_migrations/`.
//     Commit the new `drift_schema_vN.json` and `schema_vN.dart`.
//  3. Add a seed function for the version that is no longer current (here
//     `_seedV9` and `_seedV10`) and a `case` for it in the loop below. The test
//     starts at every version in `GeneratedHelper.versions` (9 ... N), seeds
//     it, migrates it to `AppDatabase.schemaVersion` and checks that no row and
//     no bookmark is lost. The checks read the current shape (`messages`);
//     never loosen the expectations to allow data loss.
//
// Schema 10 (#130) merged `notifications` and `notification_history` into
// `messages` and moved the snooze and hold maps out of SharedPreferences, so
// the group "schema 9 to 10" below checks the move itself in detail.

bool _sqliteAvailable() {
  final name =
      Platform.isMacOS
          ? 'libsqlite3.dylib'
          : Platform.isWindows
          ? 'sqlite3.dll'
          : 'libsqlite3.so';
  try {
    DynamicLibrary.open(name);
    return true;
  } catch (_) {
    return false;
  }
}

const _active = 3;
const _activeSaved = 1;
const _history = 4;
const _historySaved = 2;

/// Seeds a database that is open at schema 9 (both tables, with bookmarks).
Future<void> _seedV9(GeneratedDatabase d) async {
  final ts = DateTime(2026, 1, 2, 3, 4, 5).millisecondsSinceEpoch ~/ 1000;
  for (var i = 0; i < _active; i++) {
    await d.customStatement(
      'INSERT INTO notifications (id, package_name, app_name, title, body, '
      'timestamp, saved) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        'n$i',
        'pkg.a',
        'App A',
        'title $i',
        'body $i',
        ts + i,
        i < _activeSaved ? 1 : 0,
      ],
    );
  }
  for (var i = 0; i < _history; i++) {
    await d.customStatement(
      'INSERT INTO notification_history (id, package_name, app_name, title, '
      'body, timestamp, archived_at, saved) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        'h$i',
        'pkg.b',
        'App B',
        'h title $i',
        'h body $i',
        ts + i,
        ts + 100 + i,
        i < _historySaved ? 1 : 0,
      ],
    );
  }
}

/// Seeds a database that is open at schema 10 (one table, with bookmarks).
Future<void> _seedV10(GeneratedDatabase d) async {
  final ts = DateTime(2026, 1, 2, 3, 4, 5).millisecondsSinceEpoch ~/ 1000;
  for (var i = 0; i < _active + _history; i++) {
    final active = i < _active;
    await d.customStatement(
      'INSERT INTO messages (id, package_name, app_name, title, body, '
      'timestamp, saved, state, archived_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        'm$i',
        'pkg.a',
        'App A',
        'title $i',
        'body $i',
        ts + i,
        active
            ? (i < _activeSaved ? 1 : 0)
            : (i - _active < _historySaved ? 1 : 0),
        active ? 'active' : 'archived',
        active ? null : ts + 100 + i,
      ],
    );
  }
}

Future<int> _count(GeneratedDatabase d, String table, {String? where}) async {
  final row =
      await d
          .customSelect(
            'SELECT COUNT(*) AS c FROM $table'
            '${where == null ? '' : ' WHERE $where'}',
          )
          .getSingle();
  return row.read<int>('c');
}

Future<List<String>> _names(GeneratedDatabase d, String type) async => [
  for (final r
      in await d
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = '$type' "
            "AND name NOT LIKE 'sqlite_%' ORDER BY name",
          )
          .get())
    r.read<String>('name'),
];

class _FakeLegacy implements db.LegacyDeadlineSource {
  _FakeLegacy({
    this.deadlines = db.LegacyDeadlines.none,
    this.failRead = false,
    this.failClear = false,
  });

  final db.LegacyDeadlines deadlines;
  final bool failRead;
  final bool failClear;
  int reads = 0;
  bool cleared = false;

  @override
  Future<db.LegacyDeadlines> read() async {
    reads++;
    if (failRead) throw StateError('preferences unreadable');
    return deadlines;
  }

  @override
  Future<void> clear() async {
    if (failClear) throw StateError('cannot clear');
    cleared = true;
  }
}

void main() {
  final available = _sqliteAvailable();

  group('upgrade keeps user data', () {
    late SchemaVerifier verifier;
    setUp(() => verifier = SchemaVerifier(GeneratedHelper()));

    for (final from in GeneratedHelper.versions.where((v) => v >= 9)) {
      test('from schema $from to current', () async {
        final schema = await verifier.schemaAt(from);
        // Seed through the generated class of the OLD version, never through
        // AppDatabase: opening AppDatabase would already run the migration.
        final old = GeneratedHelper().databaseForVersion(
          schema.newConnection(),
          from,
        );
        switch (from) {
          case 9:
            await _seedV9(old);
          case 10:
            await _seedV10(old);
          default:
            fail('Add a seed function for schema $from');
        }
        await old.close();

        final current = db.AppDatabase(
          executor: schema.newConnection(),
          legacyDeadlines: _FakeLegacy(),
        );
        // Runs the real onUpgrade and checks the resulting structure against
        // the snapshot of the current version. It throws if drift_schemas/ has
        // no snapshot for that version.
        await verifier.migrateAndValidate(current, current.schemaVersion);
        // Data must survive. Counts and bookmarks are checked after the
        // migration, through the same connection that was migrated.
        expect(
          await _count(current, 'messages', where: "state = 'active'"),
          _active,
        );
        expect(
          await _count(
            current,
            'messages',
            where: "state = 'active' AND saved = 1",
          ),
          _activeSaved,
        );
        expect(
          await _count(current, 'messages', where: "state = 'archived'"),
          _history,
        );
        expect(
          await _count(
            current,
            'messages',
            where: "state = 'archived' AND saved = 1",
          ),
          _historySaved,
        );
        await current.close();
      });
    }
  }, skip: available ? null : 'libsqlite3 is not available');

  group('schema 9 to 10', () {
    late SchemaVerifier verifier;
    setUp(() => verifier = SchemaVerifier(GeneratedHelper()));

    final ts = DateTime(2026, 3, 4, 5, 6, 7).millisecondsSinceEpoch ~/ 1000;
    const snoozeEnd = 4102444800000; // 2100-01-01
    const holdEnd = 4102444900000;

    Future<void> insertActive(
      GeneratedDatabase d, {
      required int rowId,
      required String id,
      required String pkg,
      required String title,
      int offset = 0,
      bool saved = false,
      String? icon,
      String? key,
    }) => d.customStatement(
      'INSERT INTO notifications (row_id, id, package_name, app_name, title, '
      'body, timestamp, icon_data, key, saved, has_content_intent, channel_id) '
      "VALUES (?, ?, ?, 'App', ?, 'body', ?, ?, ?, ?, 1, 'chan')",
      [rowId, id, pkg, title, ts + offset, icon, key, saved ? 1 : 0],
    );

    Future<void> insertArchived(
      GeneratedDatabase d, {
      required String id,
      required String pkg,
      required String title,
      int offset = 0,
      int? archivedAt,
      bool saved = false,
      String? icon,
    }) => d.customStatement(
      'INSERT INTO notification_history (id, package_name, app_name, title, '
      "body, timestamp, icon_data, archived_at, saved, is_removed) "
      "VALUES (?, ?, 'App', ?, 'body', ?, ?, ?, ?, 1)",
      [id, pkg, title, ts + offset, icon, archivedAt, saved ? 1 : 0],
    );

    /// Active: a plain row, a snoozed row, a held row, a saved row sharing
    /// package and id with the plain one, a row snoozed by an old key without
    /// a row id. History: a saved one, one without archived_at, and rows that
    /// bring icons.
    Future<void> seedRich(GeneratedDatabase d) async {
      await insertActive(
        d,
        rowId: 1,
        id: 'n1',
        pkg: 'pkg.a',
        title: 'plain',
        icon: 'ICON_A_OLD',
        key: 'tray-key',
      );
      await insertActive(
        d,
        rowId: 2,
        id: 'n2',
        pkg: 'pkg.a',
        title: 'snoozed',
        offset: 1,
        icon: 'ICON_A_NEW',
      );
      await insertActive(
        d,
        rowId: 3,
        id: 'n3',
        pkg: 'pkg.b',
        title: 'held',
        offset: 2,
      );
      await insertActive(
        d,
        rowId: 4,
        id: 'n1',
        pkg: 'pkg.a',
        title: 'same id, saved',
        offset: 3,
        saved: true,
      );
      await insertActive(
        d,
        rowId: 5,
        id: 'legacy',
        pkg: 'pkg.b',
        title: 'old key',
        offset: 4,
      );
      await insertArchived(
        d,
        id: 'h1',
        pkg: 'pkg.a',
        title: 'history saved',
        offset: -50,
        archivedAt: ts + 100,
        saved: true,
        icon: 'ICON_A_ANCIENT',
      );
      await insertArchived(
        d,
        id: 'h2',
        pkg: 'pkg.c',
        title: 'history no archived_at',
        offset: -40,
        icon: 'ICON_C',
      );
      await insertArchived(
        d,
        id: 'h3',
        pkg: 'pkg.c',
        title: 'history newer',
        offset: -30,
        archivedAt: ts + 200,
      );
    }

    Future<(db.AppDatabase, _FakeLegacy)> upgraded(
      _FakeLegacy legacy, {
      Future<void> Function(GeneratedDatabase)? seed,
    }) async {
      final schema = await verifier.schemaAt(9);
      final old = GeneratedHelper().databaseForVersion(
        schema.newConnection(),
        9,
      );
      await (seed ?? seedRich)(old);
      await old.close();
      final current = db.AppDatabase(
        executor: schema.newConnection(),
        legacyDeadlines: legacy,
      );
      await verifier.migrateAndValidate(current, 10);
      return (current, legacy);
    }

    test('every row keeps its state, flags, time and deadlines', () async {
      final (d, legacy) = await upgraded(
        _FakeLegacy(
          deadlines: db.LegacyDeadlines(
            snoozed: {
              'pkg.a|n2#2': snoozeEnd,
              'pkg.b|legacy': snoozeEnd + 1,
              'pkg.a|gone#99': snoozeEnd + 2, // its row no longer exists
            },
            held: {'pkg.b|n3#3': holdEnd},
          ),
        ),
      );
      addTearDown(d.close);

      expect(await _count(d, 'messages'), 8);
      final active = await d.getAllNotifications();
      expect(active.map((n) => n.title), [
        'old key',
        'same id, saved',
        'held',
        'snoozed',
        'plain',
      ]);
      db.Notification byTitle(String t) =>
          active.firstWhere((n) => n.title == t);
      // Row ids of active rows are kept; saved, tray key and flags too.
      expect(active.map((n) => n.rowId), [5, 4, 3, 2, 1]);
      expect(byTitle('same id, saved').saved, isTrue);
      expect(byTitle('plain').saved, isFalse);
      expect(byTitle('plain').key, 'tray-key');
      expect(byTitle('plain').hasContentIntent, isTrue);
      expect(byTitle('plain').channelId, 'chan');
      // Snooze and hold moved from the maps into the columns.
      expect(byTitle('snoozed').snoozedUntil, snoozeEnd);
      expect(byTitle('snoozed').heldUntil, isNull);
      expect(byTitle('held').heldUntil, holdEnd);
      expect(byTitle('held').snoozedUntil, isNull);
      expect(byTitle('old key').snoozedUntil, snoozeEnd + 1);
      expect(byTitle('plain').snoozedUntil, isNull);
      expect(byTitle('plain').heldUntil, isNull);
      expect(
        await _count(
          d,
          'messages',
          where: 'snoozed_until IS NOT NULL OR held_until IS NOT NULL',
        ),
        3,
        reason: 'the entry of a row that does not exist is dropped',
      );

      final history = await d.getAllHistory();
      expect(history.map((h) => h.title), [
        'history newer',
        'history saved',
        'history no archived_at',
      ]);
      expect(history.map((h) => h.saved), [false, true, false]);
      expect(history.map((h) => h.isRemoved), everyElement(isTrue));
      expect(history[1].archivedAt!.millisecondsSinceEpoch, (ts + 100) * 1000);
      expect(history[2].archivedAt, isNull);
      expect(history[2].timestamp.millisecondsSinceEpoch, (ts - 40) * 1000);
      // Archived rows hold no deadline, and their ids are above every active
      // row id so a later row can never take one of them.
      expect(
        await _count(
          d,
          'messages',
          where:
              "state = 'archived' AND (snoozed_until IS NOT NULL OR held_until IS NOT NULL)",
        ),
        0,
      );
      expect(
        await _count(
          d,
          'messages',
          where: "state = 'archived' AND row_id <= 5",
        ),
        0,
      );
      // The old tables are gone, the version number moved with the copy and
      // the preferences keys were removed after the commit.
      expect(await _names(d, 'table'), ['app_icons', 'messages']);
      final version = await d.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, 10);
      expect(legacy.reads, 1);
      expect(legacy.cleared, isTrue);
    });

    test('icons move into app_icons, the newest one of each package', () async {
      final (d, _) = await upgraded(_FakeLegacy());
      addTearDown(d.close);
      final icons = {
        for (final r
            in await d
                .customSelect('SELECT package, icon FROM app_icons')
                .get())
          r.read<String>('package'): r.read<String>('icon'),
      };
      expect(icons, {'pkg.a': 'ICON_A_NEW', 'pkg.c': 'ICON_C'});
      // Rows have no icon column; the store joins the icon on read.
      final columns = [
        for (final r
            in await d.customSelect('PRAGMA table_info(messages)').get())
          r.read<String>('name'),
      ];
      expect(columns, isNot(contains('icon_data')));
      expect(
        (await d.getAllNotifications())
            .where((n) => n.packageName == 'pkg.a')
            .map((n) => n.iconData),
        everyElement('ICON_A_NEW'),
      );
      expect(
        (await d.getAllHistory())
            .firstWhere((h) => h.packageName == 'pkg.a')
            .iconData,
        'ICON_A_NEW',
      );
    });

    test('the indexes exist after the upgrade', () async {
      final (d, _) = await upgraded(_FakeLegacy());
      addTearDown(d.close);
      expect(await _names(d, 'index'), [
        'idx_messages_package_id',
        'idx_messages_state_archived_at',
        'idx_messages_state_timestamp',
      ]);
    });

    test('an empty schema 9 file upgrades', () async {
      final (d, legacy) = await upgraded(_FakeLegacy(), seed: (_) async {});
      addTearDown(d.close);
      expect(await _count(d, 'messages'), 0);
      expect(legacy.cleared, isTrue);
    });

    test('unreadable preferences stop the upgrade and lose nothing', () async {
      final schema = await verifier.schemaAt(9);
      final old = GeneratedHelper().databaseForVersion(
        schema.newConnection(),
        9,
      );
      await seedRich(old);
      await old.close();
      final failing = _FakeLegacy(failRead: true);
      final broken = db.AppDatabase(
        executor: schema.newConnection(),
        legacyDeadlines: failing,
      );
      await expectLater(broken.getAllNotifications(), throwsA(anything));
      await broken.close();

      // Still schema 9 with every row; the next start can try again.
      final again = GeneratedHelper().databaseForVersion(
        schema.newConnection(),
        9,
      );
      expect(await _count(again, 'notifications'), 5);
      expect(await _count(again, 'notification_history'), 3);
      final version =
          await again.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, 9);
      await again.close();

      final retry = db.AppDatabase(
        executor: schema.newConnection(),
        legacyDeadlines: _FakeLegacy(),
      );
      addTearDown(retry.close);
      expect(await retry.getAllNotifications(), hasLength(5));
      expect(await retry.getAllHistory(), hasLength(3));
    });

    test('a preferences key of the wrong type is ignored', () async {
      SharedPreferences.setMockInitialValues({
        db.legacySnoozedKey: 5,
        db.legacyHeldKey: '{"p|a#1": 99}',
      });
      final read = await const db.PrefsLegacyDeadlineSource().read();
      expect(read.snoozed, isEmpty);
      expect(read.held, {'p|a#1': 99});
    });

    test('a failure inside the copy rolls everything back', () async {
      final schema = await verifier.schemaAt(9);
      final old = GeneratedHelper().databaseForVersion(
        schema.newConnection(),
        9,
      );
      await seedRich(old);
      // Makes the step that creates the new table fail after the transaction
      // has started.
      await old.customStatement('CREATE TABLE app_icons (x INTEGER)');
      await old.close();
      final broken = db.AppDatabase(
        executor: schema.newConnection(),
        legacyDeadlines: _FakeLegacy(
          deadlines: const db.LegacyDeadlines(snoozed: {'pkg.a|n2#2': 1}),
        ),
      );
      await expectLater(broken.getAllNotifications(), throwsA(anything));
      await broken.close();

      final again = GeneratedHelper().databaseForVersion(
        schema.newConnection(),
        9,
      );
      expect(await _count(again, 'notifications'), 5);
      expect(await _count(again, 'notification_history'), 3);
      expect(await _names(again, 'table'), contains('app_icons'));
      expect(await _names(again, 'table'), isNot(contains('messages')));
      final version =
          await again.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, 9);
      await again.close();
    });

    test(
      'a failed cleanup of the old keys does not undo the upgrade',
      () async {
        final (d, legacy) = await upgraded(
          _FakeLegacy(
            deadlines: const db.LegacyDeadlines(
              snoozed: {'pkg.a|n2#2': snoozeEnd},
            ),
            failClear: true,
          ),
        );
        addTearDown(d.close);
        expect(legacy.cleared, isFalse);
        expect(await _count(d, 'messages'), 8);
        expect(
          (await d.getAllNotifications()).any((n) => n.snoozedUntil != null),
          isTrue,
        );
      },
    );

    test('rows added after the upgrade never reuse a row id', () async {
      final (d, _) = await upgraded(_FakeLegacy());
      addTearDown(d.close);
      await d.insertHistory(
        db.NotificationHistoryCompanion.insert(
          id: 'new',
          packageName: 'pkg.z',
          appName: 'Z',
          title: 'imported later',
          body: 'b',
          timestamp: DateTime(2026, 5, 5),
        ),
      );
      final ids = [
        for (final r
            in await d.customSelect('SELECT row_id FROM messages').get())
          r.read<int>('row_id'),
      ];
      expect(ids.toSet(), hasLength(ids.length));
    });
  }, skip: available ? null : 'libsqlite3 is not available');

  group('PrefsLegacyDeadlineSource', () {
    test('reads both maps and removes both keys', () async {
      SharedPreferences.setMockInitialValues({
        db.legacySnoozedKey: '{"pkg.a|n2#2": 1000, "bad": "x", "f": 1.5}',
        db.legacyHeldKey: '{"pkg.b|n3#3": 2000}',
        'unrelated': 'kept',
      });
      const source = db.PrefsLegacyDeadlineSource();
      final read = await source.read();
      expect(read.snoozed, {'pkg.a|n2#2': 1000});
      expect(read.held, {'pkg.b|n3#3': 2000});
      await source.clear();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'unrelated'});
    });

    test('corrupt or missing values read as empty', () async {
      SharedPreferences.setMockInitialValues({db.legacyHeldKey: '{not json'});
      final read = await const db.PrefsLegacyDeadlineSource().read();
      expect(read.snoozed, isEmpty);
      expect(read.held, isEmpty);
    });
  });
}

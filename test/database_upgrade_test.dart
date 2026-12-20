import 'dart:ffi' show DynamicLibrary;
import 'dart:io' show Platform;

import 'package:drift/drift.dart' show GeneratedDatabase;
import 'package:drift_dev/api/migrations_native.dart' show SchemaVerifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' as db;

import 'generated_migrations/schema.dart' show GeneratedHelper;

// Upgrade harness (#129). From schema 9 onward an upgrade must keep every
// notification, history entry and bookmark. Dropping a table is not allowed.
//
// How to extend when a new schema version N is added:
//  1. Bump `schemaVersion` and write the migration step in `app_database.dart`.
//  2. Run `dart run drift_dev schema dump lib/database/app_database.dart drift_schemas/`
//     and `dart run drift_dev schema generate drift_schemas/ test/generated_migrations/`.
//     Commit the new `drift_schema_vN.json` and `schema_vN.dart`.
//  3. Add a seed function for the previous version's shape if it changed and
//     a `case` for it in the loop below. The test starts at every version in
//     `GeneratedHelper.versions` (9 ... N), seeds it, migrates it to
//     `AppDatabase.schemaVersion` and checks that no row and no bookmark is
//     lost. If a step renames or reshapes a table, update the SQL in
//     `_count` for the versions after the change, but never loosen the
//     expectations to allow data loss.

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

Future<int> _count(GeneratedDatabase d, String table, {bool? saved}) async {
  final where = saved == null ? '' : ' WHERE saved = ${saved ? 1 : 0}';
  final row =
      await d
          .customSelect('SELECT COUNT(*) AS c FROM $table$where')
          .getSingle();
  return row.read<int>('c');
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
          default:
            fail('Add a seed function for schema $from');
        }
        await old.close();

        final current = db.AppDatabase(executor: schema.newConnection());
        // Runs the real onUpgrade (a no-op while current == 9) and checks the
        // resulting structure against the snapshot of the current version.
        // It throws if drift_schemas/ has no snapshot for that version.
        await verifier.migrateAndValidate(current, current.schemaVersion);
        // Data must survive. Counts and bookmarks are checked after the
        // migration, through the same connection that was migrated.
        expect(await _count(current, 'notifications'), _active);
        expect(
          await _count(current, 'notifications', saved: true),
          _activeSaved,
        );
        expect(await _count(current, 'notification_history'), _history);
        expect(
          await _count(current, 'notification_history', saved: true),
          _historySaved,
        );
        await current.close();
      });
    }
  }, skip: available ? null : 'libsqlite3 is not available');
}

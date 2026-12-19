import 'dart:ffi' show DynamicLibrary;
import 'dart:io' show Platform;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/services/share_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show Harness, note;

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

class _FakeShare implements ShareDelegate {
  final shared = <String>[];
  final subjects = <String?>[];

  @override
  Future<void> shareText(String text, {String? subject}) async {
    shared.add(text);
    subjects.add(subject);
  }
}

db.NotificationsCompanion _row(String pkg, String id) =>
    db.NotificationsCompanion.insert(
      id: id,
      packageName: pkg,
      appName: pkg,
      title: 't',
      body: 'b',
      timestamp: DateTime(2026),
    );

db.NotificationHistoryCompanion _hist(
  String pkg,
  String id,
  DateTime archived,
) => db.NotificationHistoryCompanion.insert(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: 't',
  body: 'b',
  timestamp: DateTime(2020),
  archivedAt: Value(archived),
);

bool _isSaved(Value<bool> v) => v.present && v.value;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final skip = _sqliteAvailable() ? null : 'libsqlite3 not available';

  test('model map round-trip and copyWith keep saved', () {
    final n = AppNotification(
      id: '1',
      packageName: 'com.a',
      appName: 'A',
      title: 't',
      body: 'b',
      timestamp: DateTime.fromMillisecondsSinceEpoch(1000),
      saved: true,
    );
    expect(AppNotification.fromMap(n.toMap()).saved, isTrue);
    expect(n.copyWith(title: 'x').saved, isTrue);
    expect(n.copyWith(saved: false).saved, isFalse);
    expect(AppNotification.fromMap({'id': 1}).saved, isFalse);
  });

  test(
    'share text has app, title, body and time; delegate is called',
    () async {
      final n = AppNotification(
        id: '1',
        packageName: 'com.a',
        appName: 'Chat',
        title: 'Hello',
        body: 'World',
        timestamp: DateTime(2026, 1, 2, 15, 4),
      );
      final text = ShareService.format(n);
      expect(text.split('\n'), [
        'Chat',
        'Hello',
        'World',
        'Jan 2, 2026 - 3:04 PM',
      ]);

      final fake = _FakeShare();
      final previous = ShareService.instance;
      ShareService.instance = fake;
      addTearDown(() => ShareService.instance = previous);
      await ShareService.share(n);
      expect(fake.shared, [text]);
      expect(fake.subjects, ['Hello']);
    },
  );

  group('provider', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('toggleSaved is keyed by package and survives clear-all', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(note('7', pkg: 'com.a'));
      await h.provider.debugIngest(note('7', pkg: 'com.b'));

      await h.provider.toggleSaved('com.a', '7');
      expect(h.provider.savedNotifications.map((n) => n.packageName), [
        'com.a',
      ]);
      expect(_isSaved(h.store.active['com.a|7']!.saved), isTrue);
      expect(_isSaved(h.store.active['com.b|7']!.saved), isFalse);

      await h.provider.clearAllNotifications();
      expect(h.provider.notifications, isEmpty);
      expect(_isSaved(h.store.history['com.a|7']!.saved), isTrue);
      expect(h.provider.savedNotifications.single.packageName, 'com.a');

      await h.provider.toggleSaved('com.a', '7');
      expect(h.provider.savedNotifications, isEmpty);
      expect(_isSaved(h.store.history['com.a|7']!.saved), isFalse);
    });

    test('a re-post of a saved notification keeps it saved', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(note('7'));
      await h.provider.toggleSaved('com.a', '7');
      expect(h.provider.isSaved('com.a', '7'), isTrue);

      // Android re-posts the same package + id (e.g. a progress update).
      await h.provider.debugIngest(note('7', title: 'updated'));
      expect(h.provider.notifications.single.title, 'updated');
      expect(h.provider.isSaved('com.a', '7'), isTrue);
      expect(h.provider.savedNotifications.single.title, 'updated');
      expect(_isSaved(h.store.active['com.a|7']!.saved), isTrue);

      // Toggling now un-saves instead of silently doing nothing.
      await h.provider.toggleSaved('com.a', '7');
      expect(h.provider.isSaved('com.a', '7'), isFalse);
    });
  });

  group('real SQLite', () {
    test('setSaved persists per package and id', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      final store = DriftNotificationStore(d);
      await d.insertNotification(_row('com.a', '7'));
      await d.insertNotification(_row('com.b', '7'));
      await store.setSaved('com.a', '7', true);
      final rows = {
        for (final r in await d.getAllNotifications()) r.packageName: r.saved,
      };
      expect(rows, {'com.a': true, 'com.b': false});
      await store.setSaved('com.a', '7', false);
      expect((await d.getAllNotifications()).any((r) => r.saved), isFalse);
    }, skip: skip);

    test('re-inserting the same package and id keeps it saved', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      await d.insertNotification(_row('com.a', '7'));
      await d.setSaved('com.a', '7', true);

      // The provider omits `saved` when false, as for a fresh Android post.
      await d.insertNotification(_row('com.a', '7'));
      final rows = await d.select(d.notifications).get();
      expect(rows.single.saved, isTrue);
    });

    test('pruning and clear-history keep saved items', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      final old = DateTime.now().subtract(const Duration(days: 60));
      await d.insertHistory(_hist('com.a', 'keep', old));
      await d.insertHistory(_hist('com.a', 'drop', old));
      await d.setSaved('com.a', 'keep', true);

      await d.deleteHistoryOlderThan(
        DateTime.now().subtract(const Duration(days: 7)),
      );
      expect((await d.getAllHistory()).map((h) => h.id), ['keep']);

      await d.insertHistory(_hist('com.a', 'other', old));
      await d.clearHistory();
      final left = await d.getAllHistory();
      expect(left.map((h) => h.id), ['keep']);
      expect(left.single.saved, isTrue);
    }, skip: skip);

    test('upgrade from schema 6 keeps rows and adds saved', () async {
      final cols = [
        'id TEXT NOT NULL',
        'package_name TEXT NOT NULL',
        'app_name TEXT NOT NULL',
        'title TEXT NOT NULL',
        'body TEXT NOT NULL',
        'timestamp INTEGER NOT NULL',
        'icon_data TEXT NULL',
        'is_removed INTEGER NOT NULL DEFAULT 0',
        'key TEXT NULL',
        'has_content_intent INTEGER NOT NULL DEFAULT 0',
        'channel_id TEXT NULL',
        'channel_name TEXT NULL',
      ];
      final posted = DateTime(2025, 6, 1).millisecondsSinceEpoch ~/ 1000;
      final d = db.AppDatabase(
        executor: NativeDatabase.memory(
          setup: (raw) {
            raw.execute(
              'CREATE TABLE notifications (${cols.join(', ')}, '
              'PRIMARY KEY (package_name, id))',
            );
            raw.execute(
              'CREATE TABLE notification_history (${cols.join(', ')}, '
              'archived_at INTEGER NULL, PRIMARY KEY (package_name, id))',
            );
            raw.execute(
              'CREATE INDEX idx_notifications_timestamp ON notifications (timestamp DESC)',
            );
            raw.execute(
              'CREATE INDEX idx_notifications_package ON notifications (package_name)',
            );
            raw.execute(
              'CREATE INDEX idx_history_timestamp ON notification_history (timestamp DESC)',
            );
            raw.execute(
              'CREATE INDEX idx_history_archived_at ON notification_history (archived_at DESC)',
            );
            raw.execute(
              "INSERT INTO notifications (id, package_name, app_name, title, body, timestamp) "
              "VALUES ('1', 'com.a', 'A', 'first', 'b1', $posted)",
            );
            raw.execute(
              "INSERT INTO notification_history (id, package_name, app_name, title, body, timestamp, archived_at) "
              "VALUES ('9', 'com.a', 'A', 'hist', 'hb', $posted, $posted)",
            );
            raw.execute('PRAGMA user_version = 6');
          },
        ),
      );
      addTearDown(d.close);

      final active = await d.getAllNotifications();
      expect(active.single.title, 'first');
      expect(active.single.saved, isFalse);
      final history = await d.getAllHistory();
      expect(history.single.title, 'hist');
      expect(history.single.saved, isFalse);

      await d.setSaved('com.a', '1', true);
      expect((await d.getAllNotifications()).single.saved, isTrue);

      final version = await d.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, 7);
      for (final table in ['notifications', 'notification_history']) {
        final names =
            (await d.customSelect('PRAGMA table_info($table)').get())
                .map((r) => r.read<String>('name'))
                .toList();
        expect(names, contains('saved'));
      }
    }, skip: skip);
  });
}

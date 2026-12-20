import 'dart:convert' show jsonDecode, utf8;
import 'dart:typed_data' show Uint8List;

import 'package:drift/drift.dart' show OrderingTerm, Value, driftRuntimeOptions;
import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/message_key.dart' show MessageKey;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/services/backup_service.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/utils/quiet_hours.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart'
    show FakeIcons, FakeService, note, rule, settle, sqliteSkip;

// Schema 10 (#130): one `messages` table with a state column, icons in
// `app_icons`, snooze and hold as columns of the row, backup format 2.

AppNotification _n(
  String id, {
  String pkg = 'com.a',
  String title = 'T',
  String body = 'B',
  int minute = 0,
  String? iconData,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: title,
  body: body,
  timestamp: DateTime(2026, 1, 5, 10, minute),
  iconData: iconData,
);

Uint8List _utf8(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Two providers on one database (a restart) use two connections in a test.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NotificationProvider.loadRetryDelay = Duration.zero;
  });

  NotificationProvider providerOn(
    db.AppDatabase d, {
    DateTime Function()? clock,
  }) {
    final p = NotificationProvider(
      notificationService: FakeService(),
      iconCacheService: FakeIcons(),
      store: DriftNotificationStore(d),
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
      clock: clock,
    );
    addTearDown(p.dispose);
    return p;
  }

  db.AppDatabase memory() {
    final d = db.AppDatabase(
      executor: NativeDatabase.memory(),
      legacyDeadlines: const db.PrefsLegacyDeadlineSource(),
    );
    addTearDown(d.close);
    return d;
  }

  Future<List<db.StoredMessage>> rows(db.AppDatabase d) =>
      (d.select(d.messages)
        ..orderBy([(t) => OrderingTerm(expression: t.rowId)])).get();

  group('one row per message', () {
    test('dismiss and undo change the state of the same row', () async {
      final d = memory();
      final p = providerOn(d);
      await p.debugIngest(note('7', pkg: 'com.a', title: 'A'));
      await settle(p);
      final before = await rows(d);
      expect(before.single.state, 'active');
      final rowId = before.single.rowId;

      await p.removeNotification('7', packageName: 'com.a');
      final archived = await rows(d);
      expect(archived, hasLength(1), reason: 'no copy: still one row');
      expect(archived.single.rowId, rowId);
      expect(archived.single.state, 'archived');
      expect(archived.single.archivedAt, isNotNull);
      expect(p.notifications, isEmpty);
      expect(p.notificationHistory, hasLength(1));

      await p.restoreNotification(p.notificationHistory.single);
      final restored = await rows(d);
      expect(restored, hasLength(1));
      expect(restored.single.rowId, rowId);
      expect(restored.single.state, 'active');
      expect(restored.single.archivedAt, isNull);
      expect(restored.single.key, isNull);
      expect(p.notifications.single.rowId, rowId);
      expect(p.notificationHistory, isEmpty);
    });

    test('dismissing keeps the bookmark and drops snooze and hold', () async {
      final d = memory();
      final store = DriftNotificationStore(d);
      await store.insertNotification(
        db.NotificationsCompanion.insert(
          rowId: const Value(10),
          id: '1',
          packageName: 'com.a',
          appName: 'A',
          title: 't',
          body: 'b',
          timestamp: DateTime(2026, 1, 1),
          saved: const Value(true),
        ),
      );
      await store.setSnoozes({10: 5000});
      await store.setHolds({10: 6000});
      await store.insertHistory(
        db.NotificationHistoryCompanion.insert(
          rowId: const Value(10),
          id: '1',
          packageName: 'com.a',
          appName: 'A',
          title: 't',
          body: 'b',
          timestamp: DateTime(2026, 1, 1),
          archivedAt: Value(DateTime(2026, 1, 2)),
        ),
      );
      // The provider deletes the active row after archiving it: that must not
      // delete the archived one.
      await store.deleteNotificationRow(10);
      final r = (await rows(d)).single;
      expect(r.state, 'archived');
      expect(r.saved, isTrue);
      expect(r.snoozedUntil, isNull);
      expect(r.heldUntil, isNull);
    });

    test(
      'importing adds archived rows and never duplicates a message',
      () async {
        final d = memory();
        final store = DriftNotificationStore(d);
        final e = db.NotificationHistoryCompanion.insert(
          id: '1',
          packageName: 'com.a',
          appName: 'A',
          title: 't',
          body: 'b',
          timestamp: DateTime(2026, 1, 1),
          archivedAt: Value(DateTime(2026, 2, 1)),
        );
        expect(await store.importHistory([e]), 1);
        expect(await store.importHistory([e]), 0);
        expect((await rows(d)).single.state, 'archived');
      },
    );

    test(
      'dismissing a message already in history keeps the active id',
      () async {
        final d = memory();
        final store = DriftNotificationStore(d);
        db.NotificationsCompanion active(int rowId) =>
            db.NotificationsCompanion.insert(
              rowId: Value(rowId),
              id: '1',
              packageName: 'com.a',
              appName: 'A',
              title: 't',
              body: 'b',
              timestamp: DateTime(2026, 1, 1),
            );
        db.NotificationHistoryCompanion entry(int rowId) =>
            db.NotificationHistoryCompanion.insert(
              rowId: Value(rowId),
              id: '1',
              packageName: 'com.a',
              appName: 'A',
              title: 't',
              body: 'b',
              timestamp: DateTime(2026, 1, 1),
              archivedAt: Value(DateTime(2026, 1, 2)),
            );
        // The same message is archived (row 1, bookmarked) and active (row 10).
        await store.insertNotification(active(1));
        await store.insertHistory(entry(1));
        await store.setSaved('com.a', '1', true);
        await store.insertNotification(active(10));

        await store.insertHistory(entry(10));
        var stored = await rows(d);
        expect(stored, hasLength(1), reason: 'one message, one row');
        expect(stored.single.rowId, 10);
        expect(stored.single.state, 'archived');
        expect(stored.single.saved, isTrue, reason: 'the bookmark is kept');

        // Undo restores the row the app holds, and a second dismissal finds it.
        await store.restoreFromHistory([
          db.NotificationsCompanion.insert(
            rowId: const Value(10),
            id: '1',
            packageName: 'com.a',
            appName: 'A',
            title: 't',
            body: 'b',
            timestamp: DateTime(2026, 1, 1),
          ),
        ]);
        stored = await rows(d);
        expect(stored.single.rowId, 10);
        expect(stored.single.state, 'active');
        await store.insertHistory(entry(10));
        stored = await rows(d);
        expect(stored, hasLength(1));
        expect(stored.single.state, 'archived');
      },
    );

    test('history retention and clear leave active rows alone', () async {
      final d = memory();
      final store = DriftNotificationStore(d);
      final old = DateTime.now().subtract(const Duration(days: 90));
      await store.insertNotification(
        db.NotificationsCompanion.insert(
          id: 'act',
          packageName: 'com.a',
          appName: 'A',
          title: 'old but active',
          body: '',
          timestamp: old,
        ),
      );
      await store.insertHistory(
        db.NotificationHistoryCompanion.insert(
          id: 'arc',
          packageName: 'com.a',
          appName: 'A',
          title: 'old archived',
          body: '',
          timestamp: old,
          archivedAt: Value(old),
        ),
      );
      await store.deleteHistoryOlderThan(DateTime.now());
      expect((await rows(d)).map((r) => r.title), ['old but active']);
      await store.insertHistory(
        db.NotificationHistoryCompanion.insert(
          id: 'arc2',
          packageName: 'com.a',
          appName: 'A',
          title: 'x',
          body: '',
          timestamp: old,
        ),
      );
      await store.clearHistory();
      expect((await rows(d)).map((r) => r.title), ['old but active']);
      await store.clearNotifications();
      expect(await rows(d), isEmpty);
    });
  }, skip: sqliteSkip);

  group('icons live in app_icons', () {
    test('one icon per package, shared by its rows', () async {
      final d = memory();
      final store = DriftNotificationStore(d);
      for (var i = 0; i < 3; i++) {
        await store.insertNotification(
          db.NotificationsCompanion.insert(
            id: 'n$i',
            packageName: 'com.a',
            appName: 'A',
            title: 't$i',
            body: '',
            timestamp: DateTime(2026, 1, 1, 0, i),
            iconData: Value(i == 2 ? null : 'ICON$i'),
          ),
        );
      }
      final icons = await d.select(d.appIcons).get();
      expect(icons.single.package, 'com.a');
      expect(
        icons.single.icon,
        'ICON1',
        reason: 'the last icon sent wins; a post without one keeps it',
      );
      final active = await d.getAllNotifications();
      expect(active.map((n) => n.iconData), everyElement('ICON1'));
      final columns = [
        for (final c
            in await d.customSelect('PRAGMA table_info(messages)').get())
          c.read<String>('name'),
      ];
      expect(columns, isNot(contains('icon_data')));
    });

    test('an archived row reads the icon of its package', () async {
      final d = memory();
      final store = DriftNotificationStore(d);
      await store.insertHistory(
        db.NotificationHistoryCompanion.insert(
          id: '1',
          packageName: 'com.b',
          appName: 'B',
          title: 't',
          body: '',
          timestamp: DateTime(2026, 1, 1),
          iconData: const Value('ICON_B'),
        ),
      );
      expect((await d.getAllHistory()).single.iconData, 'ICON_B');
    });
  }, skip: sqliteSkip);

  group('snooze and hold are columns of the row', () {
    test(
      'a snooze survives a restart and leaves no preferences entry',
      () async {
        final d = memory();
        final p = providerOn(d);
        await p.addRule(
          rule({
            'action': 'snooze',
            'snoozeMinutes': 60,
            'anyWords': ['later'],
          }),
        );
        await p.debugIngest(note('1', title: 'later x'));
        await p.debugIngest(note('2', title: 'now'));
        await settle(p);
        expect(p.notifications.map((n) => n.id), ['2']);
        final stored = await rows(d);
        final snoozed = stored.singleWhere((r) => r.snoozedUntil != null);
        expect(snoozed.id, '1');
        expect(
          snoozed.snoozedUntil! > DateTime.now().millisecondsSinceEpoch,
          isTrue,
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(db.legacySnoozedKey), isNull);

        // A new provider on the same database still hides it.
        final again = providerOn(d);
        await again.loadNotifications();
        expect(again.notifications.map((n) => n.id), ['2']);
        expect(
          again.exportableNotifications.map((n) => n.id),
          unorderedEquals(['1', '2']),
        );
      },
    );

    test('an expired snooze is cleared in the database', () async {
      final d = memory();
      final store = DriftNotificationStore(d);
      await store.insertNotification(
        db.NotificationsCompanion.insert(
          rowId: const Value(1),
          id: '1',
          packageName: 'com.a',
          appName: 'A',
          title: 't',
          body: '',
          timestamp: DateTime(2026, 1, 1),
        ),
      );
      await store.setSnoozes({1: 1000}); // long over
      final p = providerOn(d);
      await p.loadNotifications();
      await settle(p);
      expect(p.notifications.map((n) => n.id), ['1']);
      expect((await rows(d)).single.snoozedUntil, isNull);
    });

    test('a hold survives a restart; releasing clears the column', () async {
      final night = DateTime(2026, 1, 5, 23);
      final d = memory();
      final p = providerOn(d, clock: () => night);
      await p.setQuietHours(
        const QuietHoursConfig(
          enabled: true,
          startMinute: 22 * 60,
          endMinute: 7 * 60,
        ),
      );
      await p.setLowPriority('com.promo', true);
      await p.debugIngest(
        _n('1', pkg: 'com.promo', title: 'Sale').copyWith(timestamp: night),
      );
      await settle(p);
      expect(p.notifications, isEmpty);
      expect(p.heldNotifications.map((n) => n.id), ['1']);
      final held = (await rows(d)).single;
      expect(held.heldUntil, DateTime(2026, 1, 6, 7).millisecondsSinceEpoch);
      expect(
        (await SharedPreferences.getInstance()).getString(db.legacyHeldKey),
        isNull,
      );

      final again = providerOn(d, clock: () => night);
      await again.testInitialize();
      await settle(again);
      expect(again.heldNotifications.map((n) => n.id), ['1']);
      expect(again.notifications, isEmpty);

      await again.releaseHeld();
      await settle(again);
      expect((await rows(d)).single.heldUntil, isNull);
      expect(again.notifications.map((n) => n.id), ['1']);
    });

    test('old preferences keys are removed after the first read', () async {
      SharedPreferences.setMockInitialValues({
        db.legacySnoozedKey: '{"com.a|1#1": 1}',
        db.legacyHeldKey: '{}',
        'other': 'kept',
      });
      final d = memory();
      final p = providerOn(d);
      await p.loadNotifications();
      await settle(p);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'other'});
    });
  }, skip: sqliteSkip);

  group('search', () {
    test('finds active and archived messages by title, text or app', () async {
      final d = memory();
      final store = DriftNotificationStore(d);
      Future<void> active(
        String id,
        String title,
        String body, {
        String app = 'Mail',
      }) => store.insertNotification(
        db.NotificationsCompanion.insert(
          id: id,
          packageName: 'com.$app',
          appName: app,
          title: title,
          body: body,
          timestamp: DateTime(2026, 1, 1, 0, int.parse(id)),
        ),
      );
      await active('1', 'Invoice paid', 'Your INVOICE 123 is paid');
      await active('2', 'Hello', '100% sure', app: 'Chat');
      await active('3', 'Hello again', 'a_b');
      await store.insertHistory(
        db.NotificationHistoryCompanion.insert(
          id: '9',
          packageName: 'com.Mail',
          appName: 'Mail',
          title: 'Old invoice',
          body: '',
          timestamp: DateTime(2025, 1, 1),
          archivedAt: Value(DateTime(2025, 1, 2)),
        ),
      );
      List<String> ids(Iterable<Object> rows) => [
        for (final r in rows)
          r is db.Notification ? r.id : (r as db.NotificationHistoryData).id,
      ];
      expect(ids(await store.searchNotifications('invoice')), ['1']);
      expect(ids(await store.searchHistory('invoice')), ['9']);
      expect(ids(await store.searchNotifications('chat')), [
        '2',
      ], reason: 'app name');
      expect(ids(await store.searchNotifications('hello')), [
        '3',
        '2',
      ], reason: 'newest first');
      expect(ids(await store.searchNotifications('100%')), [
        '2',
      ], reason: '% is literal');
      expect(ids(await store.searchNotifications('a_b')), [
        '3',
      ], reason: '_ is literal');
      expect(await store.searchNotifications('a%b'), isEmpty);
      expect(await store.searchNotifications('   '), isEmpty);
      expect(await store.searchNotifications('nothing like this'), isEmpty);
      // Search follows the state of the row.
      await store.insertHistory(
        db.NotificationHistoryCompanion.insert(
          rowId: Value((await d.getAllNotifications()).last.rowId),
          id: '1',
          packageName: 'com.Mail',
          appName: 'Mail',
          title: 'Invoice paid',
          body: 'Your INVOICE 123 is paid',
          timestamp: DateTime(2026, 1, 1, 0, 1),
          archivedAt: Value(DateTime(2026, 2, 1)),
        ),
      );
      expect(await store.searchNotifications('invoice'), isEmpty);
      expect(ids(await store.searchHistory('invoice')), ['1', '9']);
    });
  }, skip: sqliteSkip);

  group('backup format 2', () {
    test('export records the state of each message', () {
      final active = _n('1', title: 'live');
      final archived = _n('2', title: 'dismissed', minute: 1);
      final text = BackupService.build(
        notifications: [active, archived],
        rules: const [],
        activeKeys: {MessageKey.of(active).dedupeKey},
        now: DateTime.utc(2026, 1, 6),
      );
      final map = jsonDecode(text) as Map<String, Object?>;
      expect(map['format'], 2);
      final list = (map['notifications'] as List).cast<Map<String, Object?>>();
      expect(
        {for (final e in list) e['title']: e['state']},
        {'live': 'active', 'dismissed': 'archived'},
      );
      // Nothing transient or heavy: no icon, snooze or hold.
      for (final e in list) {
        expect(e.keys, isNot(contains('iconData')));
        expect(e.keys, isNot(contains('snoozedUntil')));
        expect(e.keys, isNot(contains('heldUntil')));
      }
    });

    test('format 2 is read, an unknown state is an invalid entry', () {
      final c = BackupService.parse(
        _utf8('''
{"app":"notification_hub","format":2,"notifications":[
 {"package":"com.a","id":"1","title":"a","body":"","timestamp":"2026-01-01T00:00:00Z","state":"active"},
 {"package":"com.a","id":"2","title":"b","body":"","timestamp":"2026-01-01T00:00:00Z","state":"archived"},
 {"package":"com.a","id":"3","title":"c","body":"","timestamp":"2026-01-01T00:00:00Z","state":"deleted"}
]}'''),
      );
      expect(c.notifications.map((n) => n.id), ['1', '2']);
      expect(c.skippedNotifications, 1);
    });

    test('format 1 (no state) and the bare list are still read', () {
      final v1 = BackupService.parse(
        _utf8('''
{"app":"notification_hub","format":1,"notifications":[
 {"package":"com.a","id":"1","title":"a","body":"","timestamp":"2026-01-01T00:00:00Z","saved":true}
]}'''),
      );
      expect(v1.notifications.single.saved, isTrue);
      final bare = BackupService.parse(
        _utf8(
          '[{"package":"com.a","id":"1","title":"a","body":"","timestamp":"2026-01-01T00:00:00Z"}]',
        ),
      );
      expect(bare.notifications, hasLength(1));
    });

    test('a state in a format 1 file is ignored, as before', () {
      final c = BackupService.parse(
        _utf8('''
{"app":"notification_hub","format":1,"notifications":[
 {"package":"com.a","id":"1","title":"a","body":"","timestamp":"2026-01-01T00:00:00Z","state":"whatever"}
]}'''),
      );
      expect(c.notifications, hasLength(1));
    });

    test('export then import through the real store', () async {
      final source = memory();
      final p = providerOn(source);
      await p.debugIngest(note('1', pkg: 'com.a', title: 'live', body: 'x'));
      await p.debugIngest(note('2', pkg: 'com.a', title: 'gone', body: 'y'));
      await settle(p);
      await p.removeNotification('2', packageName: 'com.a');
      await p.toggleSavedMessage(p.notifications.single);
      final text = BackupService.build(
        notifications: p.exportableNotifications,
        activeKeys: p.activeMessageKeys,
        rules: const [],
      );
      final states = {
        for (final e in (jsonDecode(text) as Map)['notifications'] as List)
          (e as Map)['title']: e['state'],
      };
      expect(states, {'live': 'active', 'gone': 'archived'});

      final target = memory();
      final q = providerOn(target);
      final result = await q.importBackup(BackupService.parse(_utf8(text)));
      expect(result.imported, 2);
      final stored = await rows(target);
      expect(stored.map((r) => r.state), everyElement('archived'));
      expect(
        {for (final r in stored) r.title: r.saved},
        {'live': true, 'gone': false},
      );
      // Importing again adds nothing.
      expect(
        (await q.importBackup(BackupService.parse(_utf8(text)))).imported,
        0,
      );
    });

    test('an old format 1 backup imports through the real store', () async {
      final target = memory();
      final q = providerOn(target);
      final old = _utf8('''
{"app":"notification_hub","format":1,"exportedAt":"2026-01-01T00:00:00Z","notifications":[
 {"package":"com.a","appName":"A","id":"1","title":"old","body":"b","timestamp":"2026-01-01T00:00:00Z","saved":true},
 {"package":"com.a","appName":"A","id":"2","title":"old 2","body":"b","timestamp":"2026-01-01T00:01:00Z","saved":false}
],"rules":[]}''');
      final result = await q.importBackup(BackupService.parse(old));
      expect(result.imported, 2);
      final stored = await rows(target);
      expect(stored.map((r) => r.state), everyElement('archived'));
      expect(stored.where((r) => r.saved).map((r) => r.title), ['old']);
      expect(stored.every((r) => r.archivedAt != null), isTrue);
    });
  }, skip: sqliteSkip);
}

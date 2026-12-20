import 'dart:convert' show jsonDecode, utf8;
import 'dart:typed_data' show Uint8List;

import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/services/backup_service.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/utils/notification_selection.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart'
    show FakeIcons, FakeService, note, rule, settle, sqliteSkip;

/// An app that reuses a notification id must never overwrite another message:
/// each active notification is its own row, and a post only updates the row it
/// is the live update of (same package, id and tray key).
void main() {
  WidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NotificationProvider.loadRetryDelay = Duration.zero;
  });

  // Every post of package com.a id 7 has the same Android tray key, as a real
  // app's posts of one notification have.
  AppNotification msg(
    String title, {
    int minute = 0,
    String id = '7',
    String key = 'k7',
    String? body,
  }) => note(
    id,
    title: title,
    body: body ?? 'body of $title',
  ).copyWith(timestamp: DateTime(2026, 1, 1, 10, minute), key: key);

  Future<(NotificationProvider, db.AppDatabase, FakeService)> real() async {
    final d = db.AppDatabase(executor: NativeDatabase.memory());
    addTearDown(d.close);
    final service = FakeService();
    final p = NotificationProvider(
      notificationService: service,
      iconCacheService: FakeIcons(),
      store: DriftNotificationStore(d),
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
    );
    addTearDown(p.dispose);
    return (p, d, service);
  }

  Future<List<String>> activeTitles(db.AppDatabase d) async =>
      [for (final n in await d.getAllNotifications()) n.title]..sort();

  group('active rows', () {
    test('two active rows can share a package and id', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      Future<void> add(String title) => d.insertNotification(
        db.NotificationsCompanion.insert(
          id: '7',
          packageName: 'com.a',
          appName: 'a',
          title: title,
          body: 'b',
          timestamp: DateTime(2026),
        ),
      );
      await add('A');
      await add('B');
      expect(await activeTitles(d), ['A', 'B']);
    }, skip: sqliteSkip);
  });

  group('undo after an app reused the id', () {
    test('undo of one dismissed message keeps the newer one', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A'));
      final a = p.notifications.single;
      await p.removeNotification('7', packageName: 'com.a');
      await p.debugIngest(msg('B', minute: 5));

      await p.restoreNotification(a);
      expect(p.notifications.map((n) => n.title), unorderedEquals(['A', 'B']));
      expect(await activeTitles(d), ['A', 'B']);
      expect(await d.getAllHistory(), isEmpty);

      // A second tap on UNDO must not add a second copy.
      await p.restoreNotification(a);
      expect(await activeTitles(d), ['A', 'B']);
    }, skip: sqliteSkip);

    test('bulk undo keeps the newer message', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A'));
      final removed = await p.dismissMany([('com.a', '7')]);
      await p.debugIngest(msg('B', minute: 5));

      await p.restoreNotifications(removed);
      expect(p.notifications.map((n) => n.title), unorderedEquals(['A', 'B']));
      expect(await activeTitles(d), ['A', 'B']);
      expect(await d.getAllHistory(), isEmpty);
    }, skip: sqliteSkip);

    test('undo of clear all keeps the newer message', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A'));
      final cleared = await p.clearAllNotifications();
      await p.debugIngest(msg('B', minute: 5));

      await p.restoreNotifications(cleared);
      expect(await activeTitles(d), ['A', 'B']);
    }, skip: sqliteSkip);

    test('dismissing one of two rows leaves the other', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A'));
      final a = p.notifications.single;
      await p.removeNotification('7', packageName: 'com.a');
      await p.debugIngest(msg('B', minute: 5));
      await p.restoreNotification(a);

      // The live message B is the newest; dismissing it keeps A.
      await p.removeNotification('7', packageName: 'com.a');
      expect(await activeTitles(d), ['A']);
      expect((await d.getAllHistory()).map((h) => h.title), ['B']);
    }, skip: sqliteSkip);
  });

  group('same notification or another message', () {
    test('a live update changes the row in place', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A', body: 'downloading 10%'));
      await p.debugIngest(msg('A', minute: 1, body: 'downloading 80%'));
      expect(p.notifications, hasLength(1));
      expect(p.notifications.single.body, 'downloading 80%');
      final rows = await d.getAllNotifications();
      expect(rows.single.body, 'downloading 80%');
    }, skip: sqliteSkip);

    test('a post after an undo is its own message', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A'));
      final a = p.notifications.single;
      await p.removeNotification('7', packageName: 'com.a');
      await p.restoreNotification(a);

      // A is back but is not in the tray; the app posts something new.
      await p.debugIngest(msg('C', minute: 9));
      expect(await activeTitles(d), ['A', 'C']);
    }, skip: sqliteSkip);

    test('an update after an undo goes to the live message only', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A'));
      final a = p.notifications.single;
      await p.removeNotification('7', packageName: 'com.a');
      await p.debugIngest(msg('B', minute: 5, body: 'one'));
      await p.restoreNotification(a);

      await p.debugIngest(msg('B', minute: 6, body: 'two'));
      final rows = {
        for (final n in await d.getAllNotifications()) n.title: n.body,
      };
      expect(rows, {'A': 'body of A', 'B': 'two'});
    }, skip: sqliteSkip);

    test('a removal by the source app removes only the live row', () async {
      final (p, d, service) = await real();
      await p.testInitialize();
      await p.debugIngest(msg('A'));
      final a = p.notifications.single;
      await p.removeNotification('7', packageName: 'com.a');
      await p.debugIngest(msg('B', minute: 5));
      await p.restoreNotification(a);

      service.controller.add(msg('B', minute: 5).copyWith(isRemoved: true));
      await settle(p);
      expect(await activeTitles(d), ['A']);
      expect((await d.getAllHistory()).map((h) => h.title), ['B']);
    }, skip: sqliteSkip);
  });

  group('per-row state', () {
    test('a snooze hides one row, not every row with that id', () async {
      final (p, _, _) = await real();
      await p.addRule(
        rule({
          'action': 'snooze',
          'snoozeMinutes': 60,
          'anyWords': ['later'],
        }),
      );
      await p.debugIngest(msg('A'));
      final a = p.notifications.single;
      await p.removeNotification('7', packageName: 'com.a');
      await p.debugIngest(msg('later B', minute: 5));
      expect(p.notifications, isEmpty);

      await p.restoreNotification(a);
      // B is snoozed and stays hidden; A is back and visible.
      expect(p.notifications.map((n) => n.title), ['A']);
    }, skip: sqliteSkip);

    test('selection tells two rows with one package and id apart', () {
      final a = msg('A').copyWith(rowId: 1);
      final b = msg('B').copyWith(rowId: 2);
      final s = NotificationSelection()..toggle(a);
      expect(s.containsItem(a), isTrue);
      expect(s.containsItem(b), isFalse);
      expect(s.resolve([a, b]), [a]);
      s.toggle(b);
      expect(s.length, 2);
      expect(s.retainOnly([b]), isTrue);
      expect(s.resolve([a, b]), [b]);
    });
  });

  group('folding repeats', () {
    // Same text under a new id inside the window folds into the row shown.
    AppNotification post(String id, String key, {int sec = 0}) => note(
      id,
      title: 'later x',
      body: 'same text',
    ).copyWith(timestamp: DateTime(2026, 1, 1, 10, 0, sec), key: key);

    test(
      'keeps the original snooze deadline and one persisted entry',
      () async {
        final (p, _, _) = await real();
        await p.addRule(
          rule({
            'action': 'snooze',
            'snoozeMinutes': 60,
            'anyWords': ['later'],
          }),
        );
        await p.debugIngest(post('1', 'k1'));
        await settle(p);
        var prefs = await SharedPreferences.getInstance();
        final first =
            (jsonDecode(prefs.getString('rule_snoozed_until_v1')!) as Map)
                    .values
                    .single
                as int;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await p.debugIngest(post('2', 'k2', sec: 5));
        await settle(p);
        expect(p.notifications, isEmpty);
        prefs = await SharedPreferences.getInstance();
        final saved =
            jsonDecode(prefs.getString('rule_snoozed_until_v1')!) as Map;
        expect(saved, hasLength(1));
        expect(saved.keys.single, startsWith('com.a|2#'));
        expect(saved.values.single, first);
      },
      skip: sqliteSkip,
    );

    test(
      'moves the tray keys to the new row key and clears them on dismiss',
      () async {
        final (p, d, service) = await real();
        await p.debugIngest(post('1', 'k1'));
        await p.debugIngest(post('2', 'k2', sec: 5));
        expect(p.notifications, hasLength(1));
        expect(await d.getAllNotifications(), hasLength(1));
        final row = p.notifications.single;
        // One entry, under the folded row's new key: the old key is gone and
        // the earlier post's tray key waits there.
        final folded = p.foldedTrayKeysForTest;
        expect(folded.keys.single, startsWith('com.a|2#'));
        expect(folded.keys.single, endsWith('#${row.rowId}'));
        expect(folded.values.single, {'k1'});
        // Dismissing the folded row still works through its new id, cancels
        // both tray entries and leaves nothing behind.
        await p.removeNotification('2', packageName: 'com.a', rowId: row.rowId);
        expect(await d.getAllNotifications(), isEmpty);
        expect(service.trayRemovals, unorderedEquals(['k2', 'k1']));
        expect(p.foldedTrayKeysForTest, isEmpty);
        expect(p.heldKeysForTest, isEmpty);
      },
      skip: sqliteSkip,
    );

    test('selection survives a fold', () async {
      final (p, _, _) = await real();
      await p.debugIngest(post('1', 'k1'));
      final s = NotificationSelection()..toggle(p.notifications.single);
      await p.debugIngest(post('2', 'k2', sec: 5));
      expect(s.retainOnly(p.notifications), isFalse);
      expect(s.length, 1);
    }, skip: sqliteSkip);
  });

  group('removeNotification without a row id', () {
    test('takes the newest matching row', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A', key: 'kA'));
      await p.debugIngest(msg('B', minute: 5, key: 'kB'));
      expect(p.notifications, hasLength(2));
      await p.removeNotification('7', packageName: 'com.a');
      expect(await activeTitles(d), ['A']);
      expect([for (final n in p.notifications) n.title], ['A']);
      expect(p.notificationHistory.single.title, 'B');
    }, skip: sqliteSkip);
  });

  group('saved flag', () {
    test('stays on one message', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A'));
      final a = p.notifications.single;
      await p.toggleSavedMessage(a);
      await p.removeNotification('7', packageName: 'com.a');
      await p.debugIngest(msg('B', minute: 5));
      expect(p.notifications.single.saved, isFalse);

      await p.restoreNotification(p.notificationHistory.single);
      Future<Map<String, bool>> flags() async => {
        for (final n in await d.getAllNotifications()) n.title: n.saved,
      };
      expect(await flags(), {'A': true, 'B': false});

      // A live update of B does not pick up A's bookmark.
      await p.debugIngest(msg('B', minute: 6, body: 'more'));
      expect(await flags(), {'A': true, 'B': false});

      await p.toggleSavedMessage(
        p.notifications.firstWhere((n) => n.title == 'B'),
      );
      await p.toggleSavedMessage(
        p.notifications.firstWhere((n) => n.title == 'A'),
      );
      expect(await flags(), {'A': false, 'B': true});

      await p.loadNotifications();
      expect(p.savedNotifications.map((n) => n.title), ['B']);
    }, skip: sqliteSkip);

    test('survives a live update of the same notification', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A'));
      await p.toggleSavedMessage(p.notifications.single);
      await p.debugIngest(msg('A', minute: 1, body: 'changed'));
      expect(p.notifications.single.saved, isTrue);
      expect((await d.getAllNotifications()).single.saved, isTrue);
    }, skip: sqliteSkip);
  });

  group('prune, export and import with same-id active messages', () {
    test('round trip keeps both and a second import adds nothing', () async {
      final (a, ad, _) = await real();
      await a.debugIngest(msg('A'));
      final first = a.notifications.single;
      await a.removeNotification('7', packageName: 'com.a');
      await a.debugIngest(msg('B', minute: 5));
      await a.restoreNotification(first);
      // And a third one that stays in history.
      await a.debugIngest(msg('C', minute: 9, key: 'other'));
      await a.removeNotification('7', packageName: 'com.a');
      expect(await activeTitles(ad), isNotEmpty);

      final json = BackupService.build(
        notifications: a.exportableNotifications,
        rules: const [],
      );
      expect(a.exportableNotifications.map((n) => n.title), hasLength(3));

      final (b, bd, _) = await real();
      final contents = BackupService.parse(
        Uint8List.fromList(utf8.encode(json)),
      );
      final r1 = await b.importBackup(contents);
      expect(r1.imported, 3);
      expect((await bd.getAllHistory()).map((h) => h.title), hasLength(3));
      final r2 = await b.importBackup(contents);
      expect(r2.imported, 0);
      expect(await bd.getAllHistory(), hasLength(3));

      // Importing into the phone that already has the messages adds nothing.
      final r3 = await a.importBackup(contents);
      expect(r3.imported, 0);
      expect(await activeTitles(ad), ['A', 'B']);
    }, skip: sqliteSkip);

    test('retention prune never touches active rows', () async {
      final (p, d, _) = await real();
      await p.debugIngest(msg('A'));
      final first = p.notifications.single;
      await p.removeNotification('7', packageName: 'com.a');
      await p.debugIngest(msg('B', minute: 5));
      await p.restoreNotification(first);
      await p.debugIngest(msg('C', minute: 9, key: 'other'));
      await p.removeNotification('7', packageName: 'com.a');
      expect(await d.getAllHistory(), hasLength(1));

      await d.pruneHistory(
        defaultCutoff: DateTime.now().add(const Duration(days: 1)),
      );
      expect(await d.getAllHistory(), isEmpty);
      expect(await activeTitles(d), ['A', 'B']);
    }, skip: sqliteSkip);
  });
}

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:notihub/database/app_database.dart'
    show NotificationHistoryCompanion, NotificationsCompanion;
import 'package:notihub/models/notification_model.dart' show AppNotification;
import 'package:notihub/services/inbox_mutations.dart';
import 'package:notihub/services/notification_store.dart'
    show NotificationStore;

/// One log for everything the collaborator touches, so the tests can assert the
/// exact order of store writes, tray calls, list edits and notifications.
class _Env {
  final log = <String>[];
}

class _Store implements NotificationStore {
  _Store(this.env, this.active, this.history);
  final _Env env;
  final List<AppNotification> active;
  final List<AppNotification> history;
  Object? failInsertHistory;
  Object? failDelete;

  @override
  Future<void> insertHistory(NotificationHistoryCompanion entry) async {
    env.log.add(
      'store.insertHistory ${entry.id.value} '
      '(active=${active.length} history=${history.length})',
    );
    final e = failInsertHistory;
    if (e != null) throw e;
  }

  @override
  Future<void> deleteNotificationRow(int rowId) async {
    env.log.add('store.delete $rowId (active=${active.length})');
    final e = failDelete;
    if (e != null) throw e;
  }

  @override
  Future<void> restoreFromHistory(List<NotificationsCompanion> entries) async {
    env.log.add(
      'store.restore ${[for (final e in entries) '${e.id.value}#${e.rowId.value}/${e.key.value}']}',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppNotification _n(
  String id, {
  String pkg = 'a',
  String? channel,
  int? rowId,
  String? key,
  int minute = 0,
  bool saved = false,
  String title = 't',
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: title,
  body: 'b',
  timestamp: DateTime(2026, 6, 1, 12, minute),
  rowId: rowId,
  key: key,
  channelId: channel,
  saved: saved,
);

class _Harness {
  _Harness({
    List<AppNotification> active = const [],
    List<AppNotification> history = const [],
    List<AppNotification>? visible,
  }) : active = [...active],
       history = [...history] {
    store = _Store(env, this.active, this.history);
    mutations = InboxMutations(
      store: store,
      isSnoozed: (_) => false,
      foldedTrayKeys: folded,
      active: () => this.active,
      history: () => this.history,
      visible: () => visible ?? this.active,
      keyOf: (n) => '${n.packageName}|${n.id}#${n.rowId}',
      sameRow:
          (a, b) =>
              a.rowId != null && b.rowId != null
                  ? a.rowId == b.rowId
                  : a.packageName == b.packageName && a.id == b.id,
      toHistoryRow:
          (n) => NotificationHistoryCompanion(
            id: Value(n.id),
            packageName: Value(n.packageName),
          ),
      toActiveRow:
          (n) => NotificationsCompanion(
            id: Value(n.id),
            rowId: Value.absentIfNull(n.rowId),
            key: Value(n.key),
          ),
      newRowId: () => ++lastRowId,
      removeFromSystemTray: (key) async {
        env.log.add(
          'tray.remove $key (active=${this.active.length} history=${this.history.length})',
        );
        if (key != null && key == failTrayKey) throw StateError('tray');
      },
      excludeAppInService: (pkg) async {
        env.log.add('service.exclude $pkg (active=${this.active.length})');
      },
      dropSnoozes: (items) {
        env.log.add('dropSnoozes ${[for (final n in items) n.id]}');
      },
      removeSnooze: (n) {
        env.log.add('removeSnooze ${n.id} (active=${this.active.length})');
        return true;
      },
      removeHold: (key) => env.log.add('removeHold $key'),
      updateSummary:
          () => env.log.add('summary (active=${this.active.length})'),
      onChanged: () => env.log.add('notify (active=${this.active.length})'),
      loadHistoryIfStale: () async => env.log.add('loadHistoryIfStale'),
      loadNotifications: () async => env.log.add('loadNotifications'),
      loadHistory: () async => env.log.add('loadHistory'),
      isDisposed: () => disposed,
    );
  }

  final env = _Env();
  final folded = <String, Set<String>>{};
  final List<AppNotification> active;
  final List<AppNotification> history;
  late final _Store store;
  late final InboxMutations mutations;
  int lastRowId = 100;
  bool disposed = false;
  String? failTrayKey;
  List<String> get log => env.log;
  List<String> get ids => [for (final n in active) n.id];
  List<String> get historyIds => [for (final n in history) n.id];
}

void main() {
  group('remove', () {
    test('writes history, edits lists, clears tray, deletes, then notifies in '
        'that exact order', () async {
      final a = _n('1', rowId: 11, key: 'k1');
      final b = _n('2', rowId: 12, key: 'k2');
      final h = _Harness(active: [a, b]);
      h.folded['a|1#11'] = {'old1', 'k1', 'old2'};

      await h.mutations.remove('1', 'a');

      expect(h.log, [
        'store.insertHistory 1 (active=2 history=0)',
        'tray.remove k1 (active=2 history=1)',
        'tray.remove old1 (active=2 history=1)',
        'tray.remove old2 (active=2 history=1)',
        'removeSnooze 1 (active=1)',
        'removeHold a|1#11',
        'store.delete 11 (active=1)',
        'summary (active=1)',
        'notify (active=1)',
      ]);
      expect(h.ids, ['2']);
      expect(h.historyIds, ['1']);
      expect(h.folded, isEmpty);
    });

    test('an id that is not there changes nothing and tells nobody', () async {
      final h = _Harness(active: [_n('1', rowId: 1)]);
      await h.mutations.remove('x', null);
      await h.mutations.remove('1', 'other');
      await h.mutations.remove('1', 'a', rowId: 99);
      expect(h.log, isEmpty);
      expect(h.ids, ['1']);
    });

    test('the newest match wins, unless a row id names one', () async {
      final old = _n('1', rowId: 1, minute: 1);
      final fresh = _n('1', rowId: 2, minute: 5);
      final h = _Harness(active: [fresh, old]);
      await h.mutations.remove('1', 'a');
      expect(h.active.single.rowId, 1);

      final g = _Harness(active: [fresh, old]);
      await g.mutations.remove('1', 'a', rowId: 1);
      expect(g.active.single.rowId, 2);
    });

    test('batch leaves the summary and notification to the caller', () async {
      final h = _Harness(active: [_n('1', rowId: 1)]);
      await h.mutations.remove('1', 'a', batch: true);
      expect(h.log.where((l) => l.startsWith('summary')), isEmpty);
      expect(h.log.where((l) => l.startsWith('notify')), isEmpty);
      expect(h.active, isEmpty);
    });

    test('history keeps one entry per message', () async {
      final copy = _n('1', rowId: 1, saved: true);
      final h = _Harness(active: [copy], history: [_n('1', rowId: 7)]);
      await h.mutations.remove('1', 'a');
      expect(h.history.length, 1);
      expect(h.history.single.rowId, 1);
    });

    test(
      'a failing history write is swallowed and leaves everything',
      () async {
        final h = _Harness(active: [_n('1', rowId: 1)]);
        h.store.failInsertHistory = StateError('disk');
        await h.mutations.remove('1', 'a');
        expect(h.log, ['store.insertHistory 1 (active=1 history=0)']);
        expect(h.ids, ['1']);
        expect(h.history, isEmpty);
      },
    );

    test(
      'a failing tray call is swallowed after the history was written',
      () async {
        final h = _Harness(active: [_n('1', rowId: 1, key: 'bad')])
          ..failTrayKey = 'bad';
        await h.mutations.remove('1', 'a');
        expect(h.log, [
          'store.insertHistory 1 (active=1 history=0)',
          'tray.remove bad (active=1 history=1)',
        ]);
        expect(h.ids, ['1']);
      },
    );

    test('a failing delete leaves the row out of memory but skips the '
        'notification', () async {
      final h = _Harness(active: [_n('1', rowId: 1)]);
      h.store.failDelete = StateError('disk');
      await h.mutations.remove('1', 'a');
      expect(h.active, isEmpty);
      expect(h.log.last, 'store.delete 1 (active=0)');
      expect(h.log.where((l) => l.startsWith('notify')), isEmpty);
    });

    test('a row without a row id is not deleted from the store', () async {
      final h = _Harness(active: [_n('1')]);
      await h.mutations.remove('1', 'a');
      expect(h.log.where((l) => l.startsWith('store.delete')), isEmpty);
    });
  });

  group('removeFromTray', () {
    test('cancels the row key, then the folded keys, never twice', () async {
      final h = _Harness();
      h.folded['a|1#1'] = {'x', 'k', 'y'};
      h.folded['a|2#2'] = {'z'};
      await h.mutations.removeFromTray(_n('1', rowId: 1, key: 'k'));
      expect(h.log.map((l) => l.split(' (').first), [
        'tray.remove k',
        'tray.remove x',
        'tray.remove y',
      ]);
      expect(h.folded.keys, ['a|2#2']);
    });

    test('a row with no key still cancels a null key once', () async {
      final h = _Harness();
      await h.mutations.removeFromTray(_n('1', rowId: 1));
      expect(h.log.length, 1);
      expect(h.log.single, startsWith('tray.remove null'));
    });
  });

  group('clearAll', () {
    test(
      'archives, deletes each row and its tray entry, then edits memory',
      () async {
        final a = _n('1', rowId: 1);
        final b = _n('2', rowId: 2);
        final hidden = _n('3', rowId: 3);
        final h = _Harness(active: [a, b, hidden], visible: [a, b]);
        h.folded['a|1#1'] = {'k'};
        h.folded['a|3#3'] = {'keep'};

        final cleared = await h.mutations.clearAll();

        expect([for (final n in cleared) n.id], ['1', '2']);
        expect(h.log, [
          'store.insertHistory 1 (active=3 history=0)',
          'store.insertHistory 2 (active=3 history=1)',
          'notify (active=3)',
          'loadHistoryIfStale',
          'store.delete 1 (active=3)',
          'tray.remove null (active=3 history=2)',
          'tray.remove k (active=3 history=2)',
          'store.delete 2 (active=3)',
          'tray.remove null (active=3 history=2)',
          'summary (active=1)',
          'notify (active=1)',
        ]);
        expect(h.ids, ['3']);
        expect(h.folded.keys, ['a|3#3']);
      },
    );

    test('rows that arrive during the awaits are kept', () async {
      final late = _n('9', rowId: 9);
      final g = _Harness(active: [_n('1', rowId: 1)]);
      final snapshot = g.mutations.clearAll();
      g.active.add(late);
      await snapshot;
      expect(g.ids, ['9']);
    });

    test(
      'after dispose it stops before touching memory or notifying',
      () async {
        final h = _Harness(active: [_n('1', rowId: 1)]);
        final f = h.mutations.clearAll();
        h.disposed = true;
        await f;
        expect(h.ids, ['1']);
        expect(h.log.where((l) => l.startsWith('summary')), isEmpty);
      },
    );
  });

  group('clearApp', () {
    test(
      'edits memory and notifies first, then archives, tray, store, snoozes',
      () async {
        final h = _Harness(
          active: [
            _n('1', rowId: 1, key: 'k1'),
            _n('2', rowId: 2, pkg: 'b'),
            _n('3', rowId: 3, key: 'k3'),
          ],
        );
        final cleared = await h.mutations.clearApp('a');
        expect([for (final n in cleared) n.id], ['1', '3']);
        expect(h.log, [
          'summary (active=1)',
          'notify (active=1)',
          'store.insertHistory 1 (active=1 history=0)',
          'store.insertHistory 3 (active=1 history=1)',
          'notify (active=1)',
          'loadHistoryIfStale',
          'tray.remove k1 (active=1 history=2)',
          'store.delete 1 (active=1)',
          'tray.remove k3 (active=1 history=2)',
          'store.delete 3 (active=1)',
          'dropSnoozes [1, 3]',
        ]);
        expect(h.ids, ['2']);
        expect(h.historyIds, ['3', '1']);
      },
    );

    test('an app with nothing active still summarises and notifies', () async {
      final h = _Harness(active: [_n('1', pkg: 'b')]);
      expect(await h.mutations.clearApp('a'), isEmpty);
      expect(h.log.first, 'summary (active=1)');
      expect(h.ids, ['1']);
    });
  });

  group('clearChannel', () {
    test('only that channel goes, memory is edited after the writes', () async {
      final h = _Harness(
        active: [
          _n('1', rowId: 1, channel: 'c', key: 'k'),
          _n('2', rowId: 2, channel: 'd'),
          _n('3', rowId: 3, pkg: 'b', channel: 'c'),
        ],
      );
      await h.mutations.clearChannel('a', 'c');
      expect(h.log, [
        'store.insertHistory 1 (active=3 history=0)',
        'notify (active=3)',
        'loadHistoryIfStale',
        'tray.remove k (active=3 history=1)',
        'store.delete 1 (active=3)',
        'dropSnoozes [1]',
        'summary (active=2)',
        'notify (active=2)',
      ]);
      expect(h.ids, ['2', '3']);
    });

    test('a row that arrives during the awaits is kept', () async {
      final h = _Harness(active: [_n('1', rowId: 1, channel: 'c')]);
      final f = h.mutations.clearChannel('a', 'c');
      h.active.add(_n('9', rowId: 9, channel: 'c'));
      await f;
      expect(h.ids, ['9']);
    });
  });

  group('excludeApp', () {
    test(
      'tells the service first, then edits memory before archiving',
      () async {
        final h = _Harness(
          active: [_n('1', rowId: 1, key: 'k'), _n('2', rowId: 2, pkg: 'b')],
        );
        final removed = await h.mutations.excludeApp('a');
        expect([for (final n in removed) n.id], ['1']);
        expect(h.log, [
          'service.exclude a (active=2)',
          'store.insertHistory 1 (active=1 history=0)',
          'notify (active=1)',
          'loadHistoryIfStale',
          'tray.remove k (active=1 history=1)',
          'store.delete 1 (active=1)',
          'dropSnoozes [1]',
          'summary (active=1)',
          'notify (active=1)',
        ]);
      },
    );
  });

  group('dismiss', () {
    test('dismissMany removes every row of a pair and notifies once', () async {
      final h = _Harness(
        active: [
          _n('1', rowId: 1),
          _n('1', rowId: 2),
          _n('2', rowId: 3),
          _n('1', rowId: 4, pkg: 'b'),
        ],
      );
      final removed = await h.mutations.dismissMany([('a', '1'), ('a', 'zz')]);
      expect([for (final n in removed) n.rowId], [1, 2]);
      expect(h.active.map((n) => n.rowId), [3, 4]);
      expect(h.log.where((l) => l.startsWith('notify')), ['notify (active=2)']);
      expect(h.log.where((l) => l.startsWith('summary')).length, 1);
    });

    test('dismissItems matches by row id', () async {
      final h = _Harness(active: [_n('1', rowId: 1), _n('1', rowId: 2)]);
      final removed = await h.mutations.dismissItems([_n('1', rowId: 2)]);
      expect([for (final n in removed) n.rowId], [2]);
      expect(h.active.single.rowId, 1);
    });

    test('nothing removed means no summary and no notification', () async {
      final h = _Harness(active: [_n('1', rowId: 1)]);
      expect(await h.mutations.dismissMany([('a', 'nope')]), isEmpty);
      expect(h.log, isEmpty);
    });

    test('a row whose removal failed is not reported removed', () async {
      final h = _Harness(active: [_n('1', rowId: 1), _n('2', rowId: 2)]);
      h.store.failInsertHistory = StateError('disk');
      final removed = await h.mutations.dismissItems([
        _n('1', rowId: 1),
        _n('2', rowId: 2),
      ]);
      expect(removed, isEmpty);
      expect(h.ids, ['1', '2']);
      expect(h.log.where((l) => l.startsWith('notify')), isEmpty);
    });

    test(
      'after dispose the final summary and notification are skipped',
      () async {
        final h = _Harness(active: [_n('1', rowId: 1)]);
        final f = h.mutations.dismissItems([_n('1', rowId: 1)]);
        h.disposed = true;
        final removed = await f;
        expect(removed.length, 1);
        expect(h.log.where((l) => l.startsWith('notify')), isEmpty);
      },
    );
  });

  group('archive and history', () {
    test(
      'archive records each row, then notifies and reloads when stale',
      () async {
        final h = _Harness();
        await h.mutations.archive([_n('1'), _n('2')]);
        expect(h.log, [
          'store.insertHistory 1 (active=0 history=0)',
          'store.insertHistory 2 (active=0 history=1)',
          'notify (active=0)',
          'loadHistoryIfStale',
        ]);
        expect(h.historyIds, ['2', '1']);
      },
    );

    test('archive stops quietly once disposed', () async {
      final h = _Harness();
      final f = h.mutations.archive([_n('1'), _n('2')]);
      h.disposed = true;
      await f;
      expect(h.historyIds, isEmpty);
      expect(h.log.where((l) => l.startsWith('notify')), isEmpty);
    });

    test('recordArchived replaces a copy and keeps its bookmark', () {
      final h = _Harness(history: [_n('1', rowId: 5, saved: true), _n('2')]);
      h.mutations.recordArchived(_n('1', rowId: 6));
      expect(h.historyIds, ['1', '2']);
      expect(h.history.first.rowId, 6);
      expect(h.history.first.saved, isTrue);
    });

    test(
      'recordArchived keeps the given object when no bookmark is involved',
      () {
        final h = _Harness(history: [_n('1', rowId: 5)]);
        final n = _n('1', rowId: 6);
        h.mutations.recordArchived(n);
        expect(identical(h.history.single, n), isTrue);
      },
    );

    test(
      'addToHistory writes, records, notifies, then reloads when stale',
      () async {
        final h = _Harness();
        await h.mutations.addToHistory(_n('1'));
        expect(h.log, [
          'store.insertHistory 1 (active=0 history=0)',
          'notify (active=0)',
          'loadHistoryIfStale',
        ]);
        expect(h.historyIds, ['1']);
      },
    );

    test(
      'addToHistory with reloadHistory reads instead of recording',
      () async {
        final h = _Harness();
        await h.mutations.addToHistory(_n('1'), reloadHistory: true);
        expect(h.log, [
          'store.insertHistory 1 (active=0 history=0)',
          'loadHistory',
        ]);
        expect(h.history, isEmpty);
      },
    );

    test('addToHistory after dispose only writes the store', () async {
      final h = _Harness();
      final f = h.mutations.addToHistory(_n('1'));
      h.disposed = true;
      await f;
      expect(h.log, ['store.insertHistory 1 (active=0 history=0)']);
    });

    test('addToHistory lets a store failure reach the caller', () async {
      final h = _Harness();
      h.store.failInsertHistory = StateError('disk');
      await expectLater(
        h.mutations.addToHistory(_n('1')),
        throwsA(isA<StateError>()),
      );
      expect(h.history, isEmpty);
    });
  });

  group('restore', () {
    test('one: new row id, no key, then both lists are read', () async {
      final h = _Harness();
      await h.mutations.restoreOne(_n('1', rowId: 5, key: 'old'));
      expect(h.log, [
        'store.restore [1#101/null]',
        'loadNotifications',
        'loadHistory',
      ]);
    });

    test('many: each row gets its own id, in order', () async {
      final h = _Harness();
      await h.mutations.restoreMany([_n('1', key: 'a'), _n('2', key: 'b')]);
      expect(h.log, [
        'store.restore [1#101/null, 2#102/null]',
        'loadNotifications',
        'loadHistory',
      ]);
    });
  });
}

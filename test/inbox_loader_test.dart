import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart' show debugPrint, DebugPrintCallback;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart' show AppNotification;
import 'package:notihub/services/inbox_loader.dart';
import 'package:notihub/services/notification_store.dart'
    show NotificationStore;
import 'package:notihub/services/retention_controller.dart';

final _t0 = DateTime(2026, 6, 1, 12);

db.Notification _row(int rowId, {String pkg = 'a', int minute = 0}) =>
    db.Notification(
      rowId: rowId,
      id: 'n$rowId',
      packageName: pkg,
      appName: pkg,
      title: 't$rowId',
      body: 'b',
      timestamp: _t0.add(Duration(minutes: minute)),
      iconData: null,
      isRemoved: false,
      key: null,
      hasContentIntent: false,
      channelId: null,
      channelName: null,
      saved: false,
    );

db.NotificationHistoryData _hist(
  int rowId, {
  required int minute,
  int? archivedMinute,
}) => db.NotificationHistoryData(
  rowId: rowId,
  id: 'h$rowId',
  packageName: 'a',
  appName: 'a',
  title: 'h$rowId',
  body: 'b',
  timestamp: _t0.add(Duration(minutes: minute)),
  iconData: null,
  isRemoved: false,
  key: null,
  hasContentIntent: false,
  channelId: null,
  channelName: null,
  archivedAt:
      archivedMinute == null
          ? null
          : _t0.add(Duration(minutes: archivedMinute)),
  saved: false,
);

AppNotification _app(String id, {String pkg = 'a', int minute = 0}) =>
    AppNotification(
      id: id,
      packageName: pkg,
      appName: pkg,
      title: 'mem-$id',
      body: 'b',
      timestamp: _t0.add(Duration(minutes: minute)),
    );

class _Store implements NotificationStore {
  List<db.Notification> active = [];
  List<db.NotificationHistoryData> history = [];
  List<db.Notification> pages = [];
  int activeFailures = 0;
  int historyFailures = 0;
  Object? pageFailure;
  int activeReads = 0;
  int historyReads = 0;
  final pageCalls = <(int, int)>[];
  int prunes = 0;
  Completer<void>? historyGate;

  @override
  Future<List<db.Notification>> getAllNotifications() async {
    activeReads++;
    if (activeFailures > 0) {
      activeFailures--;
      throw StateError('locked');
    }
    return List.of(active);
  }

  @override
  Future<List<db.NotificationHistoryData>> getAllHistory() async {
    historyReads++;
    await historyGate?.future;
    if (historyFailures > 0) {
      historyFailures--;
      throw StateError('locked');
    }
    return List.of(history);
  }

  @override
  Future<List<db.Notification>> getPaginatedNotifications(
    int offset,
    int limit,
  ) async {
    pageCalls.add((offset, limit));
    final e = pageFailure;
    if (e != null) throw e;
    return pages.skip(offset).take(limit).toList();
  }

  @override
  Future<void> pruneHistory({
    DateTime? defaultCutoff,
    Map<String, DateTime?> overrideCutoffs = const {},
  }) async {
    prunes++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Harness {
  _Harness() {
    retention = RetentionController(store: store, now: () => clock);
    loader = InboxLoader(
      store: store,
      retention: retention,
      fromRow:
          (r) => AppNotification(
            id: r.id,
            packageName: r.packageName,
            appName: r.appName,
            title: r.title,
            body: r.body,
            timestamp: r.timestamp,
            rowId: r.rowId,
          ),
      fromHistoryRow:
          (r) => AppNotification(
            id: r.id,
            packageName: r.packageName,
            appName: r.appName,
            title: r.title,
            body: r.body,
            timestamp: r.timestamp,
            rowId: r.rowId,
          ),
      keyOf: (n) => '${n.packageName}|${n.id}',
      isAllowed: (n, apps, channels) => !apps.contains(n.packageName),
      excludedApps: () async => excluded,
      excludedChannels: () async => <String>{},
      active: () => active,
      replaceActive: (list) => active = list,
      replaceHistory: (list) => history = list,
      noteRowId: noted.add,
      adoptStored: adopted.add,
      isDisposed: () => disposed,
      retryDelay: () {
        retryAsks++;
        return retryDelay;
      },
      onActiveLoaded: () => events.add('summary'),
      onChanged: () => events.add('changed'),
      now: () => clock,
    );
  }

  final store = _Store();
  late final RetentionController retention;
  late final InboxLoader loader;
  DateTime clock = _t0;
  Set<String> excluded = {};
  List<AppNotification> active = [];
  List<AppNotification> history = [];
  final noted = <int>[];
  final adopted = <List<db.Notification>>[];
  final events = <String>[];
  bool disposed = false;
  int retryAsks = 0;
  Duration retryDelay = Duration.zero;

  List<String> get ids => [for (final n in active) n.id];
}

void main() {
  late _Harness h;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    h = _Harness();
  });

  group('loadNotifications', () {
    test('replaces the list, newest first, and clears the error', () async {
      h.store.activeFailures = 2;
      await h.loader.loadNotifications();
      expect(h.loader.notificationsLoadError, startsWith('Could not load'));
      h.active = [_app('old')];
      h.store.active = [
        _row(1, minute: 1),
        _row(2, minute: 3),
        _row(3, minute: 2),
      ];
      h.events.clear();
      await h.loader.loadNotifications();
      expect(h.ids, ['n2', 'n3', 'n1']);
      expect(h.loader.notificationsLoadError, isNull);
      expect(h.loader.loadError, isNull);
      expect(h.events, ['summary', 'changed']);
      expect(h.noted, [1, 2, 3]);
      expect(h.adopted.single.map((r) => r.rowId), [1, 2, 3]);
    });

    test('merge keeps the in-memory copy and rows not stored yet', () async {
      final mem = _app('n1');
      final fresh = _app('fresh', minute: 9);
      h.active = [mem, fresh];
      h.store.active = [_row(1, minute: 1), _row(2, minute: 2)];
      await h.loader.loadNotifications(merge: true);
      expect(h.ids, ['fresh', 'n2', 'n1']);
      expect(identical(h.active[2], mem), isTrue);
      expect(h.active[2].title, 'mem-n1');
      expect(h.active[1].title, 't2');
    });

    test('without merge the in-memory only rows are dropped', () async {
      h.active = [_app('n1'), _app('fresh', minute: 9)];
      h.store.active = [_row(1, minute: 1)];
      await h.loader.loadNotifications();
      expect(h.ids, ['n1']);
      expect(h.active.single.title, 't1');
    });

    test(
      'excluded apps are left out but paging counts every stored row',
      () async {
        h.excluded = {'x'};
        h.store.active = [_row(1, pkg: 'x'), _row(2), _row(3, pkg: 'x')];
        h.store.pages = [_row(1), _row(2), _row(3), _row(4)];
        await h.loader.loadNotifications();
        expect(h.ids, ['n2']);
        await h.loader.loadMoreNotifications();
        expect(h.store.pageCalls.single, (3, InboxLoader.pageSize));
      },
    );

    test('one failed read is retried and leaves no error', () async {
      h.store.activeFailures = 1;
      h.store.active = [_row(1)];
      await h.loader.loadNotifications();
      expect(h.store.activeReads, 2);
      expect(h.retryAsks, 1);
      expect(h.ids, ['n1']);
      expect(h.loader.notificationsLoadError, isNull);
    });

    test(
      'two failed reads keep the old list, set the error and notify',
      () async {
        h.active = [_app('keep')];
        h.store.activeFailures = 2;
        await h.loader.loadNotifications();
        expect(h.store.activeReads, 2);
        expect(h.ids, ['keep']);
        expect(
          h.loader.notificationsLoadError,
          'Could not load notifications: Bad state: locked',
        );
        expect(h.loader.loadError, h.loader.notificationsLoadError);
        expect(h.events, ['summary', 'changed']);
        expect(h.adopted, isEmpty);
      },
    );

    test(
      'a provider disposed during the read changes and notifies nothing',
      () async {
        h.store.active = [_row(1)];
        h.disposed = true;
        h.active = [_app('keep')];
        await h.loader.loadNotifications();
        expect(h.ids, ['keep']);
        expect(h.events, isEmpty);
        expect(h.noted, isEmpty);
        expect(h.adopted, isEmpty);
      },
    );
  });

  group('loadHistory', () {
    test(
      'replaces the list newest archived first and clears the error',
      () async {
        h.store.historyFailures = 2;
        await h.loader.loadHistory();
        expect(
          h.loader.historyLoadError,
          'Could not load history: Bad state: locked',
        );
        h.store.history = [
          _hist(1, minute: 1),
          _hist(2, minute: 0, archivedMinute: 9),
          _hist(3, minute: 5),
        ];
        h.events.clear();
        await h.loader.loadHistory();
        expect(h.history.map((n) => n.id), ['h2', 'h3', 'h1']);
        expect(h.loader.historyLoadError, isNull);
        expect(h.events, ['changed']);
        expect(h.noted, [2, 3, 1]);
        expect(h.retention.lastHistoryLoadAt, _t0);
      },
    );

    test('a failed read keeps the old history and is retried once', () async {
      h.history = [_app('keep')];
      h.store.historyFailures = 1;
      h.store.history = [_hist(1, minute: 0)];
      await h.loader.loadHistory();
      expect(h.store.historyReads, 2);
      expect(h.history.single.id, 'h1');
      expect(h.loader.historyLoadError, isNull);

      h.history = [_app('keep')];
      h.store.historyFailures = 2;
      await h.loader.loadHistory();
      expect(h.history.single.id, 'keep');
      expect(h.loader.historyLoadError, isNotNull);
      expect(h.loader.notificationsLoadError, isNull);
      expect(h.loader.loadError, h.loader.historyLoadError);
    });

    test('active error comes first in loadError', () async {
      h.store.activeFailures = 2;
      h.store.historyFailures = 2;
      await h.loader.loadNotifications();
      await h.loader.loadHistory();
      expect(h.loader.loadError, startsWith('Could not load notifications'));
    });

    test('a provider disposed before the read stops at once', () async {
      h.disposed = true;
      await h.loader.loadHistory();
      expect(h.store.historyReads, 0);
      expect(h.events, isEmpty);
    });
  });

  group('loadHistoryIfStale', () {
    test('reloads when never loaded, then only after an hour', () async {
      var reloads = 0;
      Future<void> reload() async {
        reloads++;
        h.retention.lastHistoryLoadAt = h.clock;
      }

      await h.loader.loadHistoryIfStale(reload);
      expect(reloads, 1);
      h.clock = _t0.add(const Duration(minutes: 59));
      await h.loader.loadHistoryIfStale(reload);
      expect(reloads, 1);
      h.clock = _t0.add(const Duration(hours: 1));
      await h.loader.loadHistoryIfStale(reload);
      expect(reloads, 2);
    });

    test('does nothing once disposed', () async {
      var reloads = 0;
      h.disposed = true;
      await h.loader.loadHistoryIfStale(() async => reloads++);
      expect(reloads, 0);
    });
  });

  group('paging', () {
    test('starts with more data and nothing loading', () {
      expect(h.loader.hasMoreData, isTrue);
      expect(h.loader.isLoadingMore, isFalse);
    });

    test('a full page appends and says there may be more', () async {
      h.store.pages = [for (var i = 1; i <= 45; i++) _row(i, minute: i)];
      h.store.active = [for (var i = 1; i <= 20; i++) _row(i, minute: i)];
      await h.loader.loadNotifications();
      h.events.clear();
      expect(await h.loader.loadMoreNotifications(), isTrue);
      expect(h.active.length, 40);
      expect(h.store.pageCalls.last, (20, 20));
      expect(h.loader.hasMoreData, isTrue);
      expect(h.loader.isLoadingMore, isFalse);
      expect(h.events, ['changed', 'changed']);
      expect(await h.loader.loadMoreNotifications(), isFalse);
      expect(h.store.pageCalls.last, (40, 20));
      expect(h.active.length, 45);
      expect(h.loader.hasMoreData, isFalse);
    });

    test('a short page ends paging and later calls do nothing', () async {
      h.store.pages = [for (var i = 1; i <= 5; i++) _row(i)];
      expect(await h.loader.loadMoreNotifications(), isFalse);
      expect(h.loader.hasMoreData, isFalse);
      expect(h.active.length, 5);
      h.events.clear();
      expect(await h.loader.loadMoreNotifications(), isFalse);
      expect(h.store.pageCalls.length, 1);
      expect(h.events, isEmpty);
    });

    test('does not start while a page is loading', () async {
      h.store.pages = [for (var i = 1; i <= 30; i++) _row(i)];
      final first = h.loader.loadMoreNotifications();
      expect(h.loader.isLoadingMore, isTrue);
      expect(await h.loader.loadMoreNotifications(), isFalse);
      await first;
      expect(h.store.pageCalls.length, 1);
      expect(h.loader.isLoadingMore, isFalse);
    });

    test('excluded rows are skipped but the offset still moves', () async {
      h.excluded = {'x'};
      h.store.pages = [
        for (var i = 1; i <= 20; i++) _row(i, pkg: i.isEven ? 'x' : 'a'),
        _row(21),
      ];
      await h.loader.loadMoreNotifications();
      expect(h.active.length, 10);
      await h.loader.loadMoreNotifications();
      expect(h.store.pageCalls.last, (20, 20));
    });

    test(
      'a failed page resets the loading flag, notifies and rethrows',
      () async {
        h.store.pageFailure = StateError('boom');
        await expectLater(
          h.loader.loadMoreNotifications(),
          throwsA(isA<StateError>()),
        );
        expect(h.loader.isLoadingMore, isFalse);
        expect(h.loader.hasMoreData, isTrue);
        expect(h.events, ['changed', 'changed']);
        expect(h.active, isEmpty);
      },
    );

    test(
      'a reload sets the next page offset to the stored row count',
      () async {
        h.store.active = [_row(1), _row(2), _row(3)];
        h.store.pages = [for (var i = 1; i <= 10; i++) _row(i)];
        await h.loader.loadNotifications();
        await h.loader.loadMoreNotifications();
        expect(h.store.pageCalls.single.$1, 3);
      },
    );

    test('the flag setters change state without notifying', () {
      h.loader.setLoadingMore(true);
      h.loader.setHasMoreData(false);
      expect(h.loader.isLoadingMore, isTrue);
      expect(h.loader.hasMoreData, isFalse);
      expect(h.events, isEmpty);
    });

    test(
      'getPaginatedNotifications maps one page and leaves lists alone',
      () async {
        h.store.pages = [for (var i = 1; i <= 10; i++) _row(i)];
        h.active = [_app('keep')];
        final page = await h.loader.getPaginatedNotifications(2, 3);
        expect(h.store.pageCalls.single, (6, 3));
        expect(page.map((n) => n.id), ['n7', 'n8', 'n9']);
        expect(h.ids, ['keep']);
        expect(h.events, isEmpty);
      },
    );
  });

  group('remaining mutations', () {
    late DebugPrintCallback oldPrint;
    late List<String> printed;

    setUp(() {
      oldPrint = debugPrint;
      printed = [];
      debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
    });

    tearDown(() => debugPrint = oldPrint);

    test('hasMore stays true at exactly one page and ends one short', () async {
      h.store.pages = [for (var i = 1; i <= 20; i++) _row(i)];
      expect(await h.loader.loadMoreNotifications(), isTrue);
      expect(h.loader.hasMoreData, isTrue);

      final short = _Harness();
      short.store.pages = [for (var i = 1; i <= 19; i++) _row(i)];
      expect(await short.loader.loadMoreNotifications(), isFalse);
      expect(short.loader.hasMoreData, isFalse);
    });

    test('the history retry waits for the retry delay', () {
      fakeAsync((async) {
        h.retryDelay = const Duration(seconds: 5);
        h.store.historyFailures = 1;
        h.store.history = [_hist(1, minute: 0)];
        var done = false;
        h.loader.loadHistory().then((_) => done = true);
        async.flushMicrotasks();
        expect(h.store.historyReads, 1);
        async.elapse(const Duration(seconds: 4));
        expect(h.store.historyReads, 1);
        expect(done, isFalse);
        async.elapse(const Duration(seconds: 1));
        expect(h.store.historyReads, 2);
        expect(done, isTrue);
        expect(h.history.single.id, 'h1');
      });
    });

    test('disposed during the active retry delay stops before the retry', () {
      fakeAsync((async) {
        h.retryDelay = const Duration(seconds: 5);
        h.store.activeFailures = 1;
        h.store.active = [_row(1)];
        h.active = [_app('keep')];
        var done = false;
        h.loader.loadNotifications().then((_) => done = true);
        async.flushMicrotasks();
        expect(h.store.activeReads, 1);
        h.disposed = true;
        async.elapse(const Duration(seconds: 5));
        expect(done, isTrue);
        expect(h.store.activeReads, 1);
        expect(h.ids, ['keep']);
        expect(h.events, isEmpty);
        expect(h.adopted, isEmpty);
        expect(h.loader.notificationsLoadError, isNull);
      });
    });

    test('disposed while the history read is pending replaces nothing', () {
      fakeAsync((async) {
        h.store.historyGate = Completer<void>();
        h.store.history = [_hist(1, minute: 0)];
        h.history = [_app('keep')];
        var done = false;
        h.loader.loadHistory().then((_) => done = true);
        async.flushMicrotasks();
        expect(h.store.historyReads, 1);
        h.disposed = true;
        h.store.historyGate!.complete();
        async.flushMicrotasks();
        expect(done, isTrue);
        expect(h.history.single.id, 'keep');
        expect(h.noted, isEmpty);
        expect(h.events, isEmpty);
        expect(h.loader.historyLoadError, isNull);
      });
    });

    test('logs how many notifications loaded and how many were filtered', () async {
      h.excluded = {'x'};
      h.store.active = [_row(1, pkg: 'x'), _row(2), _row(3, pkg: 'x')];
      await h.loader.loadNotifications();
      expect(printed, [
        'NotificationProvider: Loading notifications from database...',
        'NotificationProvider: Loaded 1 notifications from database (2 filtered by exclusion).',
      ]);

      printed.clear();
      h.excluded = {};
      h.store.active = [_row(1), _row(2)];
      await h.loader.loadNotifications();
      expect(
        printed.last,
        'NotificationProvider: Loaded 2 notifications from database (0 filtered by exclusion).',
      );
    });

    test('logs how many history entries loaded', () async {
      h.store.history = [
        _hist(1, minute: 0),
        _hist(2, minute: 1),
        _hist(3, minute: 2),
      ];
      await h.loader.loadHistory();
      expect(printed, [
        'NotificationProvider: Loading history from database...',
        'NotificationProvider: Loaded 3 history entries from database.',
      ]);
    });
  });
}

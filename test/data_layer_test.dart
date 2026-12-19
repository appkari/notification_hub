import 'dart:async';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io' show Platform;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/services/icon_cache_service.dart';
import 'package:notihub/services/notification_service.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Same library name the sqlite3 package opens on this platform.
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

final bool hasSqlite = _sqliteAvailable();
final bool inCi = Platform.environment['CI'] != null;
final String? sqliteSkip =
    hasSqlite ? null : 'libsqlite3 is not available on this machine';

AppNotification note(
  String id, {
  String pkg = 'com.a',
  String title = 'hello',
  String? body,
  String? iconData,
  bool isRemoved = false,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: title,
  // Distinct per id by default, so fixtures are not repeats of each other.
  body: body ?? 'x$id',
  timestamp: DateTime(2026, 1, 1),
  iconData: iconData,
  isRemoved: isRemoved,
);

Rule rule(Map<String, Object?> json) => Rule.tryParse({'name': 'r', ...json})!;

class FakeService implements NotificationService {
  final controller = StreamController<AppNotification>.broadcast();
  final calls = <String>[];
  bool listenerAtStart = false;
  int initializeFailures = 0;
  Completer<void>? initializeGate;
  Future<void> Function()? onStartListening;
  final queued = <AppNotification>[];
  bool listenerAtDrain = false;
  void Function()? onAck;

  @override
  Stream<AppNotification> get notificationsStream => controller.stream;
  @override
  bool get isListening => true;
  @override
  bool get removeIfSourceAppRemoves => true;
  @override
  Future<void> initialize() async {
    calls.add('initialize');
    if (initializeGate != null) await initializeGate!.future;
    if (initializeFailures > 0) {
      initializeFailures--;
      throw StateError('init failed');
    }
  }

  @override
  Future<bool> isPermissionGranted() async => true;
  @override
  Future<void> startListening() async {
    calls.add('startListening');
    listenerAtStart = controller.hasListener;
    await onStartListening?.call();
  }

  @override
  Future<PendingDrain> drainPendingEvents({
    DateTime? now,
    bool force = false,
  }) async {
    calls.add('drainPendingEvents');
    listenerAtDrain = controller.hasListener;
    final count = queued.length;
    for (final n in queued) {
      controller.add(n);
    }
    queued.clear();
    return PendingDrain(count: count, upToSeq: count == 0 ? null : 7);
  }

  @override
  Future<void> ackPendingEvents(int upToSeq) async {
    calls.add('ack $upToSeq');
    onAck?.call();
  }

  @override
  Future<Set<String>> getExcludedApps() async => {};
  @override
  Future<Set<String>> getExcludedChannelKeys() async => {};
  @override
  String excludedChannelKey(String packageName, String channelId) =>
      '$packageName|$channelId';
  @override
  Future<void> clearAllNotifications() async {}
  @override
  Future<void> removeNotificationFromSystemTray(String? key) async {}
  @override
  Future<void> updateSummaryNotification({
    required int count,
    required List<String> packages,
  }) async {}
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeIcons implements IconCacheService {
  Duration delay = Duration.zero;
  @override
  Future<void> cacheIcon(String packageName, String base64Icon) =>
      Future<void>.delayed(delay);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// In-memory store keyed by package and id, like the real tables.
class MemStore implements NotificationStore {
  final active = <String, db.NotificationsCompanion>{};
  final history = <String, db.NotificationHistoryCompanion>{};
  final log = <String>[];
  int clearNotificationsCalls = 0;
  int readFailures = 0;
  Duration historyInsertDelay = Duration.zero;

  static String k(String pkg, String id) => '$pkg|$id';

  @override
  Future<List<db.Notification>> getAllNotifications() async {
    if (readFailures > 0) {
      readFailures--;
      throw StateError('database is locked');
    }
    return [
      for (final e in active.values)
        db.Notification(
          id: e.id.value,
          packageName: e.packageName.value,
          appName: e.appName.value,
          title: e.title.value,
          body: e.body.value,
          timestamp: e.timestamp.value,
          iconData: null,
          isRemoved: false,
          key: null,
          hasContentIntent: false,
          channelId: null,
          channelName: null,
          saved: e.saved.present && e.saved.value,
        ),
    ];
  }

  @override
  Future<void> insertNotification(db.NotificationsCompanion entry) async {
    active[k(entry.packageName.value, entry.id.value)] = entry;
  }

  @override
  Future<void> deleteNotification(String packageName, String id) async {
    log.add('deleteNotification $packageName $id');
    active.remove(k(packageName, id));
  }

  @override
  Future<void> clearNotifications() async {
    clearNotificationsCalls++;
    active.clear();
  }

  @override
  Future<List<db.NotificationHistoryData>> getAllHistory() async {
    if (readFailures > 0) {
      readFailures--;
      throw StateError('database is locked');
    }
    return [
      for (final e in history.values)
        db.NotificationHistoryData(
          id: e.id.value,
          packageName: e.packageName.value,
          appName: e.appName.value,
          title: e.title.value,
          body: e.body.value,
          timestamp: e.timestamp.value,
          iconData: null,
          isRemoved: false,
          key: null,
          hasContentIntent: false,
          channelId: null,
          channelName: null,
          archivedAt: e.archivedAt.present ? e.archivedAt.value : null,
          saved: e.saved.present && e.saved.value,
        ),
    ];
  }

  @override
  Future<void> insertHistory(db.NotificationHistoryCompanion entry) async {
    await Future<void>.delayed(historyInsertDelay);
    history[k(entry.packageName.value, entry.id.value)] = entry;
  }

  @override
  Future<void> deleteHistory(String packageName, String id) async =>
      history.remove(k(packageName, id));

  @override
  Future<void> setSaved(String packageName, String id, bool saved) async {
    final key = k(packageName, id);
    final a = active[key];
    if (a != null) active[key] = a.copyWith(saved: Value(saved));
    final h = history[key];
    if (h != null) history[key] = h.copyWith(saved: Value(saved));
  }

  @override
  Future<void> clearHistory() async =>
      history.removeWhere((_, e) => !(e.saved.present && e.saved.value));

  @override
  Future<void> deleteHistoryOlderThan(DateTime cutoff) async {
    log.add('prune');
  }

  /// What the last [pruneHistory] was asked to do.
  DateTime? lastDefaultCutoff;
  Map<String, DateTime?> lastOverrideCutoffs = {};

  @override
  Future<void> pruneHistory({
    DateTime? defaultCutoff,
    Map<String, DateTime?> overrideCutoffs = const {},
  }) async {
    log.add('prune');
    lastDefaultCutoff = defaultCutoff;
    lastOverrideCutoffs = overrideCutoffs;
    history.removeWhere((_, e) {
      if (e.saved.present && e.saved.value) return false;
      final pkg = e.packageName.value;
      final cutoff =
          overrideCutoffs.containsKey(pkg)
              ? overrideCutoffs[pkg]
              : defaultCutoff;
      if (cutoff == null) return false;
      final at = e.archivedAt.present ? e.archivedAt.value : null;
      return (at ?? e.timestamp.value).isBefore(cutoff);
    });
  }

  @override
  Future<List<db.Notification>> getPaginatedNotifications(
    int offset,
    int limit,
  ) async => [];

  @override
  Future<void> restoreFromHistory(
    List<db.NotificationsCompanion> entries,
  ) async {
    for (final e in entries) {
      active[k(e.packageName.value, e.id.value)] = e;
      history.remove(k(e.packageName.value, e.id.value));
    }
  }
}

class Harness {
  Harness() {
    provider = NotificationProvider(
      notificationService: service,
      iconCacheService: icons,
      store: store,
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
    );
  }
  final service = FakeService();
  final icons = FakeIcons();
  final store = MemStore();
  late final NotificationProvider provider;
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NotificationProvider.loadRetryDelay = Duration.zero;
  });

  group('identity is package plus id', () {
    test(
      'same id in two apps are separate; removing one keeps the other',
      () async {
        final h = Harness();
        addTearDown(h.provider.dispose);
        await h.provider.debugIngest(note('7', pkg: 'com.a', title: 'A'));
        await h.provider.debugIngest(note('7', pkg: 'com.b', title: 'B'));
        expect(h.provider.notifications, hasLength(2));
        expect(h.store.active.keys, unorderedEquals(['com.a|7', 'com.b|7']));

        await h.provider.removeNotification('7', packageName: 'com.a');
        expect(h.provider.notifications.map((n) => n.title), ['B']);
        expect(h.store.active.keys, ['com.b|7']);
        expect(h.store.history.keys, ['com.a|7']);
      },
    );

    test('restoring one app does not touch the other app history', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(note('7', pkg: 'com.a'));
      await h.provider.debugIngest(note('7', pkg: 'com.b'));
      await h.provider.removeNotification('7', packageName: 'com.a');
      await h.provider.removeNotification('7', packageName: 'com.b');
      await h.provider.restoreNotification(note('7', pkg: 'com.a'));
      expect(h.store.history.keys, ['com.b|7']);
      expect(h.store.active.keys, ['com.a|7']);
    });

    test('a removal from the source app removes only that app item', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      h.service.controller.add(note('7', pkg: 'com.a'));
      h.service.controller.add(note('7', pkg: 'com.b'));
      h.service.controller.add(note('7', pkg: 'com.a', isRemoved: true));
      await settle();
      expect(h.store.active.keys, ['com.b|7']);
    });
  });

  group('history retention', () {
    test('archiving stamps archivedAt with the archive time', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(note('1'));
      final before = DateTime.now();
      await h.provider.removeNotification('1', packageName: 'com.a');
      final stamp = h.store.history['com.a|1']!.archivedAt.value!;
      expect(stamp.isBefore(before), isFalse);
      // The notification was posted long ago; the stamp is not that time.
      expect(stamp.isAfter(DateTime(2026, 1, 2)), isTrue);
    });

    test('history is listed newest archived first', () async {
      // Fixed old dates: keep forever so the fake store's pruning ignores them.
      SharedPreferences.setMockInitialValues({'historyDays': 0});
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.store.history['com.a|1'] = db.NotificationHistoryCompanion.insert(
        id: '1',
        packageName: 'com.a',
        appName: 'a',
        title: 'old post, archived last',
        body: '',
        timestamp: DateTime(2020),
        archivedAt: Value(DateTime(2026, 3)),
      );
      h.store.history['com.a|2'] = db.NotificationHistoryCompanion.insert(
        id: '2',
        packageName: 'com.a',
        appName: 'a',
        title: 'new post, archived first',
        body: '',
        timestamp: DateTime(2026, 2),
        archivedAt: Value(DateTime(2026, 2)),
      );
      await h.provider.loadHistory();
      expect(h.provider.notificationHistory.map((n) => n.id), ['1', '2']);
    });
  });

  group('event order and startup', () {
    test('a removal cannot overtake its own slow post', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.icons.delay = const Duration(milliseconds: 60);
      await h.provider.testInitialize();
      h.service.controller.add(note('1', iconData: 'aWNvbg=='));
      h.service.controller.add(note('1', isRemoved: true));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(h.provider.notifications, isEmpty);
      expect(h.store.active, isEmpty);
      expect(h.store.history.keys, ['com.a|1']);
    });

    test('subscribes before startListening and keeps early events', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.service.onStartListening = () async {
        h.service.controller.add(note('early'));
      };
      await h.provider.testInitialize();
      await settle();
      expect(h.service.listenerAtStart, isTrue);
      expect(h.provider.notifications.map((n) => n.id), ['early']);
    });

    test('a failed start still listens and can be retried', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.service.initializeFailures = 1;
      await h.provider.testInitialize();
      expect(h.provider.initError, isNotNull);
      h.service.controller.add(note('1'));
      await settle();
      expect(h.provider.notifications, hasLength(1));

      await h.provider.retryInitialize();
      expect(h.provider.initError, isNull);
      h.service.controller.add(note('2'));
      await settle();
      // One subscription only: no duplicate handling.
      expect(h.provider.notifications.map((n) => n.id).toSet(), {'1', '2'});
      expect(h.store.active, hasLength(2));
    });
  });

  group('retry merges instead of replacing', () {
    test('items already in memory survive a retry load', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.service.initializeFailures = 1;
      await h.provider.testInitialize();
      // Held in memory only, as if its database write has not finished.
      await h.provider.debugIngest(note('mem'));
      h.store.active.remove('com.a|mem');
      await h.store.insertNotification(
        db.NotificationsCompanion.insert(
          id: 'db',
          packageName: 'com.a',
          appName: 'a',
          title: 't',
          body: 'b',
          timestamp: DateTime(2026),
        ),
      );
      await h.provider.retryInitialize();
      expect(h.provider.notifications.map((n) => n.id).toSet(), {'mem', 'db'});
    });
  });

  group('clearAllNotifications', () {
    test('keeps snoozed items and items that arrive while clearing', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.addRule(
        rule({
          'action': 'snooze',
          'snoozeMinutes': 60,
          'anyWords': ['later'],
        }),
      );
      await h.provider.debugIngest(note('1', title: 'one'));
      await h.provider.debugIngest(note('2', title: 'later please'));
      expect(h.provider.notifications.map((n) => n.id), ['1']);

      h.store.historyInsertDelay = const Duration(milliseconds: 30);
      final clearing = h.provider.clearAllNotifications();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final arriving = h.provider.debugIngest(
        note('3', title: 'arrived meanwhile'),
      );
      final cleared = await clearing;
      await arriving;

      expect(cleared.map((n) => n.id), ['1']);
      expect(h.store.clearNotificationsCalls, 0);
      expect(h.store.active.keys, unorderedEquals(['com.a|2', 'com.a|3']));
      expect(h.provider.notifications.map((n) => n.id), ['3']);
      expect(h.store.history.keys, ['com.a|1']);
    });
  });

  group('rules on updates', () {
    test('an update that now matches an ignore rule is dropped', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.addRule(
        rule({
          'action': 'ignore',
          'anyWords': ['spam'],
        }),
      );
      await h.provider.debugIngest(note('1', title: 'fine'));
      expect(h.store.active.keys, ['com.a|1']);
      await h.provider.debugIngest(note('1', title: 'spam now'));
      expect(h.provider.notifications, isEmpty);
      expect(h.store.active, isEmpty);
    });

    test('an update that matches a snooze rule is hidden', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.addRule(
        rule({
          'action': 'snooze',
          'snoozeMinutes': 60,
          'anyWords': ['later'],
        }),
      );
      await h.provider.debugIngest(note('1', title: 'fine'));
      expect(h.provider.notifications, hasLength(1));
      await h.provider.debugIngest(note('1', title: 'later'));
      expect(h.provider.notifications, isEmpty);
      expect(h.store.active, hasLength(1));
      // A later update that no longer matches shows it again.
      await h.provider.debugIngest(note('1', title: 'ready'));
      expect(h.provider.notifications, hasLength(1));
    });

    test('updates with no rules still replace in place', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(note('1', body: '10%'));
      await h.provider.debugIngest(note('1', body: '60%'));
      expect(h.provider.notifications.single.body, '60%');
      expect(h.store.active['com.a|1']!.body.value, '60%');
    });
  });

  group('native queue', () {
    test('replay does not wait for the startup gate timeout and acks '
        'only after the events are stored', () async {
      NotificationProvider.startupGateTimeout = const Duration(seconds: 2);
      addTearDown(
        () =>
            NotificationProvider.startupGateTimeout = const Duration(
              seconds: 20,
            ),
      );
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.service.queued.addAll([
        note('1', title: 'first'),
        note('2', title: 'second'),
        note('1', isRemoved: true),
      ]);
      Set<String>? storedAtAck;
      Set<String>? historyAtAck;
      h.service.onAck = () {
        storedAtAck = h.store.active.keys.toSet();
        historyAtAck = h.store.history.keys.toSet();
      };
      final watch = Stopwatch()..start();
      await h.provider.testInitialize();
      watch.stop();
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      expect(h.service.listenerAtDrain, isTrue);
      expect(h.service.queued, isEmpty);
      expect(
        h.service.calls,
        containsAllInOrder(['drainPendingEvents', 'ack 7']),
      );
      expect(storedAtAck, {'com.a|2'});
      expect(historyAtAck, {'com.a|1'});
      expect(h.provider.notifications.map((n) => n.title), ['second']);
    });
  });

  group('replayed posts', () {
    test('keep the known icon and never overwrite a newer version', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(note('1', title: 'live', iconData: 'ICON'));
      final replay = note('1', title: 'replayed').copyWith(
        timestamp: DateTime(2026, 1, 1).add(const Duration(minutes: 1)),
      );
      await h.provider.debugIngest(replay);
      expect(h.provider.notifications.single.title, 'replayed');
      expect(h.provider.notifications.single.iconData, 'ICON');

      final older = note(
        '1',
        title: 'older',
      ).copyWith(timestamp: DateTime(2025, 12, 31));
      // A live event with an old clock still wins; only replays are skipped.
      await h.provider.debugIngest(older);
      expect(h.provider.notifications.single.title, 'older');
      await h.provider.debugIngest(
        AppNotification.fromMap({
          'id': '1',
          'packageName': 'com.a',
          'title': 'stale replay',
          'timestamp': DateTime(2025, 1, 1).millisecondsSinceEpoch,
          'fromQueue': true,
        }),
      );
      expect(h.provider.notifications.single.title, 'older');
    });
  });

  group('disposal', () {
    test('dispose during startup creates nothing and never notifies', () async {
      final h = Harness();
      h.service.initializeGate = Completer<void>();
      var notified = 0;
      h.provider.addListener(() => notified++);
      final init = h.provider.testInitialize();
      await settle();
      h.provider.dispose();
      h.service.initializeGate!.complete();
      await init;
      await settle();
      expect(notified, 0);
      expect(h.service.calls, isNot(contains('startListening')));
      // Events after dispose are ignored without errors.
      h.service.controller.add(note('1'));
      await settle();
      expect(h.store.active, isEmpty);
    });

    test('disposing a provider keeps the service stream open', () async {
      final h = Harness();
      h.provider.dispose();
      NotificationService().dispose();
      var done = false;
      final sub = NotificationService().notificationsStream.listen(
        (_) {},
        onDone: () => done = true,
      );
      await settle();
      expect(done, isFalse);
      await sub.cancel();
    });
  });

  group('load errors', () {
    test('one failed read is retried and leaves no error', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.store.insertNotification(
        db.NotificationsCompanion.insert(
          id: '1',
          packageName: 'com.a',
          appName: 'a',
          title: 't',
          body: 'b',
          timestamp: DateTime(2026),
        ),
      );
      h.store.readFailures = 1;
      await h.provider.loadNotifications();
      expect(h.provider.loadError, isNull);
      expect(h.provider.notifications, hasLength(1));
    });

    test(
      'two failed reads set loadError, keep data, and Retry clears it',
      () async {
        final h = Harness();
        addTearDown(h.provider.dispose);
        await h.provider.debugIngest(note('1'));
        h.store.readFailures = 4;
        await h.provider.reloadAll();
        expect(h.provider.loadError, isNotNull);
        expect(h.provider.notifications, hasLength(1));
        expect(h.store.active, hasLength(1));

        h.store.readFailures = 0;
        await h.provider.reloadAll();
        expect(h.provider.loadError, isNull);
      },
    );
  });

  group('snooze bookkeeping', () {
    test('removing a snoozed item saves the snooze list', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.addRule(
        rule({
          'action': 'snooze',
          'snoozeMinutes': 60,
          'anyWords': ['later'],
        }),
      );
      await h.provider.debugIngest(note('1', title: 'later'));
      await settle();
      var prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('rule_snoozed_until_v1'), contains('com.a|1'));

      await h.provider.removeNotification('1', packageName: 'com.a');
      await settle();
      prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('rule_snoozed_until_v1') ?? '',
        isNot(contains('com.a|1')),
      );
    });
  });

  group('real SQLite', () {
    // On CI the database tests must run, never skip silently.
    if (!hasSqlite && inCi) {
      test('libsqlite3 is installed on CI', () {
        fail('libsqlite3 is missing: install libsqlite3-dev in the workflow');
      });
    }

    db.NotificationsCompanion row(String pkg, String id) =>
        db.NotificationsCompanion.insert(
          id: id,
          packageName: pkg,
          appName: pkg,
          title: 't $pkg',
          body: 'b',
          timestamp: DateTime(2026),
        );

    test('two apps with the same id are two rows', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      await d.insertNotification(row('com.a', '7'));
      await d.insertNotification(row('com.b', '7'));
      expect(await d.getAllNotifications(), hasLength(2));
      await d.deleteNotification('com.a', '7');
      final left = await d.getAllNotifications();
      expect(left.single.packageName, 'com.b');
    }, skip: sqliteSkip);

    test('history delete and restore are per app', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      for (final pkg in ['com.a', 'com.b']) {
        await d.insertHistory(
          db.NotificationHistoryCompanion.insert(
            id: '7',
            packageName: pkg,
            appName: pkg,
            title: 't',
            body: 'b',
            timestamp: DateTime(2026),
          ),
        );
      }
      await d.restoreFromHistory([row('com.a', '7')]);
      expect((await d.getAllHistory()).single.packageName, 'com.b');
      expect((await d.getAllNotifications()).single.packageName, 'com.a');
      await d.deleteHistory('com.b', '7');
      expect(await d.getAllHistory(), isEmpty);
    }, skip: sqliteSkip);

    test('retention counts from archive time, not post time', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      final now = DateTime.now();
      Future<void> add(String id, DateTime posted, DateTime? archived) =>
          d.insertHistory(
            db.NotificationHistoryCompanion.insert(
              id: id,
              packageName: 'com.a',
              appName: 'a',
              title: id,
              body: '',
              timestamp: posted,
              archivedAt: Value(archived),
            ),
          );
      await add(
        'old-post-just-archived',
        now.subtract(const Duration(days: 30)),
        now,
      );
      await add(
        'archived-long-ago',
        now.subtract(const Duration(days: 30)),
        now.subtract(const Duration(days: 20)),
      );
      await add(
        'legacy-null-old',
        now.subtract(const Duration(days: 30)),
        null,
      );
      await add('legacy-null-new', now, null);

      await d.deleteHistoryOlderThan(now.subtract(const Duration(days: 7)));
      final ids = (await d.getAllHistory()).map((h) => h.id).toList();
      expect(ids, ['old-post-just-archived', 'legacy-null-new']);
    }, skip: sqliteSkip);

    for (final from in [1, 2, 3, 4, 5]) {
      test('upgrade from schema $from keeps rows and the new layout', () async {
        final cols = [
          'id TEXT NOT NULL',
          'package_name TEXT NOT NULL',
          'app_name TEXT NOT NULL',
          'title TEXT NOT NULL',
          'body TEXT NOT NULL',
          'timestamp INTEGER NOT NULL',
          'icon_data TEXT NULL',
          'is_removed INTEGER NOT NULL DEFAULT 0',
          if (from >= 2) 'key TEXT NULL',
          if (from >= 3) 'has_content_intent INTEGER NOT NULL DEFAULT 0',
          if (from >= 4) 'channel_id TEXT NULL',
          if (from >= 4) 'channel_name TEXT NULL',
          'PRIMARY KEY (id)',
        ].join(', ');
        final posted = DateTime(2025, 6, 1).millisecondsSinceEpoch ~/ 1000;
        final d = db.AppDatabase(
          executor: NativeDatabase.memory(
            setup: (raw) {
              raw.execute('CREATE TABLE notifications ($cols)');
              raw.execute('CREATE TABLE notification_history ($cols)');
              if (from >= 5) {
                raw.execute(
                  'CREATE INDEX idx_notifications_timestamp ON notifications (timestamp DESC)',
                );
                raw.execute(
                  'CREATE INDEX idx_notifications_package ON notifications (package_name)',
                );
                raw.execute(
                  'CREATE INDEX idx_history_timestamp ON notification_history (timestamp DESC)',
                );
              }
              raw.execute(
                "INSERT INTO notifications (id, package_name, app_name, title, body, timestamp) "
                "VALUES ('1', 'com.a', 'A', 'first', 'b1', $posted)",
              );
              raw.execute(
                "INSERT INTO notification_history (id, package_name, app_name, title, body, timestamp) "
                "VALUES ('9', 'com.a', 'A', 'hist', 'hb', $posted)",
              );
              raw.execute('PRAGMA user_version = $from');
            },
          ),
        );
        addTearDown(d.close);

        final active = await d.getAllNotifications();
        expect(active.single.title, 'first');
        expect(active.single.packageName, 'com.a');
        final history = await d.getAllHistory();
        expect(history.single.title, 'hist');
        expect(history.single.archivedAt, history.single.timestamp);

        // The new identity: the same id in another app is a separate row.
        await d.insertNotification(row('com.b', '1'));
        expect(await d.getAllNotifications(), hasLength(2));

        for (final table in ['notifications', 'notification_history']) {
          final info = await d.customSelect('PRAGMA table_info($table)').get();
          final pk =
              info.where((r) => r.read<int>('pk') > 0).toList()..sort(
                (a, b) => a.read<int>('pk').compareTo(b.read<int>('pk')),
              );
          expect(pk.map((r) => r.read<String>('name')), ['package_name', 'id']);
        }
        final histCols = (await d
                .customSelect('PRAGMA table_info(notification_history)')
                .get())
            .map((r) => r.read<String>('name'));
        expect(histCols, contains('archived_at'));

        final version = await d.customSelect('PRAGMA user_version').getSingle();
        expect(version.data.values.single, 7);
        final indexes =
            await d
                .customSelect(
                  "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'",
                )
                .get();
        expect(
          indexes.map((r) => r.read<String>('name')),
          containsAll([
            'idx_notifications_timestamp',
            'idx_notifications_package',
            'idx_history_timestamp',
            'idx_history_archived_at',
          ]),
        );
      }, skip: sqliteSkip);
    }
  });
}

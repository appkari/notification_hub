import 'dart:async';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io' show Platform;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/message_key.dart' show MessageKey;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/services/icon_cache_service.dart';
import 'package:notihub/services/notification_service.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/services/rule_engine.dart' show StoredRule;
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
  final trayRemovals = <String?>[];
  final savedTrayRemovals = <String?>[];

  /// Keys Android will not let the app remove.
  final stuckKeys = <String>{};

  /// Every list of rules the provider handed to the Android side.
  final mirroredRules = <List<StoredRule>>[];
  bool removeFromShade = true;
  bool listenerAtStart = false;
  int initializeFailures = 0;
  Completer<void>? initializeGate;
  Future<void> Function()? onStartListening;
  final queued = <AppNotification>[];
  bool listenerAtDrain = false;
  void Function()? onAck;
  final signals = StreamController<Map<String, String>>.broadcast();
  Completer<void>? drainGate;

  // The native queue: seq -> event. [queued] is what the test adds; a drain
  // moves it here and hands out what was not handed out yet.
  final native = <int, AppNotification>{};
  int _seq = 0;
  int _delivered = 0;

  @override
  Stream<AppNotification> get notificationsStream => controller.stream;
  @override
  Stream<Map<String, String>> get pendingEventSignals => signals.stream;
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

  int pendingMarks = 0;
  bool mirrorResult = true;

  @override
  Future<bool> syncIgnoreRulesToNative(Iterable<StoredRule> rules) async {
    mirroredRules.add(rules.toList());
    return mirrorResult;
  }

  @override
  Future<void> markIgnoreRulesPending() async {
    pendingMarks++;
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
    await drainGate?.future;
    listenerAtDrain = controller.hasListener;
    for (final n in queued) {
      native[++_seq] = n;
    }
    queued.clear();
    final fresh = [
      for (final e in native.entries)
        if (e.key > _delivered) e,
    ];
    for (final e in fresh) {
      controller.add(e.value.copyWith(pendingSeq: e.key));
    }
    if (fresh.isNotEmpty) _delivered = fresh.last.key;
    return PendingDrain(
      count: fresh.length,
      upToSeq: fresh.isEmpty ? null : fresh.last.key,
      seqs: [for (final e in fresh) e.key],
    );
  }

  /// Like the native queue: a newer post of the same tray key replaces a
  /// queued one, which gets a new, higher seq.
  void supersede(int seq, AppNotification newer) {
    native.remove(seq);
    native[++_seq] = newer;
  }

  @override
  Future<void> ackPendingEvents(int upToSeq, {bool redeliver = false}) async {
    calls.add(redeliver ? 'ack $upToSeq redeliver' : 'ack $upToSeq');
    native.removeWhere((seq, _) => seq <= upToSeq);
    if (redeliver) _delivered = 0;
    onAck?.call();
  }

  Set<String> excludedApps = {};
  @override
  Future<Set<String>> getExcludedApps() async => {...excludedApps};
  @override
  Future<Set<String>> getExcludedChannelKeys() async => {};
  @override
  String excludedChannelKey(String packageName, String channelId) =>
      '$packageName|$channelId';
  @override
  @override
  bool get removeSystemTrayNotification => removeFromShade;
  @override
  Future<void> removeNotificationFromSystemTray(String? key) async {
    trayRemovals.add(key);
  }

  void Function()? onSavedRemoval;
  @override
  Future<bool> removeSavedFromSystemTray(String? key) async {
    onSavedRemoval?.call();
    savedTrayRemovals.add(key);
    return !stuckKeys.contains(key);
  }

  @override
  Future<void> updateSummaryNotification({
    required int count,
    required List<String> packages,
  }) async {}
  @override
  Future<void> excludeApp(String packageName) async {}
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeIcons implements IconCacheService {
  Duration delay = Duration.zero;
  final cached = <String>[];
  @override
  Future<void> cacheIcon(String packageName, String base64Icon) {
    cached.add(packageName);
    return Future<void>.delayed(delay);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// In-memory store like the real tables: both tables keep one row per message,
/// so a second message under the same package and id is stored under
/// `pkg|id#2` (and so on). The first one keeps the plain `pkg|id` key. Active
/// rows are told apart by row id, as in the database.
class MemStore implements NotificationStore, MessageStore {
  final active = <String, db.NotificationsCompanion>{};
  final history = <String, db.NotificationHistoryCompanion>{};
  final log = <String>[];
  int clearNotificationsCalls = 0;
  int readFailures = 0;
  Duration historyInsertDelay = Duration.zero;

  /// Makes [insertNotification] throw for the entries it returns true for.
  bool Function(db.NotificationsCompanion entry)? failInsertWhere;

  static String k(String pkg, String id) => '$pkg|$id';

  final _rowIds = <String, int>{};
  int _lastRowId = 0;
  int _lastActiveRowId = 0;

  /// Where an active [entry] goes: the first free key for its package and id.
  String _activeKeyFor(db.NotificationsCompanion entry) {
    final base = k(entry.packageName.value, entry.id.value);
    var key = base;
    for (var n = 2; active.containsKey(key); n++) {
      key = '$base#$n';
    }
    return key;
  }

  static MessageKey _activeMessageKey(db.NotificationsCompanion e) =>
      MessageKey(
        packageName: e.packageName.value,
        id: e.id.value,
        title: e.title.value,
        body: e.body.value,
        timestamp: e.timestamp.value,
      );

  static MessageKey _keyOf(db.NotificationHistoryCompanion e) => MessageKey(
    packageName: e.packageName.value,
    id: e.id.value,
    title: e.title.value,
    body: e.body.value,
    timestamp: e.timestamp.value,
  );

  /// The history key of the stored copy of this message, if there is one.
  String? _historyKeyOf(MessageKey m) {
    for (final e in history.entries) {
      if (_keyOf(e.value).dedupeKey == m.dedupeKey) return e.key;
    }
    return null;
  }

  /// Where [entry] goes: over the same message, else the first free key.
  String _historyKeyFor(db.NotificationHistoryCompanion entry) {
    final same = _historyKeyOf(_keyOf(entry));
    if (same != null) return same;
    final base = k(entry.packageName.value, entry.id.value);
    var key = base;
    for (var n = 2; history.containsKey(key); n++) {
      key = '$base#$n';
    }
    return key;
  }

  @override
  Future<List<db.Notification>> getAllNotifications() async {
    if (readFailures > 0) {
      readFailures--;
      throw StateError('database is locked');
    }
    return [
      for (final e in active.values)
        db.Notification(
          rowId: e.rowId.value,
          id: e.id.value,
          packageName: e.packageName.value,
          appName: e.appName.value,
          title: e.title.value,
          body: e.body.value,
          timestamp: e.timestamp.value,
          iconData: null,
          isRemoved: false,
          key: e.key.present ? e.key.value : null,
          hasContentIntent: false,
          channelId: null,
          channelName: null,
          saved: e.saved.present && e.saved.value,
        ),
    ];
  }

  @override
  Future<void> insertNotification(db.NotificationsCompanion entry) async {
    if (failInsertWhere?.call(entry) ?? false) {
      throw StateError('database or disk is full');
    }
    final stored =
        entry.rowId.present
            ? entry
            : entry.copyWith(rowId: Value(++_lastActiveRowId));
    if (stored.rowId.value > _lastActiveRowId) {
      _lastActiveRowId = stored.rowId.value;
    }
    // The same row id rewrites that row, which may now have another id.
    active.removeWhere((_, e) => e.rowId.value == stored.rowId.value);
    active[_activeKeyFor(stored)] = stored;
  }

  @override
  Future<void> deleteNotificationRow(int rowId) async {
    for (final e in active.entries.toList()) {
      if (e.value.rowId.value == rowId) {
        log.add(
          'deleteNotification ${e.value.packageName.value} ${e.value.id.value}',
        );
        active.remove(e.key);
      }
    }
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
      for (final MapEntry(key: key, value: e) in history.entries)
        db.NotificationHistoryData(
          rowId: _rowIds.putIfAbsent(key, () => ++_lastRowId),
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
    history[_historyKeyFor(entry)] = entry;
  }

  @override
  Future<void> deleteHistory(String packageName, String id) async =>
      history.removeWhere(
        (_, e) => e.packageName.value == packageName && e.id.value == id,
      );

  @override
  Future<void> deleteHistoryMessage(MessageKey key) async {
    final at = _historyKeyOf(key);
    if (at != null) history.remove(at);
  }

  @override
  Future<void> setSaved(String packageName, String id, bool saved) async {
    for (final e in active.entries.toList()) {
      if (e.value.packageName.value == packageName && e.value.id.value == id) {
        active[e.key] = e.value.copyWith(saved: Value(saved));
      }
    }
    for (final e in history.entries.toList()) {
      if (e.value.packageName.value == packageName && e.value.id.value == id) {
        history[e.key] = e.value.copyWith(saved: Value(saved));
      }
    }
  }

  @override
  Future<void> setMessageSaved(MessageKey key, bool saved) async {
    for (final e in active.entries.toList()) {
      if (_activeMessageKey(e.value).dedupeKey == key.dedupeKey) {
        active[e.key] = e.value.copyWith(saved: Value(saved));
      }
    }
    final at = _historyKeyOf(key);
    if (at != null) history[at] = history[at]!.copyWith(saved: Value(saved));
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
      final message = _activeMessageKey(e);
      if (!active.values.any(
        (a) => _activeMessageKey(a).dedupeKey == message.dedupeKey,
      )) {
        await insertNotification(e);
      }
      final at = _historyKeyOf(
        MessageKey(
          packageName: e.packageName.value,
          id: e.id.value,
          title: e.title.value,
          body: e.body.value,
          timestamp: e.timestamp.value,
        ),
      );
      if (at != null) history.remove(at);
    }
  }
}

/// A [MemStore] that counts how often the whole history is read or pruned.
class CountingStore extends MemStore {
  int historyReads = 0;
  int prunes = 0;

  @override
  Future<List<db.NotificationHistoryData>> getAllHistory() {
    historyReads++;
    return super.getAllHistory();
  }

  @override
  Future<void> pruneHistory({
    DateTime? defaultCutoff,
    Map<String, DateTime?> overrideCutoffs = const {},
  }) {
    prunes++;
    return super.pruneHistory(
      defaultCutoff: defaultCutoff,
      overrideCutoffs: overrideCutoffs,
    );
  }
}

class Harness {
  Harness({MemStore? store}) : store = store ?? MemStore() {
    provider = NotificationProvider(
      notificationService: service,
      iconCacheService: icons,
      store: this.store,
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
    );
  }
  final service = FakeService();
  final icons = FakeIcons();
  final MemStore store;
  late final NotificationProvider provider;
}

/// Waits until everything already sent to [provider] is done: the events in
/// its queue and its background writes. It never sleeps for a fixed time, so a
/// busy machine cannot make a test fail. Without a provider it only lets the
/// event loop run, which is enough to see a stream or a timer fire.
Future<void> settle([NotificationProvider? provider]) async {
  await pumpEventQueue();
  await provider?.debugFlushEvents();
  await pumpEventQueue();
}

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
      await settle(h.provider);
      expect(h.store.active.keys, ['com.b|7']);
    });
  });

  group('an app that reuses an id', () {
    AppNotification msg(String title, {int minute = 0}) => note(
      '7',
      title: title,
      body: 'body of $title',
    ).copyWith(timestamp: DateTime(2026, 1, 1, 10, minute));

    test('keeps every dismissed message in history', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(msg('first'));
      await h.provider.removeNotification('7', packageName: 'com.a');
      await h.provider.debugIngest(msg('second', minute: 5));
      await h.provider.removeNotification('7', packageName: 'com.a');

      expect(h.provider.notificationHistory.map((n) => n.title), [
        'second',
        'first',
      ]);
      await h.provider.loadHistory();
      expect(
        h.provider.notificationHistory.map((n) => n.title),
        unorderedEquals(['first', 'second']),
      );
    });

    test('a saved flag applies to one message only', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(msg('first'));
      await h.provider.removeNotification('7', packageName: 'com.a');
      await h.provider.debugIngest(msg('second', minute: 5));

      final active = h.provider.notifications.single;
      await h.provider.toggleSavedMessage(active);

      expect(h.provider.notifications.single.saved, isTrue);
      expect(h.provider.notificationHistory.single.saved, isFalse);
      expect(h.provider.savedNotifications.map((n) => n.title), ['second']);

      // Saving the older one afterwards leaves the active one alone.
      await h.provider.toggleSavedMessage(active);
      await h.provider.toggleSavedMessage(
        h.provider.notificationHistory.single,
      );
      expect(h.provider.notifications.single.saved, isFalse);
      expect(h.provider.savedNotifications.map((n) => n.title), ['first']);
    });

    test('restoring one message leaves the others in history', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(msg('first'));
      await h.provider.removeNotification('7', packageName: 'com.a');
      await h.provider.debugIngest(msg('second', minute: 5));
      await h.provider.removeNotification('7', packageName: 'com.a');

      await h.provider.restoreNotification(msg('first'));
      expect(h.provider.notifications.single.title, 'first');
      expect(h.provider.notificationHistory.map((n) => n.title), ['second']);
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
      await settle(h.provider);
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
      await settle(h.provider);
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
      await settle(h.provider);
      expect(h.provider.notifications, hasLength(1));

      await h.provider.retryInitialize();
      expect(h.provider.initError, isNull);
      h.service.controller.add(note('2'));
      await settle(h.provider);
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

  group('changes for one app are queued with live posts', () {
    // A post that arrives while the change is awaiting its writes must run
    // before or after it, never between its awaits. The change finishes first
    // here only if it was queued ahead of the post.
    Future<List<String>> order(
      Future<Object?> Function(Harness h) change,
    ) async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(note('1', title: 'one'));
      h.store.historyInsertDelay = const Duration(milliseconds: 30);
      final done = <String>[];
      final changing = change(h).then((_) => done.add('change'));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final arriving = h.provider
          .debugIngest(note('2', title: 'arrived meanwhile'))
          .then((_) => done.add('post'));
      await Future.wait([changing, arriving]);
      return done;
    }

    test('clearAppNotifications finishes before a post that arrives', () async {
      expect(await order((h) => h.provider.clearAppNotifications('com.a')), [
        'change',
        'post',
      ]);
    });

    test('excludeApp finishes before a post that arrives', () async {
      expect(await order((h) => h.provider.excludeApp('com.a')), [
        'change',
        'post',
      ]);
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
        containsAllInOrder(['drainPendingEvents', 'ack 3']),
      );
      expect(storedAtAck, {'com.a|2'});
      expect(historyAtAck, {'com.a|1'});
      expect(h.provider.notifications.map((n) => n.title), ['second']);
    });

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await pumpEventQueue();
      }
    }

    test('a live signal drains the queue and acks only after the event is '
        'stored', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      h.service.calls.clear();
      Set<String>? storedAtAck;
      h.service.onAck = () => storedAtAck = h.store.active.keys.toSet();
      h.service.queued.add(note('9', title: 'live'));
      h.service.signals.add({});
      await until(() => h.service.calls.contains('ack 1'));
      expect(h.service.calls, ['drainPendingEvents', 'ack 1']);
      expect(storedAtAck, {'com.a|9'});
      expect(h.provider.notifications.map((n) => n.title), ['live']);
    });

    test('signals during a drain cost one more drain, and nothing is '
        'lost', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      h.service.calls.clear();
      h.service.drainGate = Completer<void>();
      h.service.queued.add(note('1', title: 'a'));
      h.service.signals.add({});
      await pumpEventQueue();
      h.service.queued.add(note('2', title: 'b'));
      h.service.signals.add({});
      h.service.signals.add({});
      await pumpEventQueue();
      h.service.drainGate!.complete();
      await until(
        () =>
            h.service.calls.where((c) => c == 'drainPendingEvents').length == 2,
      );
      await settle(h.provider);
      expect(h.service.calls, [
        'drainPendingEvents',
        'ack 2',
        'drainPendingEvents',
      ]);
      expect(h.provider.notifications.map((n) => n.title).toSet(), {'a', 'b'});
    });

    test('an icon sent with a signal is used for events without one', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      h.service.queued.add(note('3', title: 'iconless'));
      h.service.signals.add({'com.a': 'ICON64'});
      await until(() => h.provider.notifications.isNotEmpty);
      await settle(h.provider);
      expect(h.provider.notifications.single.iconData, 'ICON64');
    });

    test(
      'events that carry no icon at all are saved and cache nothing',
      () async {
        final h = Harness();
        addTearDown(h.provider.dispose);
        await h.provider.testInitialize();
        // The native side sends an icon once per package; later events have none.
        h.service.queued.add(note('1', title: 'first'));
        h.service.queued.add(note('2', title: 'second'));
        h.service.signals.add(<String, String>{});
        await until(() => h.provider.notifications.length == 2);
        await settle(h.provider);
        expect(h.provider.notifications.map((n) => n.title).toSet(), {
          'first',
          'second',
        });
        expect(
          h.provider.notifications.every((n) => n.iconData == null),
          isTrue,
        );
        expect(h.icons.cached, isEmpty);
      },
    );
  });

  group('queued events are acknowledged only after they were handled', () {
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await pumpEventQueue();
      }
    }

    List<String> acks(Harness h) =>
        h.service.calls.where((c) => c.startsWith('ack')).toList();

    Harness harness() {
      // Retries by signal in these tests, not by timer.
      NotificationProvider.replayRetryDelay = const Duration(hours: 1);
      addTearDown(
        () =>
            NotificationProvider.replayRetryDelay = const Duration(seconds: 30),
      );
      final h = Harness();
      addTearDown(h.provider.dispose);
      return h;
    }

    Future<void> signal(Harness h) async {
      final before = h.service.calls.length;
      h.service.signals.add({});
      await until(() => h.service.calls.length > before);
      await settle(h.provider);
    }

    test(
      'a failed save is not acknowledged and the event stays queued',
      () async {
        final h = harness();
        h.store.failInsertWhere = (_) => true;
        h.service.queued.add(note('1', title: 'lost?'));
        await h.provider.testInitialize();
        await settle(h.provider);
        expect(acks(h), isEmpty);
        expect(h.service.native.keys, [1]);
        expect(h.store.active, isEmpty);
      },
    );

    test('a later drain retries the event and then acknowledges it', () async {
      final h = harness();
      h.store.failInsertWhere = (_) => true;
      h.service.queued.add(note('1', title: 'retry me'));
      await h.provider.testInitialize();
      await settle(h.provider);
      expect(acks(h), isEmpty);

      h.store.failInsertWhere = null;
      await signal(h);
      await until(() => h.service.native.isEmpty);
      expect(h.service.native, isEmpty);
      expect(acks(h).last, 'ack 1');
      expect(h.provider.notifications.map((n) => n.title), ['retry me']);
    });

    test('a failed event holds back the ack of later events, which are '
        'saved once and not handled again', () async {
      final h = harness();
      h.store.failInsertWhere = (e) => e.title.value == 'poison';
      h.service.queued.addAll([
        note('1', title: 'first'),
        note('2', title: 'poison'),
        note('3', title: 'third'),
      ]);
      await h.provider.testInitialize();
      await settle(h.provider);
      // Only the event before the failed one is acknowledged.
      expect(acks(h), ['ack 1']);
      expect(h.service.native.keys, [2, 3]);
      expect(h.store.active.values.map((e) => e.title.value).toSet(), {
        'first',
        'third',
      });

      h.store.failInsertWhere = null;
      await signal(h);
      await until(() => h.service.native.isEmpty);
      expect(h.service.native, isEmpty);
      expect(h.provider.notifications.map((n) => n.title).toSet(), {
        'first',
        'poison',
        'third',
      });
      expect(h.store.active, hasLength(3));
    });

    test('a poison event is given up after three attempts and does not '
        'block the events behind it', () async {
      final h = harness();
      h.store.failInsertWhere = (e) => e.title.value == 'poison';
      h.service.queued.addAll([
        note('1', title: 'poison'),
        note('2', title: 'after'),
      ]);
      await h.provider.testInitialize();
      await settle(h.provider);
      expect(acks(h), isEmpty);
      await signal(h);
      expect(h.service.native.keys, [1, 2]);
      await signal(h);
      await until(() => h.service.native.isEmpty);
      // The third failure gives the event up: both are acknowledged.
      expect(h.service.native, isEmpty);
      expect(acks(h).last, 'ack 2');
      expect(h.store.active.values.map((e) => e.title.value), ['after']);

      // Nothing is tried again.
      final drains = h.service.calls.where((c) => c == 'drainPendingEvents');
      await settle(h.provider);
      expect(
        h.service.calls.where((c) => c == 'drainPendingEvents'),
        hasLength(drains.length),
      );
    });

    test('an event that failed after its row was saved does not make a '
        'second row when it is retried', () async {
      final h = harness();
      var failures = 1;
      h.service.onSavedRemoval = () {
        if (failures-- > 0) throw StateError('tray failed');
      };
      h.service.queued.add(note('1', title: 'half').copyWith(key: 'k1'));
      await h.provider.testInitialize();
      await settle(h.provider);
      expect(acks(h), isEmpty);
      expect(h.store.active, hasLength(1));

      await signal(h);
      await until(() => h.service.native.isEmpty);
      expect(h.service.native, isEmpty);
      expect(h.store.active, hasLength(1));
      expect(h.provider.notifications, hasLength(1));
    });

    test(
      'an event a rule dropped counts as handled and is acknowledged',
      () async {
        final h = harness();
        await h.provider.addRule(
          rule({
            'action': 'ignore',
            'anyWords': ['spam'],
          }),
        );
        h.service.queued.add(note('1', title: 'spam spam'));
        await h.provider.testInitialize();
        await settle(h.provider);
        expect(acks(h), ['ack 1']);
        expect(h.service.native, isEmpty);
        expect(h.store.active, isEmpty);
      },
    );

    test(
      'a failed event the native queue replaced does not block the ack',
      () async {
        final h = harness();
        h.store.failInsertWhere = (e) => e.title.value == 'poison';
        h.service.queued.add(note('1', title: 'poison').copyWith(key: 'k'));
        await h.provider.testInitialize();
        await settle(h.provider);
        expect(acks(h), isEmpty);
        // A newer post of the same tray key replaces the queued one (new seq).
        h.service.supersede(1, note('1', title: 'newer').copyWith(key: 'k'));
        await signal(h);
        await until(() => h.service.native.isEmpty);
        expect(h.service.native, isEmpty);
        expect(acks(h).last, 'ack 2');
        expect(h.store.active.values.map((e) => e.title.value), ['newer']);
        // No later pass redelivers or re-arms anything.
        final calls = h.service.calls.length;
        await settle(h.provider);
        expect(h.service.calls.length, calls);
      },
    );

    test(
      'a retried event never overwrites a newer row with older content',
      () async {
        final h = harness();
        var failOnce = true;
        h.store.failInsertWhere = (e) {
          if (failOnce && e.body.value == '50%') {
            failOnce = false;
            return true;
          }
          return false;
        };
        final first = AppNotification(
          id: 'p',
          packageName: 'com.a',
          appName: 'com.a',
          title: 'download',
          body: '50%',
          timestamp: DateTime.now().subtract(const Duration(seconds: 2)),
          key: 'kp',
        );
        // Both posts come in one drain: the first fails, the second is saved.
        h.service.queued.addAll([
          first,
          first.copyWith(body: '60%', timestamp: DateTime.now()),
        ]);
        await h.provider.testInitialize();
        await settle(h.provider);
        expect(acks(h), isEmpty);
        // The retry runs after the newer post was saved.
        await signal(h);
        await until(() => h.service.native.isEmpty);
        expect(h.service.native, isEmpty);
        expect(h.provider.notifications.map((n) => n.body), ['60%']);
        expect(h.store.active.values.map((e) => e.body.value), ['60%']);
      },
    );

    test('a failed event is tried again after the retry delay', () async {
      NotificationProvider.replayRetryDelay = const Duration(milliseconds: 10);
      addTearDown(
        () =>
            NotificationProvider.replayRetryDelay = const Duration(seconds: 30),
      );
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.store.failInsertWhere = (_) => true;
      h.service.queued.add(note('1', title: 'later'));
      await h.provider.testInitialize();
      await settle(h.provider);
      h.store.failInsertWhere = null;
      await until(() => h.service.native.isEmpty);
      expect(h.service.native, isEmpty);
      expect(h.provider.notifications.map((n) => n.title), ['later']);
    });
  });

  group('shade removal follows the keep decision', () {
    AppNotification keyed(String id, {String title = 'hello'}) =>
        note(id, title: title).copyWith(key: 'k$id');

    test('a kept post is removed from the shade after it was stored', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      Set<String>? storedAtRemoval;
      h.service.onSavedRemoval =
          () => storedAtRemoval = h.store.active.keys.toSet();
      h.service.controller.add(keyed('1'));
      await settle(h.provider);
      expect(h.service.savedTrayRemovals, ['k1']);
      expect(storedAtRemoval, {'com.a|1'});
      expect(h.provider.notifications, hasLength(1));
    });

    test(
      'a post a rule ignores stays in the shade and is not stored',
      () async {
        final h = Harness();
        addTearDown(h.provider.dispose);
        await h.provider.addRule(
          rule({
            'action': 'ignore',
            'anyWords': ['spam'],
          }),
        );
        await h.provider.testInitialize();
        h.service.controller.add(keyed('1', title: 'spam'));
        await settle(h.provider);
        expect(h.service.savedTrayRemovals, isEmpty);
        expect(h.provider.notifications, isEmpty);
        expect(h.store.active, isEmpty);
      },
    );

    test('an update that a rule now ignores is not removed', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.addRule(
        rule({
          'action': 'ignore',
          'anyWords': ['spam'],
        }),
      );
      await h.provider.testInitialize();
      h.service.controller.add(keyed('1', title: 'fine'));
      h.service.controller.add(keyed('1', title: 'spam now'));
      await settle(h.provider);
      // Only the first, kept, version was taken out of the shade.
      expect(h.service.savedTrayRemovals, ['k1']);
      expect(h.store.active, isEmpty);
    });

    test('a snoozed post is stored, so it leaves the shade', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.addRule(
        rule({
          'action': 'snooze',
          'snoozeMinutes': 60,
          'anyWords': ['later'],
        }),
      );
      await h.provider.testInitialize();
      h.service.controller.add(keyed('1', title: 'later'));
      await settle(h.provider);
      expect(h.service.savedTrayRemovals, ['k1']);
      expect(h.store.active, hasLength(1));
    });

    test('with the setting off nothing is removed', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.service.removeFromShade = false;
      await h.provider.testInitialize();
      h.service.controller.add(keyed('1'));
      await settle(h.provider);
      expect(h.service.savedTrayRemovals, isEmpty);
      expect(h.provider.notifications, hasLength(1));
    });

    test('a post without a tray key asks for no removal', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      h.service.controller.add(note('1'));
      await settle(h.provider);
      expect(h.service.savedTrayRemovals, isEmpty);
      expect(h.provider.notifications, hasLength(1));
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
      await settle(h.provider);
      expect(notified, 0);
      expect(h.service.calls, isNot(contains('startListening')));
      // Events after dispose are ignored without errors.
      h.service.controller.add(note('1'));
      await settle(h.provider);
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

  group('test notification', () {
    // The app's own packages are always in the excluded apps.
    const own = 'in.appkari.notihub';

    test('is saved and still listed after a reload', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.service.excludedApps = {own, 'com.blocked'};
      await h.provider.testInitialize();
      h.service.controller.add(note('t', pkg: own, title: 'Test Notification'));
      await settle(h.provider);
      expect(h.provider.notifications.map((n) => n.packageName), [own]);
      expect(h.store.active, hasLength(1));

      await h.provider.loadNotifications();
      expect(h.provider.notifications.map((n) => n.packageName), [own]);
    });

    test('an excluded app\'s stored rows are still hidden on reload', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.service.excludedApps = {own, 'com.blocked'};
      await h.provider.testInitialize();
      await h.provider.debugIngest(note('1', pkg: 'com.blocked'));
      await h.provider.loadNotifications();
      expect(h.provider.notifications, isEmpty);
    });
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
      await settle(h.provider);
      var prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('rule_snoozed_until_v1'), contains('com.a|1'));

      await h.provider.removeNotification('1', packageName: 'com.a');
      await settle(h.provider);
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
      final both = await d.getAllNotifications();
      expect(both, hasLength(2));
      await d.deleteNotificationRow(
        both.firstWhere((n) => n.packageName == 'com.a').rowId,
      );
      final left = await d.getAllNotifications();
      expect(left.single.packageName, 'com.b');
    }, skip: sqliteSkip);

    test('one app can have two active rows under one id', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      db.NotificationsCompanion msg(
        String title, {
        Value<int> rowId = const Value.absent(),
      }) => db.NotificationsCompanion.insert(
        id: '7',
        packageName: 'com.a',
        appName: 'a',
        title: title,
        body: 'b $title',
        timestamp: DateTime(2026, 1, 1, 10),
      ).copyWith(rowId: rowId);
      await d.insertNotification(msg('A'));
      await d.insertNotification(msg('B'));
      final rows = await d.getAllNotifications();
      expect(rows.map((n) => n.title), unorderedEquals(['A', 'B']));
      expect(rows.map((n) => n.rowId).toSet(), hasLength(2));

      // A row id rewrites that row only; a delete removes that row only.
      final a = rows.firstWhere((n) => n.title == 'A');
      await d.insertNotification(msg('A2', rowId: Value(a.rowId)));
      expect(
        (await d.getAllNotifications()).map((n) => n.title),
        unorderedEquals(['A2', 'B']),
      );
      await d.deleteNotificationRow(a.rowId);
      expect((await d.getAllNotifications()).single.title, 'B');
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
            title: 't $pkg',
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

    test('history keeps every message an app posts under one id', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      db.NotificationHistoryCompanion hist(String title, int minute) =>
          db.NotificationHistoryCompanion.insert(
            id: '7',
            packageName: 'com.a',
            appName: 'a',
            title: title,
            body: 'b $title',
            timestamp: DateTime(2026, 1, 1, 10, minute),
          );
      await d.insertHistory(hist('first', 0));
      await d.insertHistory(hist('second', 5));
      // The same message archived twice is one row, not two.
      await d.insertHistory(hist('second', 5));
      final rows = await d.getAllHistory();
      expect(rows.map((r) => r.title), unorderedEquals(['first', 'second']));
      expect(rows.map((r) => r.rowId).toSet(), hasLength(2));
    }, skip: sqliteSkip);

    test('a saved flag, a restore and a delete act on one message', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      final store = DriftNotificationStore(d);
      MessageKey keyOf(String title, int minute) => MessageKey(
        packageName: 'com.a',
        id: '7',
        title: title,
        body: 'b $title',
        timestamp: DateTime(2026, 1, 1, 10, minute),
      );
      for (final (t, m) in [('first', 0), ('second', 5), ('third', 9)]) {
        await d.insertHistory(
          db.NotificationHistoryCompanion.insert(
            id: '7',
            packageName: 'com.a',
            appName: 'a',
            title: t,
            body: 'b $t',
            timestamp: DateTime(2026, 1, 1, 10, m),
          ),
        );
      }
      await d.insertNotification(
        db.NotificationsCompanion.insert(
          id: '7',
          packageName: 'com.a',
          appName: 'a',
          title: 'live',
          body: 'b live',
          timestamp: DateTime(2026, 1, 1, 11),
        ),
      );

      await store.setMessageSaved(keyOf('second', 5), true);
      Future<Map<String, bool>> saved() async => {
        for (final h in await d.getAllHistory()) h.title: h.saved,
        for (final n in await d.getAllNotifications()) n.title: n.saved,
      };
      expect(await saved(), {
        'first': false,
        'second': true,
        'third': false,
        'live': false,
      });
      await store.setMessageSaved(keyOf('live', 60), true);
      expect((await saved())['live'], isTrue);
      expect((await saved())['first'], isFalse);

      await store.deleteHistoryMessage(keyOf('first', 0));
      expect(
        (await d.getAllHistory()).map((h) => h.title),
        unorderedEquals(['second', 'third']),
      );

      await d.restoreFromHistory([
        db.NotificationsCompanion.insert(
          id: '7',
          packageName: 'com.a',
          appName: 'a',
          title: 'third',
          body: 'b third',
          timestamp: DateTime(2026, 1, 1, 10, 9),
        ),
      ]);
      expect((await d.getAllHistory()).map((h) => h.title), ['second']);
    }, skip: sqliteSkip);

    // The layout of each earlier schema version, as the app created it.
    List<String> columnsFor(int v) => [
      'id TEXT NOT NULL',
      'package_name TEXT NOT NULL',
      'app_name TEXT NOT NULL',
      'title TEXT NOT NULL',
      'body TEXT NOT NULL',
      'timestamp INTEGER NOT NULL',
      'icon_data TEXT NULL',
      'is_removed INTEGER NOT NULL DEFAULT 0',
      if (v >= 2) 'key TEXT NULL',
      if (v >= 3) 'has_content_intent INTEGER NOT NULL DEFAULT 0',
      if (v >= 4) 'channel_id TEXT NULL',
      if (v >= 4) 'channel_name TEXT NULL',
    ];

    /// Tables and indexes of a database, as the file stores them.
    Future<List<String>> layoutOf(db.AppDatabase d) async {
      final rows =
          await d
              .customSelect(
                "SELECT type, name, sql FROM sqlite_master "
                "WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name",
              )
              .get();
      return [
        for (final r in rows)
          '${r.read<String>('type')} ${r.read<String>('name')}: '
              '${(r.read<String?>('sql') ?? '').replaceAll(RegExp(r'\s+'), ' ')}',
      ];
    }

    Future<List<String>> tablesOf(db.AppDatabase d) async => [
      for (final r
          in await d
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type = 'table'",
              )
              .get())
        r.read<String>('name'),
    ];

    Future<List<String>> pkOf(db.AppDatabase d, String table) async => [
      for (final r in await d.customSelect('PRAGMA table_info($table)').get())
        if (r.read<int>('pk') > 0) r.read<String>('name'),
    ];

    for (final from in [1, 2, 3, 4, 5, 6, 7, 8]) {
      test(
        'upgrade from schema $from drops the stored notifications and the app can write',
        () async {
          final cols = columnsFor(from);
          final posted = DateTime(2025, 6, 1).millisecondsSinceEpoch ~/ 1000;
          final extra = [if (from >= 7) 'saved INTEGER NOT NULL DEFAULT 0'];
          final histExtra = [
            if (from >= 6) 'archived_at INTEGER NULL',
            ...extra,
          ];
          final notificationsSql =
              'CREATE TABLE notifications (${[...cols, ...extra, if (from >= 6) 'PRIMARY KEY (package_name, id)' else 'PRIMARY KEY (id)'].join(', ')})';
          final historySql =
              from >= 8
                  ? 'CREATE TABLE notification_history '
                      '(row_id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, ${[...cols, ...histExtra].join(', ')})'
                  : 'CREATE TABLE notification_history '
                      '(${[...cols, ...histExtra, if (from >= 6) 'PRIMARY KEY (package_name, id)' else 'PRIMARY KEY (id)'].join(', ')})';
          final d = db.AppDatabase(
            executor: NativeDatabase.memory(
              setup: (raw) {
                raw.execute(notificationsSql);
                raw.execute(historySql);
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
                if (from >= 6) {
                  raw.execute(
                    'CREATE INDEX idx_history_archived_at ON notification_history (archived_at DESC)',
                  );
                }
                if (from >= 8) {
                  raw.execute(
                    'CREATE INDEX idx_history_package_id ON notification_history (package_name, id)',
                  );
                }
                raw.execute(
                  "INSERT INTO notifications (id, package_name, app_name, title, body, timestamp) "
                  "VALUES ('1', 'com.a', 'A', 'first', 'b1', $posted), "
                  "('2', 'com.b', 'B', 'other app', 'b2', $posted)",
                );
                raw.execute(
                  "INSERT INTO notification_history (id, package_name, app_name, title, body, timestamp) "
                  "VALUES ('9', 'com.a', 'A', 'hist a', 'hb', $posted), "
                  "('10', 'com.b', 'B', 'hist b', 'hb', $posted)",
                );
                raw.execute('PRAGMA user_version = $from');
              },
            ),
          );
          addTearDown(d.close);

          // The old rows are gone, in both tables.
          expect(await d.getAllNotifications(), isEmpty);
          expect(await d.getAllHistory(), isEmpty);

          // The file has the version 10 layout: one messages table keyed by
          // row id, icons in their own table, the old tables gone.
          expect(await pkOf(d, 'messages'), ['row_id']);
          expect(await pkOf(d, 'app_icons'), ['package']);
          expect(await tablesOf(d), isNot(contains('notifications')));
          expect(await tablesOf(d), isNot(contains('notification_history')));
          final version =
              await d.customSelect('PRAGMA user_version').getSingle();
          expect(version.data.values.single, 10);

          // It is the same file layout as a new install.
          final fresh = db.AppDatabase(executor: NativeDatabase.memory());
          addTearDown(fresh.close);
          await fresh.getAllNotifications();
          expect(await layoutOf(d), await layoutOf(fresh));

          // The app can write afterwards, including two messages that share a
          // package and id in both tables.
          for (final t in ['one', 'two']) {
            await d.insertNotification(
              db.NotificationsCompanion.insert(
                id: '1',
                packageName: 'com.a',
                appName: 'A',
                title: t,
                body: t,
                timestamp: DateTime(2026),
              ),
            );
            await d.insertHistory(
              db.NotificationHistoryCompanion.insert(
                id: '9',
                packageName: 'com.a',
                appName: 'A',
                title: t,
                body: t,
                timestamp: DateTime(2026),
              ),
            );
          }
          expect(
            (await d.getAllNotifications()).map((n) => n.title),
            unorderedEquals(['one', 'two']),
          );
          expect(await d.getAllHistory(), hasLength(2));
        },
        skip: sqliteSkip,
      );
    }

    test('a populated schema 8 file keeps its non-notification data', () async {
      // Only the two notification tables are rebuilt; anything else in the
      // file is left alone.
      final d = db.AppDatabase(
        executor: NativeDatabase.memory(
          setup: (raw) {
            raw.execute(
              'CREATE TABLE notifications (id TEXT NOT NULL, package_name TEXT NOT NULL, '
              'app_name TEXT NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL, '
              'timestamp INTEGER NOT NULL, icon_data TEXT NULL, '
              'is_removed INTEGER NOT NULL DEFAULT 0, key TEXT NULL, '
              'has_content_intent INTEGER NOT NULL DEFAULT 0, channel_id TEXT NULL, '
              'channel_name TEXT NULL, saved INTEGER NOT NULL DEFAULT 0, '
              'PRIMARY KEY (package_name, id))',
            );
            raw.execute(
              'CREATE TABLE notification_history (row_id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
              'id TEXT NOT NULL, package_name TEXT NOT NULL, app_name TEXT NOT NULL, '
              'title TEXT NOT NULL, body TEXT NOT NULL, timestamp INTEGER NOT NULL, '
              'icon_data TEXT NULL, is_removed INTEGER NOT NULL DEFAULT 0, key TEXT NULL, '
              'has_content_intent INTEGER NOT NULL DEFAULT 0, channel_id TEXT NULL, '
              'channel_name TEXT NULL, archived_at INTEGER NULL, '
              'saved INTEGER NOT NULL DEFAULT 0)',
            );
            raw.execute('CREATE TABLE side_data (v TEXT NOT NULL)');
            raw.execute("INSERT INTO side_data VALUES ('kept')");
            raw.execute(
              "INSERT INTO notifications (id, package_name, app_name, title, body, timestamp) "
              "VALUES ('1', 'com.a', 'A', 't', 'b', 1)",
            );
            raw.execute('PRAGMA user_version = 8');
          },
        ),
      );
      addTearDown(d.close);
      expect(await d.getAllNotifications(), isEmpty);
      final side = await d.customSelect('SELECT v FROM side_data').getSingle();
      expect(side.read<String>('v'), 'kept');
    }, skip: sqliteSkip);

    test('a fresh install has the version 10 layout', () async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      await d.getAllHistory();
      expect(await pkOf(d, 'messages'), ['row_id']);
      expect(await pkOf(d, 'app_icons'), ['package']);
      expect(await tablesOf(d), isNot(contains('notifications')));
      expect(await tablesOf(d), isNot(contains('notification_history')));
      final indexes =
          await d
              .customSelect(
                "SELECT name, sql FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'",
              )
              .get();
      expect(
        indexes.map((r) => r.read<String>('name')),
        unorderedEquals([
          'idx_messages_state_timestamp',
          'idx_messages_state_archived_at',
          'idx_messages_package_id',
        ]),
      );
      // The lookup by package and id is an index, not a unique key.
      for (final r in indexes) {
        expect(r.read<String>('sql'), isNot(contains('UNIQUE')));
      }
      final version = await d.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, 10);
    }, skip: sqliteSkip);
  });

  group('archiving does not reload the whole history', () {
    test('100 source-app removals read history at most once', () async {
      final store = CountingStore();
      final h = Harness(store: store);
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      final readsAfterStart = store.historyReads;
      expect(readsAfterStart, lessThanOrEqualTo(1));
      for (var i = 0; i < 100; i++) {
        h.service.controller.add(note('$i'));
        h.service.controller.add(note('$i', isRemoved: true));
      }
      await settle(h.provider);
      expect(store.history, hasLength(100));
      expect(store.historyReads, lessThanOrEqualTo(1));
      expect(store.prunes, lessThanOrEqualTo(1));
      final shown = h.provider.notificationHistory;
      expect(shown, hasLength(100));
      // Newest archived first.
      expect(shown.first.id, '99');
      expect(shown.last.id, '0');
    });

    test('archiving the same message twice shows it once, on top', () async {
      final store = CountingStore();
      final h = Harness(store: store);
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      await h.provider.addToHistory(note('1'));
      await h.provider.addToHistory(note('2'));
      await h.provider.addToHistory(note('1'));
      expect(h.provider.notificationHistory.map((n) => n.id), ['1', '2']);
      expect(store.history, hasLength(2));
    });

    test('a bookmark survives archiving the message again', () async {
      final h = Harness(store: CountingStore());
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      await h.provider.addToHistory(note('1').copyWith(saved: true));
      await h.provider.addToHistory(note('1'));
      expect(h.provider.notificationHistory.single.saved, isTrue);
    });

    test('clearing many rows reads history at most once', () async {
      final store = CountingStore();
      final h = Harness(store: store);
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      for (var i = 0; i < 20; i++) {
        h.service.controller.add(note('$i'));
      }
      await settle(h.provider);
      final before = store.historyReads;
      await h.provider.clearAllNotifications();
      expect(store.historyReads, before);
      expect(h.provider.notificationHistory, hasLength(20));
    });

    test('an archive after an hour reads and prunes once more', () async {
      final store = CountingStore();
      final h = Harness(store: store);
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      await h.provider.addToHistory(note('1'));
      final reads = store.historyReads;
      h.provider.debugLastHistoryLoadAt = DateTime.now().subtract(
        const Duration(minutes: 61),
      );
      await h.provider.addToHistory(note('2'));
      expect(store.historyReads, reads + 1);
      // The hour starts over.
      await h.provider.addToHistory(note('3'));
      expect(store.historyReads, reads + 1);
      expect(h.provider.notificationHistory, hasLength(3));
    });

    test('a retention change is applied by the next archive', () async {
      final store = CountingStore();
      final h = Harness(store: store);
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      await h.provider.addToHistory(note('1'));
      final prunes = store.prunes;
      await h.provider.setHistoryRetention('com.example', 1);
      await h.provider.addToHistory(note('2'));
      expect(store.prunes, prunes + 1);
    });

    test('an explicit reload still reads, and prunes only when due', () async {
      final store = CountingStore();
      final h = Harness(store: store);
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      final reads = store.historyReads;
      final prunes = store.prunes;
      await h.provider.loadHistory();
      expect(store.historyReads, reads + 1);
      expect(store.prunes, prunes, reason: 'pruned less than an hour ago');
      SharedPreferences.setMockInitialValues({'historyDays': 1});
      await h.provider.loadHistory();
      expect(store.prunes, prunes + 1, reason: 'retention changed');
    });
  });
}

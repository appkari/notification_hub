import 'dart:async';
import 'dart:convert';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart'
    show Notification, legacyHeldKey, legacySnoozedKey;
import 'package:notihub/models/notification_model.dart' show AppNotification;
import 'package:notihub/services/deadline_ledger.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A store with deadline columns that records every write.
class _ColumnStore implements NotificationStore, DeadlineStore {
  final snoozeWrites = <Map<int, int?>>[];
  final holdWrites = <Map<int, int?>>[];

  /// When set, the next write waits for it.
  Completer<void>? gate;
  Object? failWith;

  Future<void> _write(List<Map<int, int?>> into, Map<int, int?> changes) async {
    into.add(Map.of(changes));
    final g = gate;
    if (g != null) {
      gate = null;
      await g.future;
    }
    final err = failWith;
    if (err != null) throw err;
  }

  @override
  Future<void> setSnoozes(Map<int, int?> changes) =>
      _write(snoozeWrites, changes);

  @override
  Future<void> setHolds(Map<int, int?> changes) => _write(holdWrites, changes);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// A store without deadline columns (the schema 9 way).
class _PlainStore implements NotificationStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

AppNotification _n(String id, {int? rowId, String pkg = 'com.a', int ts = 0}) =>
    AppNotification(
      id: id,
      packageName: pkg,
      appName: pkg,
      title: 't$id',
      body: 'b',
      timestamp: DateTime.fromMillisecondsSinceEpoch(ts),
      rowId: rowId,
    );

String _keyOf(AppNotification n) =>
    n.rowId == null
        ? '${n.packageName}|${n.id}'
        : '${n.packageName}|${n.id}#${n.rowId}';

Notification _row(int rowId, {int? snoozed, int? held, String id = 'x'}) =>
    Notification(
      rowId: rowId,
      id: id,
      packageName: 'com.a',
      appName: 'A',
      title: 't',
      body: 'b',
      timestamp: DateTime.fromMillisecondsSinceEpoch(0),
      isRemoved: false,
      hasContentIntent: false,
      saved: false,
      snoozedUntil: snoozed,
      heldUntil: held,
    );

class _Rig {
  _Rig(this.store, {bool hasWindow = true}) : window = hasWindow {
    ledger = DeadlineLedger(
      store: store,
      clock: () => DateTime.fromMillisecondsSinceEpoch(holdNow),
      wallClock: () => DateTime.fromMillisecondsSinceEpoch(wallNow),
      notifications: () => notifications,
      keyOf: _keyOf,
      quietHasWindow: () => window,
      isDisposed: () => disposed,
      track: (task) {
        tracked++;
        return task();
      },
      onExpired: () => expired++,
    );
  }

  final NotificationStore store;
  late final DeadlineLedger ledger;
  final notifications = <AppNotification>[];
  int holdNow = 1000;
  int wallNow = 1000;
  bool window;
  bool disposed = false;
  int tracked = 0;
  int expired = 0;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('visibility and digest', () {
    test('a snoozed or held row is left out of visible', () {
      final r = _Rig(_ColumnStore());
      final a = _n('1', rowId: 1);
      final b = _n('2', rowId: 2);
      final c = _n('3', rowId: 3);
      r.notifications.addAll([a, b, c]);
      expect(r.ledger.visible(), same(r.notifications));
      r.ledger.setSnooze('com.a|1#1', 5000);
      r.ledger.setHold('com.a|2#2', 6000);
      expect(r.ledger.visible(), [c]);
      r.ledger.dispose();
    });

    test('holds use the hold clock, snoozes the wall clock', () {
      final r = _Rig(_ColumnStore());
      r.notifications.addAll([_n('1', rowId: 1), _n('2', rowId: 2)]);
      r.ledger.setSnooze('com.a|1#1', 5000);
      r.ledger.setHold('com.a|2#2', 5000);
      r.holdNow = 5000; // the hold is over, the snooze (wall clock) is not
      expect(r.ledger.visible().map((n) => n.id), ['2']);
      r.holdNow = 1000;
      r.wallNow = 5000; // the snooze is over, the hold is not
      expect(r.ledger.visible().map((n) => n.id), ['1']);
      r.ledger.dispose();
    });

    test('held list: newest first, no removed, no snoozed, digest release', () {
      final r = _Rig(_ColumnStore());
      final old = _n('1', rowId: 1, ts: 10);
      final fresh = _n('2', rowId: 2, ts: 20);
      final gone = AppNotification(
        id: '3',
        packageName: 'com.a',
        appName: 'a',
        title: 't',
        body: 'b',
        timestamp: DateTime.fromMillisecondsSinceEpoch(30),
        isRemoved: true,
        rowId: 3,
      );
      final snoozed = _n('4', rowId: 4, ts: 40);
      r.notifications.addAll([old, fresh, gone, snoozed]);
      expect(r.ledger.heldNotifications(), isEmpty);
      expect(r.ledger.digestReleaseAt, isNull);
      r.ledger.setHold('com.a|1#1', 9000);
      r.ledger.setHold('com.a|2#2', 8000);
      r.ledger.setHold('com.a|3#3', 7000);
      r.ledger.setHold('com.a|4#4', 7500);
      r.ledger.setSnooze('com.a|4#4', 3000);
      expect(r.ledger.heldNotifications().map((n) => n.id), ['2', '1']);
      expect(
        r.ledger.digestReleaseAt,
        DateTime.fromMillisecondsSinceEpoch(8000),
      );
      expect(r.ledger.digestSummary.count, 2);
      expect(r.ledger.heldKeys, {
        'com.a|1#1',
        'com.a|2#2',
        'com.a|3#3',
        'com.a|4#4',
      });
      r.ledger.dispose();
    });
  });

  group('expiry', () {
    test('a hold ends on its timer, is saved and tells the owner', () {
      fakeAsync((async) {
        final store = _ColumnStore();
        final r = _Rig(store);
        r.ledger.setHold('com.a|1#1', 1500);
        async.flushMicrotasks();
        expect(store.holdWrites, [
          {1: 1500},
        ]);
        expect(r.expired, 0, reason: 'setHold does not notify');
        r.holdNow = 1600;
        async.elapse(const Duration(milliseconds: 549));
        expect(r.ledger.holdDeadline('com.a|1#1'), 1500);
        async.elapse(const Duration(milliseconds: 1));
        async.flushMicrotasks();
        expect(r.ledger.holdDeadline('com.a|1#1'), isNull);
        expect(r.expired, 1);
        expect(store.holdWrites.last, {1: null});
      });
    });

    test('a snooze ends on its timer, is saved and tells the owner', () {
      fakeAsync((async) {
        final store = _ColumnStore();
        final r = _Rig(store);
        r.ledger.setSnooze('com.a|1#1', 1200);
        async.flushMicrotasks();
        expect(store.snoozeWrites, [
          {1: 1200},
        ]);
        r.wallNow = 1300;
        async.elapse(const Duration(milliseconds: 250));
        async.flushMicrotasks();
        expect(r.ledger.snoozeDeadline('com.a|1#1'), isNull);
        expect(r.expired, 1);
        expect(store.snoozeWrites.last, {1: null});
      });
    });

    test('the timer is armed for the earliest of several', () {
      fakeAsync((async) {
        final r = _Rig(_ColumnStore());
        r.ledger.setHold('com.a|1#1', 3000);
        r.ledger.setHold('com.a|2#2', 1100);
        r.holdNow = 1100;
        async.elapse(const Duration(milliseconds: 149));
        expect(r.ledger.holdDeadline('com.a|2#2'), 1100);
        async.elapse(const Duration(milliseconds: 1));
        expect(r.ledger.holdDeadline('com.a|2#2'), isNull);
        expect(r.ledger.holdDeadline('com.a|1#1'), 3000);
        expect(r.expired, 1);
        r.ledger.dispose();
      });
    });

    test('expireHeld(notify: false) saves but stays quiet', () {
      final r = _Rig(_ColumnStore());
      r.ledger.setHold('com.a|1#1', 1500);
      r.holdNow = 2000;
      r.ledger.expireHeld(notify: false);
      expect(r.ledger.holdDeadline('com.a|1#1'), isNull);
      expect(r.expired, 0);
    });

    test('a disposed owner gets no expiry and no timer', () {
      fakeAsync((async) {
        final r = _Rig(_ColumnStore());
        r.ledger.setSnooze('com.a|1#1', 1100);
        r.ledger.setHold('com.a|2#2', 1100);
        r.disposed = true;
        r.holdNow = r.wallNow = 2000;
        r.ledger.expireHeld();
        r.ledger.expireSnoozed();
        async.elapse(const Duration(seconds: 5));
        expect(r.expired, 0);
        expect(r.ledger.holdDeadline('com.a|2#2'), 1100);
      });
    });

    test('dispose cancels the timers', () {
      fakeAsync((async) {
        final r = _Rig(_ColumnStore());
        r.ledger.setSnooze('com.a|1#1', 1100);
        r.ledger.setHold('com.a|2#2', 1100);
        r.ledger.dispose();
        r.holdNow = r.wallNow = 2000;
        async.elapse(const Duration(seconds: 5));
        expect(r.expired, 0);
        expect(async.nonPeriodicTimerCount, 0);
      });
    });

    test('arming again cancels the earlier timer of the same map', () {
      fakeAsync((async) {
        final r = _Rig(_ColumnStore());
        r.ledger.setHold('com.a|1#1', 1500);
        r.ledger.setHold('com.a|2#2', 3000);
        expect(async.nonPeriodicTimerCount, 1, reason: 'one hold timer');
        r.ledger.setSnooze('com.a|3#3', 1500);
        r.ledger.setSnooze('com.a|4#4', 3000);
        expect(async.nonPeriodicTimerCount, 2, reason: 'one per map');
        r.holdNow = r.wallNow = 4000;
        async.elapse(const Duration(seconds: 5));
        async.flushMicrotasks();
        expect(r.ledger.heldKeys, isEmpty);
        expect(r.expired, 2, reason: 'one expiry per map');
        expect(async.nonPeriodicTimerCount, 0);
      });
    });
  });

  group('editing', () {
    test('removeSnooze says whether there was one and saves only then', () {
      fakeAsync((async) {
        final store = _ColumnStore();
        final r = _Rig(store);
        expect(r.ledger.removeSnooze('com.a|1#1'), isFalse);
        async.flushMicrotasks();
        expect(r.tracked, 0);
        r.ledger.setSnooze('com.a|1#1', 5000);
        async.flushMicrotasks();
        expect(r.ledger.removeSnooze('com.a|1#1'), isTrue);
        async.flushMicrotasks();
        expect(store.snoozeWrites, [
          {1: 5000},
          {1: null},
        ]);
        r.ledger.dispose();
      });
    });

    test('removeHold saves only when there was a hold', () {
      final r = _Rig(_ColumnStore());
      r.ledger.removeHold('com.a|1#1');
      expect(r.tracked, 0);
      r.ledger.setHold('com.a|1#1', 5000);
      final after = r.tracked;
      r.ledger.removeHold('com.a|1#1');
      expect(r.tracked, after + 1);
      r.ledger.dispose();
    });

    test('moveKey keeps the snooze deadline and drops the hold', () {
      final r = _Rig(_ColumnStore());
      r.ledger.setSnooze('com.a|1#1', 5000);
      r.ledger.setHold('com.a|1#1', 6000);
      r.ledger.moveKey('com.a|1#1', 'com.a|2#1');
      expect(r.ledger.snoozeDeadline('com.a|1#1'), isNull);
      expect(r.ledger.snoozeDeadline('com.a|2#1'), 5000);
      expect(r.ledger.holdDeadline('com.a|1#1'), isNull);
      expect(r.ledger.holdDeadline('com.a|2#1'), isNull);
      r.ledger.dispose();
    });

    test('dropKeys saves once per map, and only the maps that changed', () {
      final r = _Rig(_ColumnStore());
      r.ledger.setSnooze('com.a|1#1', 5000);
      r.ledger.setSnooze('com.a|2#2', 5000);
      r.ledger.setHold('com.a|2#2', 5000);
      final before = r.tracked;
      r.ledger.dropKeys(['com.a|1#1', 'com.a|2#2', 'com.a|9#9']);
      expect(r.tracked, before + 2);
      final mid = r.tracked;
      r.ledger.dropKeys(['com.a|9#9']);
      expect(r.tracked, mid);
      r.ledger.dispose();
    });

    test('removeHeldWhere reports a change and does not save', () {
      final r = _Rig(_ColumnStore());
      r.ledger.setHold('com.a|1#1', 5000);
      r.ledger.setHold('com.b|2#2', 5000);
      final before = r.tracked;
      expect(r.ledger.removeHeldWhere((k) => k.startsWith('com.z')), isFalse);
      expect(r.ledger.removeHeldWhere((k) => k.startsWith('com.a|')), isTrue);
      expect(r.ledger.heldKeys, {'com.b|2#2'});
      expect(r.tracked, before);
      r.ledger.dispose();
    });
  });

  group('persistence to row columns', () {
    test('only keys naming a row are written, by row id', () async {
      final store = _ColumnStore();
      final r = _Rig(store);
      r.ledger.setSnooze('com.a|1', 5000); // no row id: memory only
      r.ledger.setSnooze('com.a|2#42', 6000);
      await r.ledger.saveSnoozed();
      expect(store.snoozeWrites, [
        {42: 6000},
      ]);
      r.ledger.dispose();
    });

    test('writes run one at a time and the latest state wins', () async {
      final store = _ColumnStore();
      final r = _Rig(store);
      store.gate = Completer<void>();
      final gate = store.gate!;
      r.ledger.setHold('com.a|1#1', 7000);
      await pumpEventQueue();
      expect(store.holdWrites, [
        {1: 7000},
      ]);
      // Both saves queue behind the first write, which is still running.
      r.ledger.setHold('com.a|2#2', 8000);
      r.ledger.removeHold('com.a|1#1');
      await pumpEventQueue();
      expect(store.holdWrites, hasLength(1), reason: 'the others wait');
      gate.complete();
      await pumpEventQueue();
      // The next write reads the map when it starts; the one after finds
      // nothing left to write.
      expect(store.holdWrites, [
        {1: 7000},
        {2: 8000, 1: null},
      ]);
      r.ledger.dispose();
    });

    test('a write waits for the one before it', () async {
      final store = _ColumnStore();
      final r = _Rig(store);
      r.ledger.setHold('com.a|1#1', 7000);
      await pumpEventQueue();
      store.gate = Completer<void>();
      final gate = store.gate!;
      r.ledger.setHold('com.a|2#2', 8000);
      await pumpEventQueue();
      r.ledger.setHold('com.a|3#3', 9000);
      await pumpEventQueue();
      expect(store.holdWrites, hasLength(2), reason: 'third write is parked');
      gate.complete();
      await pumpEventQueue();
      expect(store.holdWrites[1], {2: 8000});
      expect(store.holdWrites[2], {3: 9000}, reason: 'only what changed');
      r.ledger.dispose();
    });

    test('nothing changed, nothing written', () async {
      final store = _ColumnStore();
      final r = _Rig(store);
      r.ledger.setHold('com.a|1#1', 7000);
      await pumpEventQueue();
      await r.ledger.saveHeld();
      await r.ledger.saveHeld();
      expect(store.holdWrites, hasLength(1));
      r.ledger.dispose();
    });

    test('a failed write is retried with the same changes next time', () async {
      final store = _ColumnStore()..failWith = StateError('disk');
      final r = _Rig(store);
      r.ledger.setHold('com.a|1#1', 7000);
      await pumpEventQueue();
      expect(store.holdWrites, hasLength(1));
      store.failWith = null;
      await r.ledger.saveHeld();
      expect(store.holdWrites, hasLength(2));
      expect(store.holdWrites.last, {1: 7000});
      await r.ledger.saveHeld();
      expect(store.holdWrites, hasLength(2), reason: 'now it is written');
      r.ledger.dispose();
    });

    test('saves go through the owner track hook', () async {
      final r = _Rig(_ColumnStore());
      await r.ledger.saveHeld();
      await r.ledger.saveSnoozed();
      expect(r.tracked, 2);
    });
  });

  group('adopt from the store', () {
    test(
      'takes deadlines of rows; memory wins; nothing is rewritten',
      () async {
        fakeAsync((async) {
          final store = _ColumnStore();
          final r = _Rig(store);
          r.ledger.setSnooze('com.a|x#1', 9000); // in memory already
          async.flushMicrotasks();
          store.snoozeWrites.clear();
          r.ledger.adopt([
            _row(1, snoozed: 4000),
            _row(2, snoozed: 5000),
            _row(3, held: 6000),
            _row(4),
          ]);
          expect(r.ledger.snoozeDeadline('com.a|x#1'), 9000);
          expect(r.ledger.snoozeDeadline('com.a|x#2'), 5000);
          expect(r.ledger.holdDeadline('com.a|x#3'), 6000);
          expect(r.ledger.holdDeadline('com.a|x#4'), isNull);
          r.ledger.saveSnoozed();
          r.ledger.saveHeld();
          async.flushMicrotasks();
          // #2 is known to be written already; #1 differs (memory won) so only
          // it is sent.
          expect(store.snoozeWrites, [
            {1: 9000},
          ]);
          expect(store.holdWrites, isEmpty);
          r.ledger.dispose();
        });
      },
    );

    test('finished deadlines are dropped on adopt and arm the timer', () {
      fakeAsync((async) {
        final store = _ColumnStore();
        final r = _Rig(store);
        r.ledger.adopt([
          _row(1, snoozed: 500),
          _row(2, snoozed: 1200),
          _row(3, held: 400),
          _row(4, held: 1300),
        ]);
        async.flushMicrotasks();
        expect(r.ledger.snoozeDeadline('com.a|x#1'), isNull);
        expect(r.ledger.holdDeadline('com.a|x#3'), isNull);
        expect(r.ledger.snoozeDeadline('com.a|x#2'), 1200);
        expect(r.ledger.holdDeadline('com.a|x#4'), 1300);
        expect(store.snoozeWrites.single, {1: null});
        expect(store.holdWrites.single, {3: null});
        expect(async.nonPeriodicTimerCount, 2);
        r.ledger.dispose();
      });
    });

    test('holds are dropped (and saved) when no window can exist', () {
      fakeAsync((async) {
        final store = _ColumnStore();
        final r = _Rig(store, hasWindow: false);
        r.ledger.adopt([_row(1, held: 9000), _row(2, snoozed: 9000)]);
        async.flushMicrotasks();
        expect(r.ledger.heldKeys, isEmpty);
        expect(r.ledger.snoozeDeadline('com.a|x#2'), 9000);
        expect(store.holdWrites, [
          {1: null},
        ]);
        r.ledger.dispose();
      });
    });

    test('a store without deadline columns adopts nothing', () {
      final r = _Rig(_PlainStore());
      r.ledger.adopt([_row(1, snoozed: 9000, held: 9000)]);
      expect(r.ledger.heldKeys, isEmpty);
      expect(r.ledger.snoozeDeadline('com.a|x#1'), isNull);
    });

    test('legacy keys are removed once, and only with columns', () async {
      SharedPreferences.setMockInitialValues({
        legacySnoozedKey: '{}',
        legacyHeldKey: '{}',
        'other': 'kept',
      });
      final plain = _Rig(_PlainStore());
      await plain.ledger.removeLegacyKeys();
      var prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(legacyHeldKey), isTrue);

      final r = _Rig(_ColumnStore());
      await r.ledger.removeLegacyKeys();
      prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(legacyHeldKey), isFalse);
      expect(prefs.containsKey(legacySnoozedKey), isFalse);
      expect(prefs.getString('other'), 'kept');
      await prefs.setString(legacyHeldKey, '{}');
      await r.ledger.removeLegacyKeys();
      expect(prefs.containsKey(legacyHeldKey), isTrue, reason: 'only once');
    });
  });

  group('schema 9 preferences', () {
    test('both maps are saved as JSON', () async {
      final r = _Rig(_PlainStore());
      r.ledger.setSnooze('com.a|1', 5000);
      r.ledger.setHold('com.a|2', 6000);
      await r.ledger.saveSnoozed();
      await r.ledger.saveHeld();
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString(legacySnoozedKey)!), {'com.a|1': 5000});
      expect(jsonDecode(prefs.getString(legacyHeldKey)!), {'com.a|2': 6000});
      r.ledger.dispose();
    });

    test('both maps are read back; wrong-typed entries are skipped', () async {
      SharedPreferences.setMockInitialValues({
        legacySnoozedKey: jsonEncode({'a|1': 5000, 'a|2': 'x'}),
        legacyHeldKey: jsonEncode({'b|1': 6000, 'b|2': 1.5}),
      });
      final prefs = await SharedPreferences.getInstance();
      final r = _Rig(_PlainStore());
      r.ledger.readLegacySnoozed(prefs);
      r.ledger.readLegacyHeld(prefs);
      expect(r.ledger.snoozeDeadline('a|1'), 5000);
      expect(r.ledger.snoozeDeadline('a|2'), isNull);
      expect(r.ledger.heldKeys, {'b|1'});
      r.ledger.dispose();
    });

    test('bad JSON throws for the owner to handle', () async {
      SharedPreferences.setMockInitialValues({legacyHeldKey: '{oops'});
      final prefs = await SharedPreferences.getInstance();
      final r = _Rig(_PlainStore());
      expect(() => r.ledger.readLegacyHeld(prefs), throwsFormatException);
    });

    test('a store with columns ignores the old maps', () async {
      SharedPreferences.setMockInitialValues({
        legacySnoozedKey: jsonEncode({'a|1': 5000}),
        legacyHeldKey: jsonEncode({'b|1': 6000}),
      });
      final prefs = await SharedPreferences.getInstance();
      final r = _Rig(_ColumnStore());
      r.ledger.readLegacySnoozed(prefs);
      r.ledger.readLegacyHeld(prefs);
      expect(r.ledger.heldKeys, isEmpty);
      expect(r.ledger.snoozeDeadline('a|1'), isNull);
    });

    test('settleHolds drops holds without a window and saves', () async {
      final r = _Rig(_PlainStore(), hasWindow: false);
      r.ledger.clearHeld();
      SharedPreferences.setMockInitialValues({
        legacyHeldKey: jsonEncode({'b|1': 99999999999999}),
      });
      final prefs = await SharedPreferences.getInstance();
      r.ledger.readLegacyHeld(prefs);
      expect(r.ledger.heldKeys, {'b|1'});
      r.ledger.settleHolds();
      expect(r.ledger.heldKeys, isEmpty);
      await pumpEventQueue();
      expect(jsonDecode(prefs.getString(legacyHeldKey)!), isEmpty);
    });

    test('settleHolds keeps live holds and expires finished ones', () {
      fakeAsync((async) {
        final r = _Rig(_ColumnStore());
        r.ledger.setHold('a|1', 500);
        r.ledger.setHold('a|2', 5000);
        r.ledger.settleHolds();
        expect(r.ledger.heldKeys, {'a|2'});
        expect(r.expired, 0, reason: 'settling is silent');
        r.ledger.dispose();
      });
    });
  });

  group('dispose without use', () {
    test('a ledger that never held anything disposes cleanly, no timers', () {
      fakeAsync((async) {
        final r = _Rig(_PlainStore());
        r.ledger.dispose();
        r.ledger.dispose();
        expect(async.nonPeriodicTimerCount, 0);
        async.elapse(const Duration(hours: 1));
        expect(r.expired, 0);
        expect(r.tracked, 0);
      });
    });
  });
}

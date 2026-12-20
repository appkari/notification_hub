import 'dart:async';

import 'package:flutter/foundation.dart' show DebugPrintCallback, debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' show legacyHeldKey;
import 'package:notihub/models/notification_model.dart' show AppNotification;
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/services/deadline_ledger.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/services/quiet_hours_controller.dart';
import 'package:notihub/services/rule_engine.dart' show StoredRule;
import 'package:notihub/utils/quiet_hours.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A store with deadline columns: holds are written to it, not to prefs.
class _ColumnStore implements NotificationStore, DeadlineStore {
  final holdWrites = <Map<int, int?>>[];
  Completer<void>? gate;

  @override
  Future<void> setSnoozes(Map<int, int?> changes) async {}

  @override
  Future<void> setHolds(Map<int, int?> changes) async {
    holdWrites.add(Map.of(changes));
    final g = gate;
    if (g != null) await g.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// A store without deadline columns: holds go to the schema 9 prefs map.
class _PlainStore implements NotificationStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

AppNotification _n(String id, {String pkg = 'com.a', int ts = 0}) =>
    AppNotification(
      id: id,
      packageName: pkg,
      appName: pkg == 'com.a' ? 'Alpha' : 'Beta',
      title: 't$id',
      body: 'b',
      timestamp: DateTime.fromMillisecondsSinceEpoch(ts),
      rowId: int.parse(id),
    );

String _keyOf(AppNotification n) => '${n.packageName}|${n.id}#${n.rowId}';

const _window = QuietHoursConfig(
  enabled: true,
  startMinute: 60,
  endMinute: 120,
);

class _Rig {
  _Rig(this.store, {List<StoredRule>? rules}) : rules = rules ?? [] {
    ledger = DeadlineLedger(
      store: store,
      clock: () => DateTime.fromMillisecondsSinceEpoch(1000),
      wallClock: () => DateTime.fromMillisecondsSinceEpoch(1000),
      notifications: () => notifications,
      keyOf: _keyOf,
      quietHasWindow: () => controller.config.hasWindow,
      isDisposed: () => false,
      track: (task) => task(),
      onExpired: () => log.add('expired'),
    );
    controller = QuietHoursController(
      ledger: ledger,
      rules: () => this.rules,
      onChanged: () => log.add('notify'),
      onReleased: () => log.add('released'),
    );
  }

  final NotificationStore store;
  final List<StoredRule> rules;
  final notifications = <AppNotification>[];
  final log = <String>[];
  late final DeadlineLedger ledger;
  late final QuietHoursController controller;
}

void main() {
  late List<String> printed;
  late DebugPrintCallback oldPrint;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    printed = [];
    oldPrint = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) => printed.add(m ?? '');
  });
  tearDown(() => debugPrint = oldPrint);

  test('defaults: off, readable, nothing low priority or held', () {
    final r = _Rig(_PlainStore());
    final c = r.controller;
    expect(c.config, QuietHoursConfig.disabled);
    expect(c.unreadable, isFalse);
    expect(c.lowPriorityApps, isEmpty);
    expect(c.isLowPriority('com.a'), isFalse);
    expect(c.heldNotifications, isEmpty);
    expect(c.digestSummary.count, 0);
    expect(c.digestReleaseAt, isNull);
  });

  test('load reads the saved window and low priority apps', () async {
    SharedPreferences.setMockInitialValues({
      QuietHoursConfig.enabledKey: true,
      QuietHoursConfig.startKey: 60,
      QuietHoursConfig.endKey: 120,
      QuietHoursConfig.daysKey: 5,
      QuietHoursController.lowPriorityKey: ['com.b', 'com.a'],
    });
    final r = _Rig(_PlainStore());
    r.controller.load(await SharedPreferences.getInstance());
    expect(
      r.controller.config,
      const QuietHoursConfig(
        enabled: true,
        startMinute: 60,
        endMinute: 120,
        days: 5,
      ),
    );
    expect(r.controller.unreadable, isFalse);
    expect(r.controller.lowPriorityApps, {'com.a', 'com.b'});
    expect(r.controller.isLowPriority('com.b'), isTrue);
    expect(printed, isEmpty);
  });

  test('load: an out of range window is unreadable and off', () async {
    SharedPreferences.setMockInitialValues({
      QuietHoursConfig.enabledKey: true,
      QuietHoursConfig.startKey: 5000,
      QuietHoursController.lowPriorityKey: ['com.a'],
    });
    final r = _Rig(_PlainStore());
    r.controller.load(await SharedPreferences.getInstance());
    expect(r.controller.config, QuietHoursConfig.disabled);
    expect(r.controller.unreadable, isTrue);
    // The apps still load: only the window was bad.
    expect(r.controller.lowPriorityApps, {'com.a'});
  });

  test('load: unreadable low priority list turns everything off', () async {
    SharedPreferences.setMockInitialValues({
      QuietHoursConfig.enabledKey: true,
      QuietHoursConfig.startKey: 60,
      QuietHoursConfig.endKey: 120,
      QuietHoursController.lowPriorityKey: 'not a list',
    });
    final r = _Rig(_PlainStore());
    r.ledger.setHold('com.a|1', 9999999);
    r.controller.load(await SharedPreferences.getInstance());
    expect(r.controller.config, QuietHoursConfig.disabled);
    expect(r.controller.unreadable, isTrue);
    expect(r.controller.lowPriorityApps, isEmpty);
    expect(r.ledger.heldKeys, isEmpty);
    expect(printed, hasLength(1));
    expect(
      printed.single,
      startsWith('NotificationProvider: could not read quiet hours: '),
    );
  });

  test('load: bad legacy held JSON is the same unreadable case', () async {
    SharedPreferences.setMockInitialValues({
      QuietHoursConfig.enabledKey: true,
      QuietHoursConfig.startKey: 60,
      QuietHoursConfig.endKey: 120,
      QuietHoursController.lowPriorityKey: ['com.a'],
      legacyHeldKey: '{bad json',
    });
    final r = _Rig(_PlainStore());
    r.controller.load(await SharedPreferences.getInstance());
    expect(r.controller.config, QuietHoursConfig.disabled);
    expect(r.controller.unreadable, isTrue);
    // The low priority set was already read, then the catch emptied it.
    expect(r.controller.lowPriorityApps, isEmpty);
    expect(printed.single, contains('could not read quiet hours'));
  });

  test(
    'load keeps legacy holds while a window exists, drops them if not',
    () async {
      final held = '{"com.a|1":9999999}';
      SharedPreferences.setMockInitialValues({
        QuietHoursConfig.enabledKey: true,
        QuietHoursConfig.startKey: 60,
        QuietHoursConfig.endKey: 120,
        legacyHeldKey: held,
      });
      final on = _Rig(_PlainStore());
      on.controller.load(await SharedPreferences.getInstance());
      expect(on.ledger.heldKeys, {'com.a|1'});

      SharedPreferences.setMockInitialValues({
        QuietHoursConfig.enabledKey: false,
        legacyHeldKey: held,
      });
      final off = _Rig(_PlainStore());
      off.controller.load(await SharedPreferences.getInstance());
      expect(off.ledger.heldKeys, isEmpty);
    },
  );

  test('setQuietHours ignores an invalid config', () async {
    final r = _Rig(_PlainStore());
    await r.controller.setQuietHours(
      const QuietHoursConfig(enabled: true, startMinute: 5000),
    );
    expect(r.controller.config, QuietHoursConfig.disabled);
    expect(r.log, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
  });

  test(
    'setQuietHours applies and notifies before anything is awaited',
    () async {
      final r = _Rig(_PlainStore());
      SharedPreferences.setMockInitialValues({});
      final done = r.controller.setQuietHours(_window);
      // Synchronous part: state set, one notify, no release (nothing held).
      expect(r.controller.config, _window);
      expect(r.controller.unreadable, isFalse);
      expect(r.log, ['notify']);
      await done;
      expect(r.log, ['notify']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(QuietHoursConfig.enabledKey), isTrue);
      expect(prefs.getInt(QuietHoursConfig.startKey), 60);
      expect(prefs.getInt(QuietHoursConfig.endKey), 120);
      expect(prefs.getInt(QuietHoursConfig.daysKey), QuietHoursConfig.allDays);
    },
  );

  test('setQuietHours clears the unreadable flag', () async {
    SharedPreferences.setMockInitialValues({QuietHoursConfig.startKey: 5000});
    final r = _Rig(_PlainStore());
    r.controller.load(await SharedPreferences.getInstance());
    expect(r.controller.unreadable, isTrue);
    await r.controller.setQuietHours(_window);
    expect(r.controller.unreadable, isFalse);
  });

  test('setQuietHours releases everything held, then notifies again', () async {
    final store = _ColumnStore();
    final r = _Rig(store);
    r.notifications.addAll([_n('1'), _n('2', pkg: 'com.b')]);
    await r.controller.setQuietHours(_window);
    r.log.clear();
    r.ledger.setHold('com.a|1#1', 9999999);
    r.ledger.setHold('com.b|2#2', 9999999);
    await pumpEventQueue();
    store.holdWrites.clear();
    expect(r.controller.heldNotifications, hasLength(2));

    final gate = store.gate = Completer<void>();
    var finished = false;
    final done = r.controller.setQuietHours(
      const QuietHoursConfig(enabled: true, startMinute: 10, endMinute: 20),
    );
    unawaited(done.then((_) => finished = true));
    await pumpEventQueue();
    // Release saved the (now empty) hold map and waits for the write; the
    // release callbacks have not run yet; the first notify already did.
    expect(r.ledger.heldKeys, isEmpty);
    expect(store.holdWrites, hasLength(1));
    expect(r.log, ['notify']);
    expect(finished, isFalse);
    gate.complete();
    await done;
    expect(r.log, ['notify', 'released', 'notify']);
  });

  test('releaseHeld with nothing to release does nothing', () async {
    final store = _ColumnStore();
    final r = _Rig(store);
    await r.controller.releaseHeld();
    await r.controller.releaseHeld(only: (_) => true);
    expect(store.holdWrites, isEmpty);
    expect(r.log, isEmpty);
  });

  test(
    'releaseHeld(only) keeps the other holds and saves before telling',
    () async {
      final store = _ColumnStore();
      final r = _Rig(store);
      await r.controller.setQuietHours(_window);
      r.log.clear();
      r.notifications.addAll([_n('1'), _n('2', pkg: 'com.b')]);
      r.ledger.setHold('com.a|1#1', 9999999);
      r.ledger.setHold('com.b|2#2', 9999999);
      final gate = store.gate = Completer<void>();
      final done = r.controller.releaseHeld(
        only: (k) => k.startsWith('com.a|'),
      );
      await pumpEventQueue();
      expect(r.ledger.heldKeys, {'com.b|2#2'});
      expect(r.log, isEmpty);
      gate.complete();
      await done;
      expect(r.log, ['released', 'notify']);
      expect(r.controller.heldNotifications.map((n) => n.id), ['2']);
    },
  );

  test('setLowPriority adds, sorts, persists and notifies at once', () async {
    final r = _Rig(_PlainStore());
    final first = r.controller.setLowPriority('com.b', true);
    expect(r.controller.lowPriorityApps, {'com.b'});
    expect(r.log, ['notify']);
    await first;
    await r.controller.setLowPriority('com.a', true);
    expect(r.log, ['notify', 'notify']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(QuietHoursController.lowPriorityKey), [
      'com.a',
      'com.b',
    ]);
  });

  test('setLowPriority replaces the set instead of changing it', () async {
    final r = _Rig(_PlainStore());
    await r.controller.setLowPriority('com.a', true);
    final before = r.controller.lowPriorityApps;
    await r.controller.setLowPriority('com.b', true);
    expect(before, {'com.a'});
    expect(r.controller.lowPriorityApps, {'com.a', 'com.b'});
  });

  test('setLowPriority is a no-op when nothing changes', () async {
    final r = _Rig(_PlainStore());
    await r.controller.setLowPriority('com.a', false);
    expect(r.log, isEmpty);
    await r.controller.setLowPriority('com.a', true);
    r.log.clear();
    SharedPreferences.setMockInitialValues({});
    await r.controller.setLowPriority('com.a', true);
    expect(r.log, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
  });

  test('unmarking releases only that app, before the list is saved', () async {
    final store = _ColumnStore();
    final r = _Rig(store);
    await r.controller.setQuietHours(_window);
    await r.controller.setLowPriority('com.a', true);
    await r.controller.setLowPriority('com.b', true);
    r.notifications.addAll([_n('1'), _n('2', pkg: 'com.b')]);
    r.ledger.setHold('com.a|1#1', 9999999);
    r.ledger.setHold('com.b|2#2', 9999999);
    r.log.clear();
    await pumpEventQueue();

    final gate = store.gate = Completer<void>();
    final done = r.controller.setLowPriority('com.a', false);
    await pumpEventQueue();
    expect(r.log, ['notify']);
    expect(r.ledger.heldKeys, {'com.b|2#2'});
    var prefs = await SharedPreferences.getInstance();
    // Still waiting for the hold write: the list is not saved yet.
    expect(prefs.getStringList(QuietHoursController.lowPriorityKey), [
      'com.a',
      'com.b',
    ]);
    gate.complete();
    await done;
    expect(r.log, ['notify', 'released', 'notify']);
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(QuietHoursController.lowPriorityKey), ['com.b']);
  });

  test('the package prefix does not release a similarly named app', () async {
    final r = _Rig(_ColumnStore());
    await r.controller.setQuietHours(_window);
    await r.controller.setLowPriority('com.a', true);
    r.notifications.add(_n('1', pkg: 'com.ab'));
    r.ledger.setHold('com.ab|1#1', 9999999);
    await r.controller.setLowPriority('com.a', false);
    expect(r.ledger.heldKeys, {'com.ab|1#1'});
  });

  test('held, digest and release time come from the ledger', () async {
    final r = _Rig(_ColumnStore());
    await r.controller.setQuietHours(_window);
    r.notifications.addAll([
      _n('1', ts: 10),
      _n('2', pkg: 'com.b', ts: 30),
      _n('3', ts: 20),
      _n('4', ts: 40), // not held
    ]);
    r.ledger.setHold('com.a|1#1', 8000);
    r.ledger.setHold('com.b|2#2', 5000);
    r.ledger.setHold('com.a|3#3', 7000);
    expect(r.controller.heldNotifications.map((n) => n.id), ['2', '3', '1']);
    final digest = r.controller.digestSummary;
    expect(digest.count, 3);
    expect(digest.apps.map((a) => '${a.packageName}:${a.count}'), [
      'com.a:2',
      'com.b:1',
    ]);
    expect(
      r.controller.digestReleaseAt,
      DateTime.fromMillisecondsSinceEpoch(5000),
    );
  });

  test('isImportant follows enabled important rules only', () {
    const important = Rule(
      name: 'imp',
      action: RuleAction.important,
      packages: ['com.a'],
    );
    final rules = [StoredRule(id: 'r1', rule: important)];
    final r = _Rig(_PlainStore(), rules: rules);
    expect(r.controller.isImportant(_n('1')), isTrue);
    expect(r.controller.isImportant(_n('1', pkg: 'com.b')), isFalse);
    // Read at call time: the owner's list can change.
    rules[0] = rules[0].copyWith(enabled: false);
    expect(r.controller.isImportant(_n('1')), isFalse);
    rules.clear();
    expect(r.controller.isImportant(_n('1')), isFalse);
    rules.add(
      StoredRule(
        id: 'r2',
        rule: const Rule(
          name: 'ign',
          action: RuleAction.ignore,
          packages: ['com.a'],
        ),
      ),
    );
    expect(r.controller.isImportant(_n('1')), isFalse);
  });
}

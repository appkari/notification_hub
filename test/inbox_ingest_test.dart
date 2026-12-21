import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show DebugPrintCallback, debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' show NotificationsCompanion;
import 'package:notihub/models/blocked_entry.dart'
    show BlockedEntry, BlockedReason;
import 'package:notihub/models/notification_model.dart' show AppNotification;
import 'package:notihub/models/rule_model.dart' show Rule, RuleAction;
import 'package:notihub/services/deadline_ledger.dart' show DeadlineLedger;
import 'package:notihub/services/inbox_ingest.dart';
import 'package:notihub/services/notification_store.dart'
    show DeadlineStore, NotificationStore;
import 'package:notihub/services/rule_engine.dart' show StoredRule;
import 'package:notihub/utils/quiet_hours.dart' show QuietHoursConfig;

const _wallMs = 1000000000000;
final _t0 = DateTime(2026, 6, 1, 12);

/// One log for everything the collaborator touches, in the order it happens.
class _Env {
  final log = <String>[];
}

class _Store implements NotificationStore, DeadlineStore {
  _Store(this.env);
  final _Env env;
  final inserts = <NotificationsCompanion>[];
  Object? failInsert;
  void Function()? onInsert;

  @override
  Future<void> insertNotification(NotificationsCompanion entry) async {
    env.log.add('store.insert ${entry.id.value}#${entry.rowId.value}');
    inserts.add(entry);
    onInsert?.call();
    final e = failInsert;
    if (e != null) throw e;
  }

  @override
  Future<void> setSnoozes(Map<int, int?> changes) async {}

  @override
  Future<void> setHolds(Map<int, int?> changes) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

AppNotification _n(
  String id, {
  String pkg = 'p',
  String title = 'T',
  String body = 'B',
  DateTime? at,
  int sec = 0,
  String? key,
  int? rowId,
  String? icon,
  bool saved = false,
  bool fromQueue = false,
  bool removed = false,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: title,
  body: body,
  timestamp: at ?? _t0.add(Duration(seconds: sec)),
  key: key,
  rowId: rowId,
  iconData: icon,
  saved: saved,
  fromQueue: fromQueue,
  isRemoved: removed,
);

StoredRule _rule(
  RuleAction action, {
  int? snooze,
  List<String> words = const [],
}) => StoredRule(
  id: 'r1',
  enabled: true,
  rule: Rule(
    name: 'rule one',
    action: action,
    snoozeMinutes: snooze,
    anyWords: words,
  ),
);

String _keyOf(AppNotification n) =>
    n.rowId == null
        ? '${n.packageName}|${n.id}'
        : '${n.packageName}|${n.id}#${n.rowId}';

class _H {
  _H({List<AppNotification> active = const []}) : active = [...active] {
    store = _Store(env);
    ledger = DeadlineLedger(
      store: store,
      clock: () => now,
      wallClock: () => DateTime.fromMillisecondsSinceEpoch(_wallMs),
      notifications: () => this.active,
      keyOf: _keyOf,
      quietHasWindow: () => quiet.hasWindow,
      isDisposed: () => disposed,
      track: (task) => task(),
      onExpired: () => env.log.add('ledger.expired'),
    );
    ingest = InboxIngest(
      store: store,
      ledger: ledger,
      foldedTrayKeys: folded,
      liveIcons: liveIcons,
      repeatWindow: const Duration(seconds: 60),
      active: () => this.active,
      rules: () => rules,
      collapseRepeats: () => collapse,
      quiet: () => quiet,
      lowPriorityApps: () => low,
      keyOf: _keyOf,
      sameRow:
          (a, b) =>
              a.rowId != null && b.rowId != null
                  ? a.rowId == b.rowId
                  : a.packageName == b.packageName && a.id == b.id,
      toActiveRow:
          (n) => NotificationsCompanion(
            id: Value(n.id),
            rowId: Value.absentIfNull(n.rowId),
          ),
      newRowId: () => ++lastRowId,
      awaitStartup: () async {
        env.log.add('startup');
        await startupGate?.future;
      },
      cacheIcon: (pkg, data) async {
        env.log.add('cacheIcon $pkg $data');
        await iconGate?.future;
        final e = failCacheIcon;
        if (e != null) throw e;
      },
      removeIfSourceAppRemoves: () => removeIfSourceAppRemoves,
      removeSystemTrayNotification: () => removeFromTray,
      removeSavedFromSystemTray: (key) async => env.log.add('tray $key'),
      logBlocked: (n) => env.log.add('logBlocked ${n.id}'),
      deleteRow: (n) async {
        env.log.add(
          'deleteRow ${n.id}#${n.rowId} (active=${this.active.length})',
        );
        onDeleteRow?.call();
        final e = failDeleteRow;
        if (e != null) throw e;
      },
      addToHistory: (n) async {
        env.log.add('history ${n.id}#${n.rowId} removed=${n.isRemoved}');
        onHistory?.call();
        final e = failHistory;
        if (e != null) throw e;
      },
      removeBlocked: (test) async {
        env.log.add('removeBlocked ${test(blockedEntry)} ${test(otherEntry)}');
        return 1;
      },
      updateSummary:
          () => env.log.add('summary (active=${this.active.length})'),
      scheduleNotify: () => env.log.add('scheduleNotify'),
      onChanged: () => env.log.add('notify (active=${this.active.length})'),
      isDisposed: () => disposed,
      clock: () => now,
      wallClock: () => wall,
    );
  }

  final env = _Env();
  late final _Store store;
  late final DeadlineLedger ledger;
  late final InboxIngest ingest;
  final List<AppNotification> active;
  final folded = <String, Set<String>>{};
  final liveIcons = <String, String>{};
  List<StoredRule> rules = [];
  bool collapse = true;
  QuietHoursConfig quiet = QuietHoursConfig.disabled;
  Set<String> low = {};
  DateTime now = _t0;
  DateTime wall = DateTime.fromMillisecondsSinceEpoch(_wallMs);
  bool disposed = false;
  bool removeIfSourceAppRemoves = true;
  bool removeFromTray = true;
  int lastRowId = 100;
  Completer<void>? startupGate;
  Completer<void>? iconGate;
  Object? failCacheIcon;
  Object? failDeleteRow;
  Object? failHistory;
  // Runs inside the removal's awaits, to change the list under it.
  void Function()? onHistory;
  void Function()? onDeleteRow;
  late BlockedEntry blockedEntry;
  late BlockedEntry otherEntry;

  List<String> get log => env.log;
}

void main() {
  late List<String> printed;
  late DebugPrintCallback oldPrint;
  _H? h;

  setUp(() {
    printed = [];
    oldPrint = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) => printed.add(m ?? '');
  });

  tearDown(() {
    debugPrint = oldPrint;
    h?.disposed = true;
    h?.ledger.dispose();
    h = null;
  });

  group('ingestSaved', () {
    test('a new message is inserted on top with a fresh row id', () async {
      final old = _n('o', rowId: 7, sec: -500);
      h = _H(active: [old]);
      h!.folded['p|k#9'] = {'K'};
      final kept = await h!.ingest.ingestSaved(_n('a', key: 'K'), true);
      expect(kept, isTrue);
      expect(
        [for (final n in h!.active) '${n.id}#${n.rowId}'],
        ['a#101', 'o#7'],
      );
      expect(h!.log, ['store.insert a#101']);
      // The tray key posted again is live again: it leaves the folded sets.
      expect(h!.folded, isEmpty);
      expect(h!.ledger.snoozeDeadline('p|a#101'), isNull);
      expect(h!.ledger.holdDeadline('p|a#101'), isNull);
      expect(printed, [
        r'NotificationProvider: Inserting new notification \a into database...',
        r'NotificationProvider: Notification \a saved to database.',
      ]);
    });

    test('shouldLog false prints nothing', () async {
      h = _H();
      await h!.ingest.ingestSaved(_n('a'), false);
      expect(printed, isEmpty);
    });

    test('a rule that ignores it logs it and keeps nothing', () async {
      h = _H();
      h!.rules = [
        _rule(RuleAction.ignore, words: ['b']),
      ];
      final kept = await h!.ingest.ingestSaved(_n('a'), true);
      expect(kept, isFalse);
      expect(h!.active, isEmpty);
      expect(h!.log, ['logBlocked a']);
      expect(printed, [
        r'NotificationProvider: Notification \a ignored by a rule.',
      ]);
    });

    test('applyRules false skips the rules', () async {
      h = _H();
      h!.rules = [
        _rule(RuleAction.ignore, words: ['b']),
      ];
      final kept = await h!.ingest.ingestSaved(
        _n('a'),
        false,
        applyRules: false,
      );
      expect(kept, isTrue);
      expect(h!.log, ['store.insert a#101']);
    });

    test(
      'ignoring the new text of a live row deletes the stored row',
      () async {
        final live = _n('a', key: 'K', rowId: 5, sec: -30);
        h = _H(active: [live, _n('z', rowId: 6, sec: -90)]);
        h!.rules = [
          _rule(RuleAction.ignore, words: ['secret']),
        ];
        h!.ledger.setSnooze('p|a#5', _wallMs + 5);
        h!.ledger.setHold(
          'p|a#5',
          _t0.add(const Duration(hours: 1)).millisecondsSinceEpoch,
        );
        h!.log.clear();
        final kept = await h!.ingest.ingestSaved(
          _n('a', key: 'K', body: 'secret'),
          false,
        );
        expect(kept, isFalse);
        expect([for (final n in h!.active) n.id], ['z']);
        expect(h!.ledger.snoozeDeadline('p|a#5'), isNull);
        expect(h!.ledger.holdDeadline('p|a#5'), isNull);
        // The row is gone from the list before the delete is awaited.
        expect(h!.log, ['logBlocked a', 'deleteRow a#5 (active=1)']);
      },
    );

    test('a failing delete of the ignored row reaches the caller', () async {
      final live = _n('a', key: 'K', rowId: 5, sec: -30);
      h = _H(active: [live]);
      h!.rules = [
        _rule(RuleAction.ignore, words: ['secret']),
      ];
      h!.failDeleteRow = StateError('db');
      await expectLater(
        h!.ingest.ingestSaved(_n('a', key: 'K', body: 'secret'), false),
        throwsA(isA<StateError>()),
      );
      expect(h!.active, isEmpty);
    });

    test('a snooze rule sets the deadline from the wall clock', () async {
      h = _H();
      h!.rules = [_rule(RuleAction.snooze, snooze: 10)];
      await h!.ingest.ingestSaved(_n('a'), false);
      expect(h!.ledger.snoozeDeadline('p|a#101'), _wallMs + 10 * 60000);
    });

    test('an update keeps the deadline of a running snooze', () async {
      final live = _n('a', key: 'K', rowId: 5, sec: -30);
      h = _H(active: [live]);
      h!.rules = [_rule(RuleAction.snooze, snooze: 10)];
      h!.ledger.setSnooze('p|a#5', _wallMs + 1000);
      await h!.ingest.ingestSaved(_n('a', key: 'K', body: 'x'), false);
      expect(h!.ledger.snoozeDeadline('p|a#5'), _wallMs + 1000);
    });

    test(
      'without a snooze rule an older snooze on the row is cleared',
      () async {
        final live = _n('a', key: 'K', rowId: 5, sec: -30);
        h = _H(active: [live]);
        h!.ledger.setSnooze('p|a#5', _wallMs + 1000);
        await h!.ingest.ingestSaved(_n('a', key: 'K', body: 'x'), false);
        expect(h!.ledger.snoozeDeadline('p|a#5'), isNull);
      },
    );

    test('quiet hours hold a low priority app until the window ends', () async {
      h = _H();
      h!.now = DateTime(2026, 6, 1, 23);
      h!.quiet = const QuietHoursConfig(enabled: true);
      h!.low = {'p'};
      await h!.ingest.ingestSaved(_n('a', at: DateTime(2026, 6, 1, 23)), false);
      expect(
        h!.ledger.holdDeadline('p|a#101'),
        DateTime(2026, 6, 2, 7).millisecondsSinceEpoch,
      );
      expect(h!.log, ['store.insert a#101']);
    });

    test(
      'an older hold of the row is dropped when the post is not held',
      () async {
        final live = _n('a', key: 'K', rowId: 5, sec: -30);
        h = _H(active: [live]);
        h!.ledger.setHold(
          'p|a#5',
          _t0.add(const Duration(hours: 1)).millisecondsSinceEpoch,
        );
        await h!.ingest.ingestSaved(_n('a', key: 'K', body: 'x'), false);
        expect(h!.ledger.holdDeadline('p|a#5'), isNull);
      },
    );

    test(
      'an update replaces the row in place and keeps what the post lacks',
      () async {
        final live = _n(
          'a',
          key: 'K',
          rowId: 5,
          sec: -30,
          icon: 'ICON',
          saved: true,
        );
        h = _H(active: [_n('z', rowId: 6, sec: -90), live]);
        final kept = await h!.ingest.ingestSaved(
          _n('a', key: 'K', body: 'new'),
          true,
        );
        expect(kept, isTrue);
        expect(h!.active.length, 2);
        final stored = h!.active[1];
        expect(stored.body, 'new');
        expect(stored.rowId, 5);
        expect(stored.iconData, 'ICON');
        expect(stored.saved, isTrue);
        expect(h!.log, ['store.insert a#5']);
        expect(printed, [
          r'NotificationProvider: Updated existing notification \a in place.',
          r'NotificationProvider: Notification \a saved to database.',
        ]);
      },
    );

    test('an update of a row without a row id gets one', () async {
      final live = _n('a', key: 'K', sec: -30);
      h = _H(active: [live]);
      await h!.ingest.ingestSaved(_n('a', key: 'K', body: 'new'), false);
      expect(h!.active.single.rowId, 101);
      expect(h!.log, ['store.insert a#101']);
    });

    test('a stale replay changes nothing', () async {
      final live = _n('a', key: 'K', rowId: 5);
      h = _H(active: [live]);
      final kept = await h!.ingest.ingestSaved(
        _n('a', key: 'K', body: 'old', sec: -10, fromQueue: true),
        true,
      );
      expect(kept, isTrue);
      expect(h!.active.single.body, 'B');
      expect(h!.log, isEmpty);
      expect(printed, isEmpty);
    });

    test('a late older copy only adds its tray key to the row', () async {
      final live = _n('a', key: 'K1', rowId: 5, sec: 10);
      h = _H(active: [live]);
      final kept = await h!.ingest.ingestSaved(_n('b', key: 'K2'), true);
      expect(kept, isTrue);
      expect(h!.folded, {
        'p|a#5': {'K2'},
      });
      expect(h!.active.single.id, 'a');
      expect(h!.log, isEmpty);
      // Without a key there is nothing to remember.
      await h!.ingest.ingestSaved(_n('c'), false);
      expect(h!.folded, {
        'p|a#5': {'K2'},
      });
    });

    test(
      'a repeat under a new id folds into the row and moves its entries',
      () async {
        final live = _n(
          'a',
          key: 'K1',
          rowId: 5,
          sec: -30,
          icon: 'ICON',
          saved: true,
        );
        h = _H(active: [_n('z', rowId: 6, sec: -90), live]);
        h!.folded['p|a#5'] = {'K0'};
        h!.rules = [_rule(RuleAction.snooze, snooze: 10)];
        h!.ledger.setSnooze('p|a#5', _wallMs + 1000);
        h!.ledger.setHold(
          'p|a#5',
          _t0.add(const Duration(hours: 1)).millisecondsSinceEpoch,
        );
        final kept = await h!.ingest.ingestSaved(_n('b', key: 'K2'), true);
        expect(kept, isTrue);
        expect(h!.active.length, 2);
        final stored = h!.active[1];
        expect('${stored.id}#${stored.rowId}', 'b#5');
        expect(stored.iconData, 'ICON');
        expect(stored.saved, isTrue);
        // Tray keys follow the row to its new key, with the old post's key.
        expect(h!.folded, {
          'p|b#5': {'K0', 'K1'},
        });
        // The running snooze keeps its deadline; the hold is judged again.
        expect(h!.ledger.snoozeDeadline('p|a#5'), isNull);
        expect(h!.ledger.snoozeDeadline('p|b#5'), _wallMs + 1000);
        expect(h!.ledger.holdDeadline('p|a#5'), isNull);
        expect(h!.ledger.holdDeadline('p|b#5'), isNull);
        expect(h!.log, ['store.insert b#5']);
        expect(printed, [
          r'NotificationProvider: Notification ${notification.id} repeats ${folded.id}, folded into it.',
          r'NotificationProvider: Notification \b saved to database.',
        ]);
      },
    );

    test('folding is off when collapseRepeats is off', () async {
      final live = _n('a', key: 'K1', rowId: 5, sec: -30);
      h = _H(active: [live]);
      h!.collapse = false;
      await h!.ingest.ingestSaved(_n('b', key: 'K2'), false);
      expect([for (final n in h!.active) n.id], ['b', 'a']);
    });

    test(
      'a failing store write reaches the caller after the list changed',
      () async {
        h = _H();
        h!.store.failInsert = StateError('disk');
        await expectLater(
          h!.ingest.ingestSaved(_n('a'), false),
          throwsA(isA<StateError>()),
        );
        expect(h!.active.single.id, 'a');
      },
    );
  });

  group('handleEvent', () {
    test('a post is stored, leaves the tray, then the UI is told', () async {
      h = _H();
      await h!.ingest.handleEvent(_n('a', key: 'K', title: 'Hello'));
      expect(h!.log, [
        'startup',
        'store.insert a#101',
        'tray K',
        'summary (active=1)',
        'scheduleNotify',
      ]);
      expect(printed, [
        r'Provider received notification: \Hello from \p',
        r'NotificationProvider: Inserting new notification \a into database...',
        r'NotificationProvider: Notification \a saved to database.',
        r'Provider notifications list now has \1 items',
      ]);
    });

    test(
      'the tray is left alone when the setting is off or there is no key',
      () async {
        h = _H();
        h!.removeFromTray = false;
        await h!.ingest.handleEvent(_n('a', key: 'K'));
        await h!.ingest.handleEvent(_n('b'));
        h!.removeFromTray = true;
        await h!.ingest.handleEvent(_n('c'));
        expect(h!.log.where((l) => l.startsWith('tray')), isEmpty);
      },
    );

    test('a post a rule ignored stays in the tray', () async {
      h = _H();
      h!.rules = [
        _rule(RuleAction.ignore, words: ['b']),
      ];
      await h!.ingest.handleEvent(_n('a', key: 'K'));
      expect(h!.log, [
        'startup',
        'logBlocked a',
        'summary (active=0)',
        'scheduleNotify',
      ]);
    });

    test('the log is throttled per notification and second', () async {
      h = _H();
      await h!.ingest.handleEvent(_n('a', title: 'One'));
      printed.clear();
      h!.wall = h!.wall.add(const Duration(milliseconds: 999));
      await h!.ingest.handleEvent(_n('a', title: 'Two', body: 'x'));
      expect(printed, isEmpty);
      // Another id logs at once; the same id again after a second too.
      await h!.ingest.handleEvent(_n('b', title: 'Three'));
      expect(printed.first, r'Provider received notification: \Three from \p');
      printed.clear();
      h!.wall = h!.wall.add(const Duration(seconds: 1));
      await h!.ingest.handleEvent(_n('b', title: 'Four', body: 'y'));
      expect(printed.first, r'Provider received notification: \Four from \p');
    });

    test('an empty title is not announced', () async {
      h = _H();
      await h!.ingest.handleEvent(_n('a', title: ''));
      expect(printed.where((l) => l.startsWith('Provider received')), isEmpty);
    });

    test('waits for the startup gate before touching anything', () async {
      h = _H();
      h!.startupGate = Completer<void>();
      final done = h!.ingest.handleEvent(_n('a'));
      await pumpEventQueue();
      expect(h!.log, ['startup']);
      expect(h!.active, isEmpty);
      h!.startupGate!.complete();
      await done;
      expect(h!.active.single.id, 'a');
    });

    test('disposed after the gate: nothing happens', () async {
      h = _H();
      h!.startupGate = Completer<void>();
      final done = h!.ingest.handleEvent(_n('a'));
      await pumpEventQueue();
      h!.disposed = true;
      h!.startupGate!.complete();
      await done;
      expect(h!.log, ['startup']);
      expect(h!.active, isEmpty);
      expect(printed, isEmpty);
    });

    test(
      'disposed while the icon is cached: not stored, UI not told',
      () async {
        h = _H();
        h!.iconGate = Completer<void>();
        final done = h!.ingest.handleEvent(_n('a', key: 'K', icon: 'I'));
        await pumpEventQueue();
        expect(h!.log, ['startup', 'cacheIcon p I']);
        h!.disposed = true;
        h!.iconGate!.complete();
        await done;
        expect(h!.log, ['startup', 'cacheIcon p I']);
        expect(h!.active, isEmpty);
      },
    );

    test(
      'disposed while the row is stored: no tray call, UI not told',
      () async {
        h = _H();
        h!.store.onInsert = () => h!.disposed = true;
        await h!.ingest.handleEvent(_n('a', key: 'K'));
        expect(h!.log, ['startup', 'store.insert a#101']);
      },
    );

    test(
      'a failing icon cache is swallowed and the post still stored',
      () async {
        h = _H();
        h!.failCacheIcon = StateError('icon');
        await h!.ingest.handleEvent(_n('a', icon: 'I'));
        expect(h!.log, [
          'startup',
          'cacheIcon p I',
          'store.insert a#101',
          'summary (active=1)',
          'scheduleNotify',
        ]);
        expect(
          printed,
          contains(
            'NotificationProvider: Could not cache icon: Bad state: icon',
          ),
        );
      },
    );

    test('a post without an icon gets the one its app sent earlier', () async {
      h = _H();
      h!.liveIcons['p'] = 'LIVE';
      await h!.ingest.handleEvent(_n('a'));
      expect(h!.log[1], 'cacheIcon p LIVE');
      expect(h!.active.single.iconData, 'LIVE');
    });

    test(
      'a failure while storing reaches the caller and tells nobody',
      () async {
        h = _H();
        h!.store.failInsert = StateError('disk');
        await expectLater(
          h!.ingest.handleEvent(_n('a', key: 'K')),
          throwsA(isA<StateError>()),
        );
        expect(h!.log, ['startup', 'store.insert a#101']);
      },
    );
  });

  group('removal events', () {
    AppNotification gone(String id, {String? key}) =>
        _n(id, key: key, removed: true);

    test('a removal of an unknown row does nothing but refresh', () async {
      h = _H(active: [_n('a', key: 'K', rowId: 5)]);
      await h!.ingest.handleEvent(gone('x', key: 'K'));
      expect(h!.active.length, 1);
      expect(h!.log, ['startup', 'summary (active=1)', 'scheduleNotify']);
    });

    test('with the setting off the row stays', () async {
      h = _H(active: [_n('a', key: 'K', rowId: 5)]);
      h!.removeIfSourceAppRemoves = false;
      await h!.ingest.handleEvent(gone('a', key: 'K'));
      expect(h!.active.length, 1);
      expect(h!.log, ['startup', 'summary (active=1)', 'scheduleNotify']);
      expect(printed, [
        r'Provider received notification: \T from \p',
        'NotificationProvider: Source app removed notification, but setting is off. Keeping in app.',
        r'Provider notifications list now has \1 items',
      ]);
    });

    test('with the setting on it goes to history, then is deleted', () async {
      final other = _n('z', rowId: 6, sec: -90);
      h = _H(active: [_n('a', key: 'K', rowId: 5), other]);
      h!.folded['p|a#5'] = {'K0'};
      h!.folded['p|z#6'] = {'Z'};
      h!.ledger.setSnooze('p|a#5', _wallMs + 1000);
      h!.ledger.setHold(
        'p|a#5',
        _t0.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      );
      h!.log.clear();
      await h!.ingest.handleEvent(gone('a', key: 'K'));
      expect([for (final n in h!.active) n.id], ['z']);
      expect(h!.log, [
        'startup',
        'history a#5 removed=true',
        'deleteRow a#5 (active=2)',
        'notify (active=1)',
        'summary (active=1)',
        'scheduleNotify',
      ]);
      expect(h!.ledger.snoozeDeadline('p|a#5'), isNull);
      expect(h!.ledger.holdDeadline('p|a#5'), isNull);
      expect(h!.folded, {
        'p|z#6': {'Z'},
      });
      expect(
        printed.contains(
          r'NotificationProvider: Notification \a deleted from active database due to source app removal.',
        ),
        isTrue,
      );
    });

    test('a failing history write keeps the row and stops', () async {
      h = _H(active: [_n('a', key: 'K', rowId: 5)]);
      h!.failHistory = StateError('db');
      await expectLater(
        h!.ingest.handleEvent(gone('a', key: 'K')),
        throwsA(isA<StateError>()),
      );
      expect(h!.active.length, 1);
      expect(h!.log, ['startup', 'history a#5 removed=true']);
    });

    test('a failing delete keeps the list and tells nobody', () async {
      h = _H(active: [_n('a', key: 'K', rowId: 5)]);
      h!.failDeleteRow = StateError('db');
      await expectLater(
        h!.ingest.handleEvent(gone('a', key: 'K')),
        throwsA(isA<StateError>()),
      );
      expect(h!.active.length, 1);
      expect(h!.log.last, 'deleteRow a#5 (active=1)');
    });

    test('a row inserted before it during the awaits is not removed', () async {
      h = _H(
        active: [_n('a', key: 'K', rowId: 5), _n('z', rowId: 6, sec: -90)],
      );
      h!.onHistory = () => h!.active.insert(0, _n('new', rowId: 7, sec: 50));
      await h!.ingest.handleEvent(gone('a', key: 'K'));
      expect([for (final n in h!.active) n.id], ['new', 'z']);
    });

    test('a row dropped before it during the awaits shifts nothing', () async {
      h = _H(
        active: [
          _n('y', rowId: 4, sec: 20),
          _n('a', key: 'K', rowId: 5),
          _n('z', rowId: 6, sec: -90),
        ],
      );
      h!.onDeleteRow = () => h!.active.removeAt(0);
      await h!.ingest.handleEvent(gone('a', key: 'K'));
      expect([for (final n in h!.active) n.id], ['z']);
    });

    test('a removal never touches the tray', () async {
      h = _H(active: [_n('a', key: 'K', rowId: 5)]);
      await h!.ingest.handleEvent(gone('a', key: 'K'));
      expect(h!.log.where((l) => l.startsWith('tray')), isEmpty);
    });
  });

  group('restoreBlocked', () {
    BlockedEntry entry(String id, {int sec = 0}) => BlockedEntry(
      id: id,
      packageName: 'p',
      appName: 'p',
      title: 'T',
      body: 'B',
      notificationTime: _t0.add(Duration(seconds: sec)),
      blockedAt: _t0,
      reason: BlockedReason.rule,
    );

    test('a newer visible message of the same app and id wins', () async {
      h = _H(active: [_n('a', rowId: 5, sec: 10)]);
      h!.blockedEntry = entry('a');
      h!.otherEntry = entry('b');
      final r = await h!.ingest.restoreBlocked(h!.blockedEntry);
      expect(r, RestoreResult.newerExists);
      expect(h!.log, isEmpty);
      expect(h!.active.length, 1);
    });

    test('an older or different message does not block the restore', () async {
      h = _H(active: [_n('a', rowId: 5, sec: -10), _n('b', rowId: 6, sec: 10)]);
      h!.blockedEntry = entry('a');
      h!.otherEntry = entry('c');
      // A rule that hid it must not hide it again.
      h!.rules = [
        _rule(RuleAction.ignore, words: ['b']),
      ];
      final r = await h!.ingest.restoreBlocked(h!.blockedEntry);
      expect(r, RestoreResult.restored);
      // Same id, older row: the restored post updates it; newest first.
      expect([for (final n in h!.active) n.id], ['b', 'a']);
      expect(h!.log, [
        'store.insert a#5',
        'removeBlocked true false',
        'summary (active=2)',
        'notify (active=2)',
      ]);
    });

    test('a new message is added and the list sorted by time', () async {
      h = _H(active: [_n('b', rowId: 6, sec: -100, title: 'other')]);
      h!.blockedEntry = entry('a', sec: -50);
      h!.otherEntry = entry('c');
      final r = await h!.ingest.restoreBlocked(h!.blockedEntry);
      expect(r, RestoreResult.restored);
      expect([for (final n in h!.active) n.id], ['a', 'b']);
      expect(h!.log.first, 'store.insert a#101');
    });

    test('an older entry lands below newer rows, not on top', () async {
      h = _H(
        active: [
          _n('c', rowId: 7, sec: 20, title: 'other'),
          _n('b', rowId: 6, sec: 10, title: 'other'),
        ],
      );
      h!.blockedEntry = entry('a', sec: -50);
      h!.otherEntry = entry('d');
      final r = await h!.ingest.restoreBlocked(h!.blockedEntry);
      expect(r, RestoreResult.restored);
      expect([for (final n in h!.active) n.id], ['c', 'b', 'a']);
    });

    test('a failing write stops before the log entry is removed', () async {
      h = _H();
      h!.blockedEntry = entry('a');
      h!.otherEntry = entry('c');
      h!.store.failInsert = StateError('disk');
      await expectLater(
        h!.ingest.restoreBlocked(h!.blockedEntry),
        throwsA(isA<StateError>()),
      );
      expect(h!.log, ['store.insert a#101']);
    });
  });
}

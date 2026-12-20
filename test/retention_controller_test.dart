import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notihub/services/notification_store.dart'
    show NotificationStore;
import 'package:notihub/services/retention_controller.dart';
import 'package:notihub/utils/history_retention.dart'
    show historyRetentionOverridesKey;

class _Prune {
  _Prune(this.defaultCutoff, this.overrideCutoffs);
  final DateTime? defaultCutoff;
  final Map<String, DateTime?> overrideCutoffs;
}

class _Store implements NotificationStore {
  final prunes = <_Prune>[];
  Object? failWith;

  @override
  Future<void> pruneHistory({
    DateTime? defaultCutoff,
    Map<String, DateTime?> overrideCutoffs = const {},
  }) async {
    final e = failWith;
    if (e != null) throw e;
    prunes.add(_Prune(defaultCutoff, overrideCutoffs));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final t0 = DateTime(2026, 6, 1, 12);
  late _Store store;
  late DateTime clock;
  late RetentionController c;

  Future<void> setup(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    store = _Store();
    clock = t0;
    c = RetentionController(store: store, now: () => clock);
    final p = await SharedPreferences.getInstance();
    c.readHistoryDays(p);
    await c.refreshSettings();
  }

  Future<String?> stored() async => (await SharedPreferences.getInstance())
      .getString(historyRetentionOverridesKey);

  test('history days default to 7 and follow the stored value', () async {
    await setup({});
    expect(c.historyDays, 7);
    await setup({'historyDays': 30});
    expect(c.historyDays, 30);
  });

  test('prunes with default and per-app cutoffs, forever means null', () async {
    await setup({
      'historyDays': 7,
      historyRetentionOverridesKey: '{"a":30,"b":0}',
    });
    await c.pruneIfDue();
    expect(store.prunes, hasLength(1));
    final p = store.prunes.single;
    expect(p.defaultCutoff, t0.subtract(const Duration(days: 7)));
    expect(p.overrideCutoffs['a'], t0.subtract(const Duration(days: 30)));
    expect(p.overrideCutoffs['b'], isNull);
    expect(p.overrideCutoffs.containsKey('b'), isTrue);
  });

  test('does not call the store when everything is kept forever', () async {
    await setup({'historyDays': 0, historyRetentionOverridesKey: '{"b":0}'});
    await c.pruneIfDue();
    expect(store.prunes, isEmpty);
  });

  test('prune runs once, again after an hour or a changed setting', () async {
    await setup({'historyDays': 7});
    await c.pruneIfDue();
    await c.pruneIfDue();
    expect(store.prunes, hasLength(1));
    await c.setOverride('a', 3);
    await c.refreshSettings();
    await c.pruneIfDue();
    expect(store.prunes, hasLength(2));
  });

  test('prune runs again an hour after the last one', () async {
    await setup({'historyDays': 7});
    await c.pruneIfDue();
    clock = t0.add(const Duration(minutes: 59));
    await c.pruneIfDue();
    expect(store.prunes, hasLength(1));
    clock = t0.add(const Duration(hours: 1));
    await c.pruneIfDue();
    expect(store.prunes, hasLength(2));
  });

  test(
    'unreadable overrides skip pruning and keep the last good value',
    () async {
      await setup({'historyDays': 7, historyRetentionOverridesKey: '{"a":30}'});
      SharedPreferences.setMockInitialValues({
        'historyDays': 7,
        historyRetentionOverridesKey: 'not json',
      });
      await c.refreshSettings();
      await c.pruneIfDue();
      expect(store.prunes, hasLength(1)); // last good value still prunes

      await setup({'historyDays': 7, historyRetentionOverridesKey: 'not json'});
      await c.pruneIfDue();
      expect(store.prunes, isEmpty); // never read a good value: no delete
      expect(await c.settingsUnreadable(), isTrue);
    },
  );

  test('a failing prune throws and is not recorded as done', () async {
    await setup({'historyDays': 7});
    store.failWith = StateError('db');
    await expectLater(c.pruneIfDue(), throwsStateError);
    store.failWith = null;
    await c.pruneIfDue();
    expect(store.prunes, hasLength(1));
  });

  test('reload is due until a load is recorded, and after an hour', () async {
    await setup({});
    expect(c.historyReloadDue, isTrue);
    c.lastHistoryLoadAt = clock;
    expect(c.historyReloadDue, isFalse);
    clock = t0.add(const Duration(minutes: 59));
    expect(c.historyReloadDue, isFalse);
    clock = t0.add(const Duration(hours: 1));
    expect(c.historyReloadDue, isTrue);
  });

  test('setOverride validates, saves, clears the load time', () async {
    await setup({});
    expect(() => c.setOverride(' ', 1), throwsArgumentError);
    expect(() => c.setOverride('a', -1), throwsArgumentError);
    c.lastHistoryLoadAt = clock;
    await c.setOverride('a', 30);
    await c.setOverride('b', 0);
    expect(c.lastHistoryLoadAt, isNull);
    expect(await c.overrides(), {'a': 30, 'b': 0});
    await c.setOverride('a', null);
    expect(await c.overrides(), {'b': 0});
  });

  test('setOverride never overwrites an unreadable value', () async {
    await setup({historyRetentionOverridesKey: 'garbage'});
    await expectLater(c.setOverride('a', 1), throwsStateError);
    expect(await stored(), 'garbage');
    await c.resetOverrides();
    expect(await stored(), isNull);
    expect(await c.settingsUnreadable(), isFalse);
    await c.setOverride('a', 1);
    expect(await c.overrides(), {'a': 1});
  });

  test('writes run one after another, none is lost', () async {
    await setup({});
    await Future.wait([
      c.setOverride('a', 1),
      c.setOverride('b', 2),
      c.setOverride('c', 3),
    ]);
    expect(await c.overrides(), {'a': 1, 'b': 2, 'c': 3});
  });

  test('merge keeps local choices and never shortens the default', () async {
    await setup({
      'historyDays': 30,
      historyRetentionOverridesKey: '{"local":7}',
    });
    final r = await c.merge({
      'local': 0, // local wins
      'long': 90, // longer than 30: kept
      'forever': 0, // kept
      'short': 7, // shorter than the default: skipped
      ' ': 90, // blank key
      'neg': -1,
    });
    expect(r.applied, 2);
    expect(r.unreadable, isFalse);
    expect(await c.overrides(), {'local': 7, 'long': 90, 'forever': 0});
  });

  test('merge with a forever default only accepts forever', () async {
    await setup({'historyDays': 0});
    final r = await c.merge({'a': 90, 'b': 0});
    expect(r.applied, 1);
    expect(await c.overrides(), {'b': 0});
  });

  test('merge leaves an unreadable value untouched', () async {
    await setup({historyRetentionOverridesKey: '[1]'});
    final r = await c.merge({'a': 0});
    expect((r.applied, r.unreadable), (0, true));
    expect(await stored(), '[1]');
  });

  test(
    'an unreadable or missing stored value leaves the default of 7',
    () async {
      // A controller that never read the setting at start.
      SharedPreferences.setMockInitialValues({'historyDays': 'abc'});
      final fresh = RetentionController(store: _Store(), now: () => t0);
      expect(fresh.historyDays, 7);
      await fresh.refreshSettings();
      expect(fresh.historyDays, 7);
      SharedPreferences.setMockInitialValues({});
      await fresh.refreshSettings();
      expect(fresh.historyDays, 7);
      // And the start-up read of a missing value is the default too.
      fresh.readHistoryDays(await SharedPreferences.getInstance());
      expect(fresh.historyDays, 7);
    },
  );
}

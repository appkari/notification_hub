import 'package:flutter/foundation.dart' show DebugPrintCallback, debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart' show AppNotification;
import 'package:notihub/services/suggestion_store.dart';
import 'package:notihub/services/suggestions_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

final DateTime _now = DateTime(2026, 3, 10, 12);

/// Enough repeats of one sender to earn a suggestion.
List<AppNotification> _history() => [
  for (var i = 0; i < 20; i++)
    AppNotification(
      id: 'h$i',
      packageName: 'in.swiggy.android',
      appName: 'Swiggy',
      title: 'Offer $i today',
      body: 'Tap to open now',
      timestamp: _now.subtract(Duration(days: 1, minutes: i)),
    ),
];

class _Store extends SuggestionStore {
  _Store(this.log);
  final List<String> log;
  Set<String> dismissed = {};
  Object? failWith;
  DateTime? lastAt;
  String? lastId;

  @override
  Future<Set<String>> activeDismissed(DateTime now) async {
    log.add('dismissed');
    lastAt = now;
    if (failWith != null) throw failWith!;
    return dismissed;
  }

  @override
  Future<void> dismiss(String id, DateTime now) async {
    lastId = id;
    lastAt = now;
    if (failWith != null) throw failWith!;
  }
}

void main() {
  late List<String> log;
  late List<String> printed;
  late DebugPrintCallback oldPrint;
  late _Store store;
  late Set<String> excluded;
  late List<AppNotification> history;
  Object? excludedFails;

  SuggestionsController make() => SuggestionsController(
    store: store,
    excludedApps: () async {
      log.add('excluded');
      if (excludedFails != null) throw excludedFails!;
      return excluded;
    },
    history: () {
      log.add('history');
      return history;
    },
    rules: () {
      log.add('rules');
      return const [];
    },
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    log = [];
    printed = [];
    store = _Store(log);
    excluded = {};
    excludedFails = null;
    history = _history();
    oldPrint = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) => printed.add(m ?? '');
  });
  tearDown(() => debugPrint = oldPrint);

  test(
    'load reads exclusions, then dismissals, then history and rules',
    () async {
      final result = await make().load(now: _now);
      expect(log, ['excluded', 'dismissed', 'history', 'rules']);
      expect(store.lastAt, _now);
      expect(result, isNotEmpty);
      expect(result.first.rule.packages, ['in.swiggy.android']);
    },
  );

  test('a dismissed id and an excluded app are left out', () async {
    final id = (await make().load(now: _now)).first.id;
    store.dismissed = {id};
    final without = await make().load(now: _now);
    expect(without.map((s) => s.id), isNot(contains(id)));
    store.dismissed = {};
    excluded = {'in.swiggy.android'};
    expect(await make().load(now: _now), isEmpty);
  });

  test('the engine gets a copy of the history', () async {
    final before = List.of(history);
    await make().load(now: _now);
    expect(history, before);
  });

  test('load without now uses the current time', () async {
    final t0 = DateTime.now();
    await make().load();
    expect(store.lastAt!.isBefore(t0), isFalse);
    expect(store.lastAt!.difference(t0).inSeconds, lessThan(5));
  });

  test(
    'load gives an empty list and one message when the store fails',
    () async {
      store.failWith = StateError('boom');
      expect(await make().load(now: _now), isEmpty);
      expect(printed, [
        'NotificationProvider: could not load suggestions: Bad state: boom',
      ]);
      // History is never read once reading the dismissals failed.
      expect(log, ['excluded', 'dismissed']);
    },
  );

  test('load gives an empty list when the exclusions cannot be read', () async {
    excludedFails = StateError('no prefs');
    expect(await make().load(now: _now), isEmpty);
    expect(printed.single, contains('could not load suggestions'));
    expect(log, ['excluded']);
  });

  test('dismiss passes the id and time to the store', () async {
    await make().dismiss('abc', now: _now);
    expect(store.lastId, 'abc');
    expect(store.lastAt, _now);
    expect(printed, isEmpty);
  });

  test('dismiss without now uses the current time', () async {
    final t0 = DateTime.now();
    await make().dismiss('abc');
    expect(store.lastAt!.isBefore(t0), isFalse);
  });

  test('a failed dismissal is ignored with one message', () async {
    store.failWith = StateError('disk');
    await make().dismiss('abc', now: _now);
    expect(printed, [
      'NotificationProvider: could not save dismissal: Bad state: disk',
    ]);
  });
}

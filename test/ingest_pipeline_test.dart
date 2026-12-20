import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/services/ingest_pipeline.dart';
import 'package:notihub/services/rule_engine.dart';
import 'package:notihub/utils/quiet_hours.dart';

const _window = Duration(seconds: 60);
final _t0 = DateTime(2026, 1, 1, 12);
const _noQuiet = QuietHoursConfig.disabled;
// 22:00 to 07:00, every day.
const _quiet = QuietHoursConfig(enabled: true);

AppNotification _n(
  String id, {
  String pkg = 'com.chat',
  String title = 'Alice',
  String body = 'hi',
  String? channel = 'msgs',
  DateTime? at,
  int sec = 0,
  String? key,
  bool fromQueue = false,
  bool removed = false,
  int? rowId,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: title,
  body: body,
  timestamp: at ?? _t0.add(Duration(seconds: sec)),
  channelId: channel,
  key: key,
  fromQueue: fromQueue,
  isRemoved: removed,
  rowId: rowId,
);

StoredRule _rule(
  RuleAction action, {
  int? snooze,
  List<String> words = const [],
  int? from,
  int? to,
  bool enabled = true,
}) => StoredRule(
  id: 'r${action.name}${snooze ?? ''}${words.join()}',
  enabled: enabled,
  rule: Rule(
    name: 'r',
    action: action,
    snoozeMinutes: snooze,
    anyWords: words,
    fromHour: from,
    toHour: to,
  ),
);

const _wallMs = 1000000000000;

IngestDecision _decide(
  AppNotification post, {
  List<AppNotification> rows = const [],
  List<StoredRule> rules = const [],
  bool applyRules = true,
  bool collapse = true,
  QuietHoursConfig quiet = _noQuiet,
  Set<String> low = const {},
  DateTime? now,
}) => IngestPipeline.decide(
  post: post,
  rows: rows,
  rules: rules,
  applyRules: applyRules,
  collapseRepeats: collapse,
  repeatWindow: _window,
  quiet: quiet,
  lowPriorityApps: low,
  now: now ?? _t0,
  wallNowMs: _wallMs,
);

void main() {
  group('liveIndex', () {
    test('no row with this package and id', () {
      final rows = [_n('1'), _n('2', pkg: 'com.other')];
      expect(IngestPipeline.liveIndex(rows, _n('2')), -1);
      expect(IngestPipeline.liveIndex(const [], _n('1')), -1);
    });

    test('same key matches, another key does not', () {
      final rows = [_n('1', key: 'k1')];
      expect(IngestPipeline.liveIndex(rows, _n('1', key: 'k1')), 0);
      expect(IngestPipeline.liveIndex(rows, _n('1', key: 'k2')), -1);
    });

    test('a post without a key takes the newest row of the id', () {
      final rows = [
        _n('1', key: 'a', sec: 5),
        _n('1', key: 'b', sec: 9),
        _n('1', key: 'c', sec: 7),
      ];
      expect(IngestPipeline.liveIndex(rows, _n('1')), 1);
    });

    test('a row without a key is not the update of a keyed post', () {
      expect(IngestPipeline.liveIndex([_n('1')], _n('1', key: 'k')), -1);
    });

    test('the first of equally new rows wins', () {
      final rows = [_n('1', key: 'k'), _n('1', key: 'k')];
      expect(IngestPipeline.liveIndex(rows, _n('1', key: 'k')), 0);
    });
  });

  group('repeatIndex', () {
    int idx(List<AppNotification> rows, AppNotification n, {bool on = true}) =>
        IngestPipeline.repeatIndex(
          rows,
          n,
          collapseRepeats: on,
          window: _window,
        );

    test('same app, channel, title and text under another id', () {
      expect(idx([_n('1')], _n('2')), 0);
    });

    test('off', () {
      expect(idx([_n('1')], _n('2'), on: false), -1);
    });

    test('empty title and body never repeat', () {
      expect(
        idx([_n('1', title: '', body: '')], _n('2', title: '', body: '')),
        -1,
      );
    });

    test('an empty title with a text can repeat', () {
      expect(idx([_n('1', title: '')], _n('2', title: '')), 0);
      expect(idx([_n('1', body: '')], _n('2', body: '')), 0);
    });

    test('the same id is an update, not a repeat', () {
      expect(idx([_n('1')], _n('1')), -1);
    });

    test('each field must be equal', () {
      final rows = [_n('1')];
      expect(idx(rows, _n('2', pkg: 'com.other')), -1);
      expect(idx(rows, _n('2', channel: 'other')), -1);
      expect(idx(rows, _n('2', title: 'Bob')), -1);
      expect(idx(rows, _n('2', body: 'bye')), -1);
    });

    test('two null channels are equal, null and a channel are not', () {
      expect(idx([_n('1', channel: null)], _n('2', channel: null)), 0);
      expect(idx([_n('1', channel: null)], _n('2')), -1);
      expect(idx([_n('1')], _n('2', channel: null)), -1);
    });

    test('a row that is a removal marker is skipped', () {
      expect(idx([_n('1', removed: true)], _n('2')), -1);
    });

    test('exactly the window is inside, one second more is outside', () {
      expect(idx([_n('1')], _n('2', sec: 60)), 0);
      expect(idx([_n('1')], _n('2', sec: 61)), -1);
    });

    test('the window counts both ways', () {
      expect(idx([_n('1', sec: 60)], _n('2')), 0);
      expect(idx([_n('1', sec: 61)], _n('2')), -1);
    });

    test('the newest repeated row wins, the first on a tie', () {
      final rows = [_n('1', sec: 1), _n('2', sec: 9), _n('3', sec: 5)];
      expect(idx(rows, _n('4', sec: 10)), 1);
      final tie = [_n('1', sec: 3), _n('2', sec: 3)];
      expect(idx(tie, _n('4', sec: 3)), 0);
    });
  });

  group('ruleTime', () {
    test('a live post is judged at now', () {
      expect(IngestPipeline.ruleTime(_n('1', sec: -3600), _t0), _t0);
    });

    test('a replayed post is judged at its own time', () {
      final p = _n('1', sec: -3600, fromQueue: true);
      expect(IngestPipeline.ruleTime(p, _t0), p.timestamp);
    });

    test('a replayed post from the future is judged at now', () {
      expect(
        IngestPipeline.ruleTime(_n('1', sec: 3600, fromQueue: true), _t0),
        _t0,
      );
    });

    test('a replayed post at exactly now is judged at now', () {
      expect(IngestPipeline.ruleTime(_n('1', fromQueue: true), _t0), _t0);
    });
  });

  group('holdEnd', () {
    // 23:00 is inside the 22:00 to 07:00 window; it ends at 07:00 next day.
    final night = DateTime(2026, 1, 1, 23);
    final windowEnd = DateTime(2026, 1, 2, 7);

    DateTime? hold(
      AppNotification n, {
      bool important = false,
      QuietHoursConfig quiet = _quiet,
      Set<String> low = const {'com.chat'},
      DateTime? now,
    }) => IngestPipeline.holdEnd(
      n,
      important: important,
      quiet: quiet,
      lowPriorityApps: low,
      now: now ?? night,
    );

    test('a low priority app inside the window is held until its end', () {
      expect(hold(_n('1', at: night)), windowEnd);
    });

    test('not held outside the window', () {
      expect(
        hold(
          _n('1', at: DateTime(2026, 1, 1, 12)),
          now: DateTime(2026, 1, 1, 12),
        ),
        isNull,
      );
    });

    test('important is never held', () {
      expect(hold(_n('1', at: night), important: true), isNull);
    });

    test('an app that is not low priority is not held', () {
      expect(hold(_n('1', at: night), low: {'com.other'}), isNull);
      expect(hold(_n('1', at: night), low: const {}), isNull);
    });

    test('no window configured', () {
      expect(hold(_n('1', at: night), quiet: _noQuiet), isNull);
      expect(
        hold(
          _n('1', at: night),
          quiet: const QuietHoursConfig(
            enabled: true,
            startMinute: 60,
            endMinute: 60,
          ),
        ),
        isNull,
      );
    });

    test('a post from the future is judged at now', () {
      expect(hold(_n('1', at: DateTime(2026, 1, 2, 3))), windowEnd);
      // Its own time would be outside the window, now is inside.
      expect(hold(_n('1', at: DateTime(2026, 1, 2, 12))), windowEnd);
    });

    test('a replayed post is judged at its posting time', () {
      // Posted at 21:00 (outside) and processed at 23:00 (inside): not held.
      expect(hold(_n('1', at: DateTime(2026, 1, 1, 21))), isNull);
    });

    test('a window that has already ended holds nothing', () {
      final morning = DateTime(2026, 1, 2, 8);
      expect(hold(_n('1', at: DateTime(2026, 1, 2, 2)), now: morning), isNull);
    });

    test('at the instant the window ends nothing is held', () {
      expect(
        hold(_n('1', at: DateTime(2026, 1, 2, 6, 59)), now: windowEnd),
        isNull,
      );
      expect(
        hold(
          _n('1', at: DateTime(2026, 1, 2, 6, 59)),
          now: windowEnd.subtract(const Duration(seconds: 1)),
        ),
        windowEnd,
      );
    });

    test('the start of the window is inside, the minute before is not', () {
      final start = DateTime(2026, 1, 1, 22);
      expect(hold(_n('1', at: start), now: start), windowEnd);
      final before = start.subtract(const Duration(minutes: 1));
      expect(hold(_n('1', at: before), now: before), isNull);
    });
  });

  group('decide: rules', () {
    test('no rules: a new post is inserted', () {
      final d = _decide(_n('1'));
      expect(d.action, IngestAction.insert);
      expect(d.index, -1);
      expect(d.kept, isTrue);
      expect(d.snoozeMinutes, isNull);
      expect(d.holdEnd, isNull);
    });

    test('an ignore rule drops a new post', () {
      final d = _decide(_n('1'), rules: [_rule(RuleAction.ignore)]);
      expect(d.action, IngestAction.ignore);
      expect(d.index, -1);
      expect(d.kept, isFalse);
    });

    test('an ignored update names the stored row to remove', () {
      final rows = [_n('9', pkg: 'x'), _n('1', key: 'k')];
      final d = _decide(
        _n('1', key: 'k', body: 'spam'),
        rows: rows,
        rules: [
          _rule(RuleAction.ignore, words: ['spam']),
        ],
      );
      expect(d.action, IngestAction.ignore);
      expect(d.index, 1);
    });

    test('ignore comes before folding', () {
      final d = _decide(
        _n('2'),
        rows: [_n('1')],
        rules: [_rule(RuleAction.ignore)],
      );
      expect(d.action, IngestAction.ignore);
      expect(d.index, -1);
    });

    test('ignore wins over snooze and important', () {
      final d = _decide(
        _n('1'),
        rules: [
          _rule(RuleAction.snooze, snooze: 10),
          _rule(RuleAction.important),
          _rule(RuleAction.ignore),
        ],
      );
      expect(d.action, IngestAction.ignore);
      expect(d.snoozeMinutes, isNull);
    });

    test('applyRules false skips every rule', () {
      final d = _decide(
        _n('1'),
        rules: [_rule(RuleAction.ignore), _rule(RuleAction.snooze, snooze: 5)],
        applyRules: false,
      );
      expect(d.action, IngestAction.insert);
      expect(d.snoozeMinutes, isNull);
    });

    test('a disabled rule does nothing', () {
      final d = _decide(
        _n('1'),
        rules: [_rule(RuleAction.ignore, enabled: false)],
      );
      expect(d.action, IngestAction.insert);
    });

    test('a rule that does not match does nothing', () {
      final d = _decide(
        _n('1'),
        rules: [
          _rule(RuleAction.ignore, words: ['nothing like it']),
        ],
      );
      expect(d.action, IngestAction.insert);
    });

    test('rule hours: a live post is judged at now', () {
      final r = _rule(RuleAction.ignore, from: 12, to: 13);
      // Posted at 03:00 but live: the rule sees 12:00.
      expect(
        _decide(_n('1', at: DateTime(2026, 1, 1, 3)), rules: [r]).action,
        IngestAction.ignore,
      );
    });

    test('rule hours: a replayed post is judged at its posting time', () {
      final r = _rule(RuleAction.ignore, from: 12, to: 13);
      expect(
        _decide(
          _n('1', at: DateTime(2026, 1, 1, 3), fromQueue: true),
          rules: [r],
        ).action,
        IngestAction.insert,
      );
      expect(
        _decide(
          _n('1', at: DateTime(2026, 1, 1, 12, 30), fromQueue: true),
          rules: [r],
        ).action,
        IngestAction.ignore,
      );
    });

    test('rule hours: the end hour is outside, the start hour inside', () {
      final r = _rule(RuleAction.ignore, from: 12, to: 13);
      expect(
        _decide(
          _n('1'),
          rules: [r],
          now: DateTime(2026, 1, 1, 12, 59, 59),
        ).action,
        IngestAction.ignore,
      );
      expect(
        _decide(_n('1'), rules: [r], now: DateTime(2026, 1, 1, 13)).action,
        IngestAction.insert,
      );
    });
  });

  group('decide: folding and updates', () {
    test('a repeat under a new id is folded into the row shown', () {
      final d = _decide(_n('2', sec: 10), rows: [_n('x', pkg: 'a'), _n('1')]);
      expect(d.action, IngestAction.fold);
      expect(d.index, 1);
      expect(d.restartRunningSnooze, isFalse);
    });

    test('a repeat outside the window is a new row', () {
      final d = _decide(_n('2', sec: 61), rows: [_n('1')]);
      expect(d.action, IngestAction.insert);
    });

    test('a repeat exactly at the window is folded', () {
      expect(
        _decide(_n('2', sec: 60), rows: [_n('1')]).action,
        IngestAction.fold,
      );
    });

    test('folding off: a repeat is a new row', () {
      final d = _decide(_n('2'), rows: [_n('1')], collapse: false);
      expect(d.action, IngestAction.insert);
    });

    test('a fold of an equally old post takes over the row', () {
      expect(_decide(_n('2'), rows: [_n('1')]).action, IngestAction.fold);
    });

    test('an older copy is late: nothing to store', () {
      final d = _decide(_n('2', sec: -5), rows: [_n('1')]);
      expect(d.action, IngestAction.lateRepeat);
      expect(d.index, 0);
      expect(d.kept, isTrue);
      expect(d.snoozeMinutes, isNull);
      expect(d.holdEnd, isNull);
    });

    test('an older copy one second early is late, even replayed', () {
      final d = _decide(_n('2', sec: -1, fromQueue: true), rows: [_n('1')]);
      expect(d.action, IngestAction.lateRepeat);
    });

    test('a post with the id and key of a row updates it in place', () {
      final d = _decide(
        _n('1', key: 'k', body: 'half'),
        rows: [_n('1', key: 'k', body: 'start')],
      );
      expect(d.action, IngestAction.update);
      expect(d.index, 0);
      expect(d.restartRunningSnooze, isFalse);
    });

    test('an update wins over a repeat of another row', () {
      final rows = [_n('2', body: 'same'), _n('1', body: 'old')];
      final d = _decide(_n('1', body: 'same'), rows: rows);
      expect(d.action, IngestAction.update);
      expect(d.index, 1);
    });

    test('an older live update still replaces the row', () {
      final d = _decide(_n('1', sec: -30), rows: [_n('1')]);
      expect(d.action, IngestAction.update);
    });

    test('a replayed update older than the row is stale', () {
      final d = _decide(_n('1', sec: -1, fromQueue: true), rows: [_n('1')]);
      expect(d.action, IngestAction.staleReplay);
      expect(d.index, 0);
      expect(d.kept, isTrue);
      expect(d.snoozeMinutes, isNull);
      expect(d.holdEnd, isNull);
    });

    test('a replayed update as new as the row replaces it', () {
      expect(
        _decide(_n('1', fromQueue: true), rows: [_n('1')]).action,
        IngestAction.update,
      );
      expect(
        _decide(_n('1', sec: 1, fromQueue: true), rows: [_n('1')]).action,
        IngestAction.update,
      );
    });

    test('a different key is a new message, not an update', () {
      final d = _decide(
        _n('1', key: 'new', body: 'other'),
        rows: [_n('1', key: 'old')],
      );
      expect(d.action, IngestAction.insert);
    });

    test('empty title and body are never folded', () {
      final d = _decide(
        _n('2', title: '', body: ''),
        rows: [_n('1', title: '', body: '')],
      );
      expect(d.action, IngestAction.insert);
    });

    test('the rows are not changed', () {
      final rows = [_n('1'), _n('3', pkg: 'x')];
      final before = List.of(rows);
      _decide(_n('2'), rows: rows);
      _decide(_n('1', key: 'k'), rows: rows);
      expect(rows, before);
    });
  });

  group('decide: snooze', () {
    test('a new row starts its snooze, whatever runs', () {
      final d = _decide(_n('1'), rules: [_rule(RuleAction.snooze, snooze: 15)]);
      expect(d.snoozeMinutes, 15);
      expect(d.snoozeNowMs, _wallMs);
      expect(d.snoozeUntilMs, _wallMs + 15 * 60000);
      expect(d.restartRunningSnooze, isTrue);
    });

    test('an update or a fold keeps a running snooze (flag false)', () {
      final rules = [_rule(RuleAction.snooze, snooze: 15)];
      final up = _decide(
        _n('1', key: 'k'),
        rows: [_n('1', key: 'k')],
        rules: rules,
      );
      expect(up.action, IngestAction.update);
      expect(up.snoozeMinutes, 15);
      expect(up.restartRunningSnooze, isFalse);
      final fold = _decide(_n('2'), rows: [_n('1')], rules: rules);
      expect(fold.action, IngestAction.fold);
      expect(fold.snoozeUntilMs, _wallMs + 15 * 60000);
      expect(fold.restartRunningSnooze, isFalse);
    });

    test('the longest snooze wins', () {
      final d = _decide(
        _n('1'),
        rules: [
          _rule(RuleAction.snooze, snooze: 5),
          _rule(RuleAction.snooze, snooze: 30),
          _rule(RuleAction.snooze, snooze: 10),
        ],
      );
      expect(d.snoozeMinutes, 30);
      expect(d.snoozeUntilMs, _wallMs + 30 * 60000);
    });

    test('a snooze of zero minutes is no snooze', () {
      final d = _decide(_n('1'), rules: [_rule(RuleAction.snooze, snooze: 0)]);
      expect(d.snoozeMinutes, isNull);
    });

    test('no snooze rule: the snooze is cleared (null)', () {
      expect(_decide(_n('1')).snoozeMinutes, isNull);
    });

    test('the snooze is judged on a replayed post with the real clock', () {
      final d = _decide(
        _n('1', sec: -7200, fromQueue: true),
        rules: [_rule(RuleAction.snooze, snooze: 1)],
      );
      expect(d.snoozeUntilMs, _wallMs + 60000);
    });
  });

  group('decide: quiet hours hold', () {
    final night = DateTime(2026, 1, 1, 23);
    final windowEnd = DateTime(2026, 1, 2, 7);
    const low = {'com.chat'};

    test('a low priority app is held until the window ends', () {
      final d = _decide(
        _n('1', at: night),
        quiet: _quiet,
        low: low,
        now: night,
      );
      expect(d.action, IngestAction.insert);
      expect(d.holdEnd, windowEnd);
    });

    test('the hold is judged on updates and folds too', () {
      final up = _decide(
        _n('1', at: night, key: 'k'),
        rows: [_n('1', at: night, key: 'k', sec: -5)],
        quiet: _quiet,
        low: low,
        now: night,
      );
      expect(up.action, IngestAction.update);
      expect(up.holdEnd, windowEnd);
      final fold = _decide(
        _n('2', at: night),
        rows: [_n('1', at: night)],
        quiet: _quiet,
        low: low,
        now: night,
      );
      expect(fold.action, IngestAction.fold);
      expect(fold.holdEnd, windowEnd);
    });

    test('an important rule lifts the hold, with or without a snooze', () {
      final d = _decide(
        _n('1', at: night),
        rules: [
          _rule(RuleAction.important),
          _rule(RuleAction.snooze, snooze: 5),
        ],
        quiet: _quiet,
        low: low,
        now: night,
      );
      expect(d.holdEnd, isNull);
      expect(d.snoozeMinutes, 5);
    });

    test('with rules off the post is not important', () {
      final d = _decide(
        _n('1', at: night),
        rules: [_rule(RuleAction.important)],
        applyRules: false,
        quiet: _quiet,
        low: low,
        now: night,
      );
      expect(d.holdEnd, windowEnd);
    });

    test('a snooze and a hold can both apply', () {
      final d = _decide(
        _n('1', at: night),
        rules: [_rule(RuleAction.snooze, snooze: 20)],
        quiet: _quiet,
        low: low,
        now: night,
      );
      expect(d.snoozeMinutes, 20);
      expect(d.holdEnd, windowEnd);
    });

    test('not held: other app, no window, window over', () {
      expect(
        _decide(
          _n('1', at: night),
          quiet: _quiet,
          low: {'x'},
          now: night,
        ).holdEnd,
        isNull,
      );
      expect(_decide(_n('1', at: night), low: low, now: night).holdEnd, isNull);
      expect(
        _decide(
          _n('1', at: DateTime(2026, 1, 2, 2)),
          quiet: _quiet,
          low: low,
          now: windowEnd,
        ).holdEnd,
        isNull,
      );
    });

    test('an ignored post is never held', () {
      final d = _decide(
        _n('1', at: night),
        rules: [_rule(RuleAction.ignore)],
        quiet: _quiet,
        low: low,
        now: night,
      );
      expect(d.holdEnd, isNull);
    });
  });

  group('decide: empty fields', () {
    test('empty strings and null fields still get a decision', () {
      final p = AppNotification(
        id: '',
        packageName: '',
        appName: '',
        title: '',
        body: '',
        timestamp: _t0,
      );
      expect(_decide(p).action, IngestAction.insert);
      expect(_decide(p, rows: [p]).action, IngestAction.update);
      expect(
        _decide(p, rules: [_rule(RuleAction.ignore)]).action,
        IngestAction.ignore,
      );
    });

    test('a post with no channel repeats a row with no channel', () {
      final d = _decide(_n('2', channel: null), rows: [_n('1', channel: null)]);
      expect(d.action, IngestAction.fold);
    });
  });
}

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../models/blocked_entry.dart' show BlockedEntry, BlockedReason;
import '../models/notification_model.dart' show AppNotification;
import '../models/rule_model.dart' show Rule;
import 'backup_importer.dart' show RuleMergeCounts;
import 'backup_service.dart' show BackupContents, BackupService;
import 'blocked_log_store.dart' show BlockedLogStore;
import 'ingest_pipeline.dart' show IngestPipeline;
import 'rule_engine.dart' show StoredRule, firstIgnoringRule;
import 'rule_store.dart' show RuleStore;

/// What [NotificationProvider.turnOffRuleFor] did.
class StopBlockingResult {
  const StopBlockingResult({
    required this.ruleFound,
    this.wasEnabled = false,
    required this.othersStillMatch,
    required this.removed,
  });

  /// False when the rule no longer exists.
  final bool ruleFound;

  /// False when the rule was already off.
  final bool wasEnabled;

  /// Another enabled ignore rule would still hide the same notification.
  final bool othersStillMatch;

  /// How many log entries were removed.
  final int removed;
}

/// Owns the user's rules: the list in memory, the one-at-a-time change queue,
/// saving to the [RuleStore], and the blocked-by-rule log. A plain object: the
/// provider builds it and delegates to it.
class RulesController {
  RulesController({
    required RuleStore ruleStore,
    required BlockedLogStore blockedLog,
    required DateTime Function() clock,
    required void Function() onChanged,
    required Future<void> Function(Future<void> Function() task) track,
    Future<bool> Function(List<StoredRule> rules)? mirror,
    void Function()? markStale,
    List<Duration> mirrorRetryDelays = defaultMirrorRetryDelays,
  }) : _ruleStore = ruleStore,
       _blockedLog = blockedLog,
       _clock = clock,
       _onChanged = onChanged,
       _track = track,
       _mirror = mirror,
       _markStale = markStale,
       _retryDelays = mirrorRetryDelays;

  /// Waits between the automatic retries of a failed hand-over. After the last
  /// one the controller stays dirty and the next [retryMirror] (the app
  /// resuming) tries again.
  static const List<Duration> defaultMirrorRetryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 10),
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  final RuleStore _ruleStore;
  final BlockedLogStore _blockedLog;
  final DateTime Function() _clock;
  final void Function() _onChanged;

  /// Runs a background write the owner keeps track of (see the provider's
  /// `_tracked`).
  final Future<void> Function(Future<void> Function() task) _track;

  /// Hands the rules to the Android side every time they are read or changed,
  /// so the listener can tell what the app would keep while the app is closed.
  /// It answers whether the native side read them. It never throws here: a
  /// failed hand-over must not undo a rule change, and it is not waited for, so
  /// a slow channel cannot hold up the rule queue (calls on one channel reach
  /// the native side in the order they were made).
  final Future<bool> Function(List<StoredRule> rules)? _mirror;

  /// Called before a rule change is saved: the native copy is out of date from
  /// here until a hand-over succeeds, and the listener must not trust it.
  final void Function()? _markStale;
  final List<Duration> _retryDelays;

  int _commitsInFlight = 0;
  int _mirrorGen = 0;
  bool _mirrorDirty = false;
  int _retryAttempt = 0;
  Timer? _retryTimer;
  bool _disposed = false;

  /// True while the native copy of the rules is not known to be current: a
  /// hand-over is in flight or failed.
  bool get mirrorDirty => _mirrorDirty;

  /// Tries again when the last hand-over did not succeed. Called when the app
  /// resumes.
  void retryMirror() {
    if (!_mirrorDirty || _disposed) return;
    // A change is being saved: its own hand-over follows, and a push of the old
    // rules now would clear the native pending mark too early.
    if (_commitsInFlight > 0) return;
    _pushMirror(_rules);
  }

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  List<StoredRule> _rules = [];

  /// The current rules, newest first. The live list: callers must not change
  /// it.
  List<StoredRule> get rules => _rules;

  Future<void> _ruleTail = Future<void>.value();

  /// Reads the saved rules. Inside the queue so a stale read cannot overwrite
  /// a change.
  Future<void> load() async {
    await enqueue(() async {
      _rules = await _ruleStore.load();
      _pushMirror(_rules);
    });
  }

  void _pushMirror(List<StoredRule> rules) {
    final mirror = _mirror;
    if (mirror == null || _disposed) return;
    final gen = ++_mirrorGen;
    _retryTimer?.cancel();
    _retryTimer = null;
    _mirrorDirty = true;
    unawaited(() async {
      var ok = false;
      try {
        ok = await mirror(rules);
      } catch (e) {
        debugPrint('RulesController: could not mirror the rules: $e');
      }
      // A newer hand-over has taken over; its result counts.
      if (gen != _mirrorGen || _disposed) return;
      if (ok) {
        _mirrorDirty = false;
        _retryAttempt = 0;
      } else if (_retryAttempt < _retryDelays.length) {
        _retryTimer = Timer(_retryDelays[_retryAttempt++], () {
          _retryTimer = null;
          retryMirror();
        });
      }
    }());
  }

  /// Runs rule changes one at a time. Each task reads the current rules when
  /// it starts, saves, and only then assigns, so no change is lost to another
  /// one that ran while a save was waiting. A failed task does not stop the
  /// queue.
  Future<T> enqueue<T>(Future<T> Function() task) {
    final run = _ruleTail.then((_) => task());
    _ruleTail = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  /// Saves [next], then makes it the current list. Memory is untouched when
  /// the save throws.
  Future<void> commit(List<StoredRule> next) async {
    _commitsInFlight++;
    try {
      _markStale?.call();
    } catch (e) {
      debugPrint('RulesController: could not mark the mirror stale: $e');
    }
    try {
      await _ruleStore.save(next);
    } catch (_) {
      // Nothing changed: make the native copy current again, so the mark set
      // above does not stay.
      _commitsInFlight--;
      _pushMirror(_rules);
      rethrow;
    }
    _commitsInFlight--;
    _rules = next;
    _onChanged();
    _pushMirror(next);
  }

  /// Adds a rule. Returns false when the limit is reached (extra rules would be
  /// dropped from disk on the next start).
  Future<bool> add(Rule rule) => enqueue(() async {
    if (_rules.length >= RuleStore.maxRules) return false;
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    await commit([StoredRule(id: id, rule: rule), ..._rules]);
    return true;
  });

  /// Replaces the rule with [id], keeping its place in the list and its
  /// enabled switch. Returns false when no rule has that id.
  Future<bool> update(String id, Rule rule) => enqueue(() async {
    if (!_rules.any((r) => r.id == id)) return false;
    await commit([
      for (final r in _rules)
        r.id == id ? StoredRule(id: id, rule: rule, enabled: r.enabled) : r,
    ]);
    return true;
  });

  Future<void> remove(String id) =>
      enqueue(() => commit(_rules.where((r) => r.id != id).toList()));

  Future<void> setEnabled(String id, bool enabled) => enqueue(
    () => commit([
      for (final r in _rules) r.id == id ? r.copyWith(enabled: enabled) : r,
    ]),
  );

  /// The rules part of a backup import (see `BackupImporter.run`): adds the
  /// file's rules in one queued step, newest first, skipping identical rules
  /// and stopping at the rule limit. Ids from the file are never reused.
  Future<RuleMergeCounts> mergeBackup(BackupContents contents) async {
    var rulesAdded = 0;
    var rulesPresent = 0;
    var rulesSkipped = contents.skippedRules;
    if (contents.rules.isNotEmpty) {
      await enqueue(() async {
        final known = {for (final r in _rules) BackupService.ruleKey(r)};
        final ids = {for (final r in _rules) r.id};
        final newRules = <StoredRule>[];
        var next = DateTime.now().microsecondsSinceEpoch;
        for (final r in contents.rules) {
          if (!known.add(BackupService.ruleKey(r))) {
            rulesPresent++;
          } else if (_rules.length + newRules.length >= RuleStore.maxRules) {
            rulesSkipped++;
          } else {
            // Ids from another phone may clash with ours: always mint a new one.
            while (!ids.add('${++next}')) {}
            newRules.add(
              StoredRule(id: '$next', rule: r.rule, enabled: r.enabled),
            );
          }
        }
        if (newRules.isNotEmpty) {
          final updated = [...newRules.reversed, ..._rules];
          await commit(updated);
          rulesAdded = newRules.length;
        }
      });
    }
    return (added: rulesAdded, present: rulesPresent, skipped: rulesSkipped);
  }

  /// Notes a rule-ignored notification in the blocked log. It does not wait for
  /// the write and never throws: the log is best effort and must not slow or
  /// stop capture.
  void logBlockedByRule(AppNotification notification) {
    final now = DateTime.now();
    // Judged at the same time as the decision to ignore it: a replayed post
    // matched its rule's hours at the time it was posted.
    final stored = firstIgnoringRule(
      _rules,
      notification,
      IngestPipeline.ruleTime(notification, _clock()),
    );
    // No matching rule to name: nothing honest to log.
    if (stored == null) return;
    try {
      unawaited(
        _track(
          () => _blockedLog
              .add(
                BlockedEntry.fromNotification(
                  notification,
                  reason: BlockedReason.rule,
                  blockedAt: now,
                  ruleId: stored.id,
                  ruleName: stored.rule.name,
                ),
                now: now,
              )
              .catchError((Object e) {
                debugPrint(
                  'NotificationProvider: could not write blocked log: $e',
                );
              }),
        ),
      );
    } catch (e) {
      debugPrint('NotificationProvider: could not write blocked log: $e');
    }
  }

  /// Turns off the rule that hid [entry], so the change can be undone from the
  /// Rules screen, then removes every log entry of that rule.
  Future<StopBlockingResult> turnOffRuleFor(BlockedEntry entry) async {
    final ruleId = entry.ruleId;
    final now = DateTime.now();
    StoredRule? rule;
    for (final r in _rules) {
      if (r.id == ruleId) rule = r;
    }
    if (rule == null) {
      final removed = await _blockedLog.removeWhere((e) => e.ruleId == ruleId);
      return StopBlockingResult(
        ruleFound: false,
        othersStillMatch: false,
        removed: removed,
      );
    }
    final wasEnabled = rule.enabled;
    if (wasEnabled) await setEnabled(rule.id, false);
    final othersStillMatch =
        firstIgnoringRule(
          _rules.where((r) => r.id != rule!.id),
          entry.toNotification(),
          now,
        ) !=
        null;
    final removed = await _blockedLog.removeWhere((e) => e.ruleId == ruleId);
    return StopBlockingResult(
      ruleFound: true,
      wasEnabled: wasEnabled,
      othersStillMatch: othersStillMatch,
      removed: removed,
    );
  }
}

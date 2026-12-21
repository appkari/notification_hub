import '../models/notification_model.dart' show AppNotification;
import '../utils/quiet_hours.dart' show QuietHoursConfig, quietWindowEnd;
import 'rule_engine.dart' show RuleOutcome, StoredRule, evaluateRules;

/// What to do with one captured post.
enum IngestAction {
  /// A rule says not to keep it. [IngestDecision.index] is the stored row it
  /// is the live update of, which must go too, or -1.
  ignore,

  /// A late, older copy of a row already shown: nothing to store, but its tray
  /// key joins the row at [IngestDecision.index].
  lateRepeat,

  /// A replayed post older than the stored row it updates: nothing to do.
  staleReplay,

  /// The same message under a new id: it takes over the row at
  /// [IngestDecision.index].
  fold,

  /// The live update of the row at [IngestDecision.index], in place.
  update,

  /// A new message: a row of its own, at the top.
  insert,
}

/// The write [IngestPipeline.decide] asks for. Immutable; the provider carries
/// it out.
class IngestDecision {
  const IngestDecision._(
    this.action, {
    this.index = -1,
    this.snoozeMinutes,
    this.snoozeNowMs = 0,
    this.snoozeUntilMs = 0,
    this.restartRunningSnooze = false,
    this.holdEnd,
  });

  const IngestDecision.ignore(int index)
    : this._(IngestAction.ignore, index: index);

  const IngestDecision.lateRepeat(int index)
    : this._(IngestAction.lateRepeat, index: index);

  const IngestDecision.staleReplay(int index)
    : this._(IngestAction.staleReplay, index: index);

  final IngestAction action;

  /// The row in the list of active rows that the action is about, else -1.
  final int index;

  /// The snooze the rules ask for, in minutes. Null: no snooze, and one running
  /// on the row must be cleared. Only set for fold, update and insert.
  final int? snoozeMinutes;

  /// The wall clock (epoch ms) the snooze was judged at: a running snooze that
  /// ends at or before it counts as over.
  final int snoozeNowMs;

  /// When the snooze ends (epoch ms), if it is started.
  final int snoozeUntilMs;

  /// True for a new row: its snooze always starts. False for a fold or an
  /// update: a snooze already running on the row keeps its deadline.
  final bool restartRunningSnooze;

  /// The end of the quiet-hours window that holds the post, or null when it is
  /// not held (so a hold left on the row must be cleared). Only set for fold,
  /// update and insert.
  final DateTime? holdEnd;

  /// Whether the app keeps the post (stored, updated or folded). False when a
  /// rule ignored it, so the caller leaves it in the tray.
  bool get kept => action != IngestAction.ignore;
}

/// The decision part of capture: rules, then repeat folding, then snooze, then
/// the quiet-hours hold. Pure and synchronous: it reads the rows, never changes
/// them, touches no store, plugin or clock, and returns the write to make.
class IngestPipeline {
  const IngestPipeline._();

  /// The active row that [n] is the live update of, or -1. The same package and
  /// id and, when [n] has a tray key, the same key; the newest such row wins
  /// (the first one on a tie).
  static int liveIndex(List<AppNotification> rows, AppNotification n) {
    var best = -1;
    for (var i = 0; i < rows.length; i++) {
      final e = rows[i];
      if (e.packageName != n.packageName || e.id != n.id) continue;
      if (n.key != null && e.key != n.key) continue;
      if (best == -1 || e.timestamp.isAfter(rows[best].timestamp)) {
        best = i;
      }
    }
    return best;
  }

  /// The newest active row that [n] repeats: same app, channel, title and
  /// text, a different id, posted within [window]. -1 when folding is off, when
  /// the text is empty, or when nothing matches. The first one wins a tie.
  static int repeatIndex(
    List<AppNotification> rows,
    AppNotification n, {
    required bool collapseRepeats,
    required Duration window,
  }) {
    if (!collapseRepeats || (n.title.isEmpty && n.body.isEmpty)) return -1;
    var best = -1;
    for (var i = 0; i < rows.length; i++) {
      final e = rows[i];
      if (e.isRemoved ||
          e.packageName != n.packageName ||
          e.id == n.id ||
          e.channelId != n.channelId ||
          e.title != n.title ||
          e.body != n.body) {
        continue;
      }
      if (n.timestamp.difference(e.timestamp).abs() > window) continue;
      if (best == -1 || e.timestamp.isAfter(rows[best].timestamp)) {
        best = i;
      }
    }
    return best;
  }

  /// The time a rule's hours are judged at. A replayed event (from the Android
  /// queue) is judged at the time it was posted, never in the future; a live
  /// one at [now].
  static DateTime ruleTime(AppNotification n, DateTime now) {
    if (!n.fromQueue) return now;
    return n.timestamp.isAfter(now) ? now : n.timestamp;
  }

  /// The end of the window that holds [n] now, or null when [n] is not held.
  /// The time of posting decides, not the time of processing; a window that has
  /// already ended holds nothing.
  static DateTime? holdEnd(
    AppNotification n, {
    required bool important,
    required QuietHoursConfig quiet,
    required Set<String> lowPriorityApps,
    required DateTime now,
  }) {
    if (important) return null;
    if (!quiet.hasWindow || !lowPriorityApps.contains(n.packageName)) {
      return null;
    }
    final at = n.timestamp.isAfter(now) ? now : n.timestamp;
    final end = quietWindowEnd(quiet, at);
    if (end == null || !end.isAfter(now)) return null;
    return end;
  }

  /// Decides what to do with [post], given the active [rows] (newest first, as
  /// the provider keeps them).
  ///
  /// The order of the checks is part of the behavior: the live update row, the
  /// rules (ignore wins), repeat folding (not for an update), a late copy or a
  /// stale replay, then the snooze and the hold of what is stored.
  ///
  /// [now] is the provider's clock (rule hours and quiet hours); [wallNowMs] is
  /// the real wall clock in epoch ms (snooze deadlines).
  static IngestDecision decide({
    required AppNotification post,
    required List<AppNotification> rows,
    required List<StoredRule> rules,
    required bool applyRules,
    required bool collapseRepeats,
    required Duration repeatWindow,
    required QuietHoursConfig quiet,
    required Set<String> lowPriorityApps,
    required DateTime now,
    required int wallNowMs,
  }) {
    final existingIdx = liveIndex(rows, post);
    final isUpdate = existingIdx != -1;
    // Updates are checked too: the new text may match a rule the old one did
    // not. With no rules there is nothing to check.
    final outcome =
        !applyRules || rules.isEmpty
            ? RuleOutcome.none
            : evaluateRules(rules, post, ruleTime(post, now));
    if (outcome.ignore) return IngestDecision.ignore(existingIdx);

    final repeatIdx =
        isUpdate
            ? -1
            : repeatIndex(
              rows,
              post,
              collapseRepeats: collapseRepeats,
              window: repeatWindow,
            );
    final IngestAction action;
    final int index;
    if (repeatIdx != -1) {
      if (post.timestamp.isBefore(rows[repeatIdx].timestamp)) {
        return IngestDecision.lateRepeat(repeatIdx);
      }
      action = IngestAction.fold;
      index = repeatIdx;
    } else if (isUpdate) {
      if (post.fromQueue &&
          post.timestamp.isBefore(rows[existingIdx].timestamp)) {
        return IngestDecision.staleReplay(existingIdx);
      }
      action = IngestAction.update;
      index = existingIdx;
    } else {
      action = IngestAction.insert;
      index = -1;
    }

    final snooze = outcome.snoozeMinutes;
    return IngestDecision._(
      action,
      index: index,
      snoozeMinutes: snooze,
      snoozeNowMs: wallNowMs,
      snoozeUntilMs: snooze == null ? 0 : wallNowMs + snooze * 60000,
      restartRunningSnooze: action == IngestAction.insert,
      holdEnd: holdEnd(
        post,
        important: outcome.important,
        quiet: quiet,
        lowPriorityApps: lowPriorityApps,
        now: now,
      ),
    );
  }
}

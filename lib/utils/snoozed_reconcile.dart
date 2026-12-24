import 'dart:convert' show jsonEncode;

import '../models/notification_model.dart'
    show SnoozedNotification, TraySnapshot;

/// How long after the app snoozed something an entry Android does not list yet
/// is still shown: Android may be slow to report it, or may never report
/// snoozes made through this listener.
const Duration snoozeListingGrace = Duration(minutes: 2);

/// The longest snooze the app offers is 7 days. A record whose return time is
/// further away than this is not trusted.
const Duration maxSnoozeSpan = Duration(days: 8);

/// The snoozed notifications to show, judged against what Android reports.
///
/// [stored] is the app's own record of what it snoozed and until when. Android
/// can report an empty or partial list for a moment (the listener just
/// reconnected, vendor quirks), so a missing entry never deletes the record.
/// An entry leaves the record only when its time has passed or its key is back
/// in the notification bar. When Android reports its snoozed list
/// ([TraySnapshot.snoozed]):
/// - a stored entry Android does not list is shown while it is younger than
///   [snoozeListingGrace]; after that it is hidden from the view but kept in
///   the record, so it shows again once Android lists it (a record without a
///   snooze time counts as older);
/// - something Android reports as snoozed that the app has no record of is
///   shown without a return time;
/// - a stored entry whose time has passed but that Android still reports as
///   snoozed is shown without a return time;
/// - an entry whose key is back in the notification bar is dropped.
///
/// When Android does not report its list, every entry in the record whose time
/// is in the future and that is not in the notification bar is shown. Limit:
/// an entry un-snoozed in the Android UI while the app was closed is still
/// shown until its time passes, because Android cannot be asked.
///
/// [persist] is what to save as the app's record: only entries with a return
/// time in the future (at most [maxSnoozeSpan] away) that are not back in the
/// bar.
({List<SnoozedNotification> shown, List<SnoozedNotification> persist})
reconcileSnoozed({
  required List<SnoozedNotification> stored,
  required TraySnapshot snapshot,
  required DateTime now,
  bool Function(String packageName)? ignorePackage,
}) {
  final activeKeys = snapshot.items.map((n) => n.key).toSet();
  bool isLive(SnoozedNotification s) {
    final until = s.until;
    return until != null &&
        until.isAfter(now) &&
        !until.isAfter(now.add(maxSnoozeSpan));
  }

  bool isYoung(SnoozedNotification s) {
    final at = s.snoozedAt;
    return at != null && now.difference(at) < snoozeListingGrace;
  }

  final persist =
      stored.where((s) => isLive(s) && !activeKeys.contains(s.key)).toList();

  final real = snapshot.snoozed;
  if (real == null) return (shown: persist, persist: persist);

  final reported = {
    for (final n in real)
      if (!activeKeys.contains(n.key) &&
          !(ignorePackage?.call(n.packageName) ?? false))
        n.key: n,
  };
  final storedKeys = {for (final s in stored) s.key};

  final shown = <SnoozedNotification>[];
  for (final s in stored) {
    if (activeKeys.contains(s.key)) continue;
    if (!reported.containsKey(s.key)) {
      if (isLive(s) && isYoung(s)) shown.add(s);
      continue;
    }
    // Time has passed but Android still holds it: keep it, time unknown.
    shown.add(isLive(s) ? s : s.withoutUntil());
  }
  for (final n in reported.values) {
    // Snoozed elsewhere: list it only if it is a persistent one.
    if (storedKeys.contains(n.key) || !n.isOngoing) continue;
    shown.add(SnoozedNotification.from(n, null));
  }
  return (shown: shown, persist: persist);
}

/// Whether both lists hold the same entries in full, return times included.
bool sameSnoozedEntries(
  List<SnoozedNotification> a,
  List<SnoozedNotification> b,
) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (jsonEncode(a[i].toJson()) != jsonEncode(b[i].toJson())) return false;
  }
  return true;
}

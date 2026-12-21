import '../models/notification_model.dart'
    show SnoozedNotification, TraySnapshot;

/// The snoozed notifications to show, judged against what Android reports.
///
/// [stored] is the app's own record of what it snoozed and until when. Android
/// can report an empty or partial list for a moment (the listener just
/// reconnected, vendor quirks), so a missing entry never deletes the record.
/// An entry leaves the record only when its time has passed or its key is back
/// in the notification bar. When Android reports its snoozed list
/// ([TraySnapshot.snoozed]):
/// - a stored entry Android does not list is hidden from the view but kept in
///   the record, so it shows again once Android lists it;
/// - something Android reports as snoozed that the app has no record of is
///   shown without a return time;
/// - a stored entry whose time has passed but that Android still reports as
///   snoozed is shown without a return time;
/// - an entry whose key is back in the notification bar is dropped.
///
/// When Android does not report its list, every entry in the record is shown
/// until its time passes or it is posted again.
///
/// [persist] is what to save as the app's record: only entries with a return
/// time in the future that are not back in the bar.
({List<SnoozedNotification> shown, List<SnoozedNotification> persist})
reconcileSnoozed({
  required List<SnoozedNotification> stored,
  required TraySnapshot snapshot,
  required DateTime now,
  bool Function(String packageName)? ignorePackage,
}) {
  final activeKeys = snapshot.items.map((n) => n.key).toSet();
  bool isLive(SnoozedNotification s) => s.until?.isAfter(now) ?? false;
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
    if (activeKeys.contains(s.key) || !reported.containsKey(s.key)) continue;
    // Time has passed but Android still holds it: keep it, time unknown.
    shown.add(isLive(s) ? s : s.withoutUntil());
  }
  for (final n in reported.values) {
    if (storedKeys.contains(n.key)) continue;
    shown.add(SnoozedNotification.from(n, null));
  }
  return (shown: shown, persist: persist);
}

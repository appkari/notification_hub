import '../models/notification_model.dart'
    show SnoozedNotification, TraySnapshot;

/// The snoozed notifications to show, judged against what Android reports.
///
/// [stored] is the app's own record of what it snoozed and until when. When
/// Android reports its snoozed list ([TraySnapshot.snoozed]):
/// - a stored entry Android no longer reports as snoozed is dropped;
/// - something Android reports as snoozed that the app has no record of is
///   shown without a return time;
/// - a stored entry whose time has passed but that Android still reports as
///   snoozed is shown without a return time;
/// - an entry whose key is back in the notification bar is dropped.
/// [justSnoozed] are keys the app snoozed a moment ago and Android may not list
/// yet; they are kept as stored.
///
/// When Android does not report its list, the old rule applies: keep an entry
/// until its time passes or it is posted again.
///
/// [persist] is what to save as the app's record: only entries with a return
/// time, since Android does not tell the app when one returns.
({List<SnoozedNotification> shown, List<SnoozedNotification> persist})
reconcileSnoozed({
  required List<SnoozedNotification> stored,
  required TraySnapshot snapshot,
  required DateTime now,
  Set<String> justSnoozed = const {},
  bool Function(String packageName)? ignorePackage,
}) {
  final activeKeys = snapshot.items.map((n) => n.key).toSet();
  final real = snapshot.snoozed;
  if (real == null) {
    final kept =
        stored
            .where(
              (s) =>
                  (s.until?.isAfter(now) ?? false) &&
                  !activeKeys.contains(s.key),
            )
            .toList();
    return (shown: kept, persist: kept);
  }

  final reported = {
    for (final n in real)
      if (!activeKeys.contains(n.key) &&
          !(ignorePackage?.call(n.packageName) ?? false))
        n.key: n,
  };
  final storedByKey = {for (final s in stored) s.key: s};

  final shown = <SnoozedNotification>[];
  final persist = <SnoozedNotification>[];
  for (final s in stored) {
    if (activeKeys.contains(s.key)) continue;
    final until = s.until;
    final live = until != null && until.isAfter(now);
    if (reported.containsKey(s.key)) {
      if (live) {
        shown.add(s);
        persist.add(s);
      } else {
        // Time has passed but Android still holds it: keep it, time unknown.
        shown.add(s.withoutUntil());
      }
    } else if (justSnoozed.contains(s.key) && live) {
      shown.add(s);
      persist.add(s);
    }
  }
  for (final n in reported.values) {
    if (storedByKey.containsKey(n.key)) continue;
    shown.add(SnoozedNotification.from(n, null));
  }
  return (shown: shown, persist: persist);
}

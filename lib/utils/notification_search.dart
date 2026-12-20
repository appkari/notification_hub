import '../models/notification_model.dart' show AppNotification;
import 'message_masking.dart' show revealKeyFor;

/// Tells whether the body of a notification is hidden right now. The search
/// must not look into a hidden body: matching it would let anyone who holds
/// the phone probe the hidden text one query at a time.
typedef BodyMasked = bool Function(AppNotification n);

/// A [BodyMasked] for a privacy controller's `isMasked`, using the same key
/// the list rows use to hide and reveal a body. Null means nothing is hidden.
BodyMasked? bodyMaskedWith(bool Function(String key)? isMasked) =>
    isMasked == null
        ? null
        : (n) => isMasked(revealKeyFor(n.packageName, n.id, n.body));

/// True when every word of [query] appears in the notification's title, body,
/// app name or channel name, ignoring case. An empty query matches everything.
/// The body is left out when [bodyMasked] says it is hidden.
bool notificationMatches(
  AppNotification n,
  String query, {
  BodyMasked? bodyMasked,
}) {
  final terms =
      query
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .toList();
  if (terms.isEmpty) return true;
  final haystack =
      [
        n.title,
        if (bodyMasked == null || !bodyMasked(n)) n.body,
        n.appName,
        n.channelName ?? '',
        n.channelId ?? '',
      ].join('\n').toLowerCase();
  return terms.every(haystack.contains);
}

/// Keeps only the notifications in [groups] that match [query], dropping apps
/// left with none. Order of apps and of notifications within each is kept.
/// An empty (or blank) query returns [groups] unchanged.
Map<String, List<AppNotification>> filterGroupedNotifications(
  Map<String, List<AppNotification>> groups,
  String query, {
  BodyMasked? bodyMasked,
}) {
  if (query.trim().isEmpty) return groups;
  final result = <String, List<AppNotification>>{};
  groups.forEach((package, items) {
    final matches =
        items
            .where((n) => notificationMatches(n, query, bodyMasked: bodyMasked))
            .toList();
    if (matches.isNotEmpty) result[package] = matches;
  });
  return result;
}

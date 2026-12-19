import '../models/notification_model.dart' show AppNotification;

/// True when every word of [query] appears in the notification's title, body,
/// app name or channel name, ignoring case. An empty query matches everything.
bool notificationMatches(AppNotification n, String query) {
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
        n.body,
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
  String query,
) {
  if (query.trim().isEmpty) return groups;
  final result = <String, List<AppNotification>>{};
  groups.forEach((package, items) {
    final matches = items.where((n) => notificationMatches(n, query)).toList();
    if (matches.isNotEmpty) result[package] = matches;
  });
  return result;
}

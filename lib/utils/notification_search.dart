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

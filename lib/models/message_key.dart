import 'notification_model.dart' show AppNotification;

/// What makes one stored message: its app, id, title, text and time.
///
/// An app may reuse an id for a new message, so package plus id is not enough.
/// Time is kept to the second because that is what the database stores; a live
/// notification has milliseconds, a stored one does not. The same key is used
/// to tell messages apart in history, bookmarks, exports and backup imports.
class MessageKey {
  const MessageKey({
    required this.packageName,
    required this.id,
    required this.title,
    required this.body,
    required this.timestamp,
  });

  factory MessageKey.of(AppNotification n) => MessageKey(
    packageName: n.packageName,
    id: n.id,
    title: n.title,
    body: n.body,
    timestamp: n.timestamp,
  );

  final String packageName;
  final String id;
  final String title;
  final String body;

  /// Reduced to whole seconds, like the database.
  final DateTime timestamp;

  /// Older versions gave a second message under the same package and id a
  /// derived id (`<id>~r<millis>`, with `_<n>` on a clash). The suffix is
  /// ignored when comparing, so a file imported by an older version is
  /// recognised and not added a second time.
  static final _derivedSuffix = RegExp(r'~r\d+(_\d+)?$');

  static String baseId(String id) => id.replaceFirst(_derivedSuffix, '');

  static int seconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

  /// Equal for the same message. Use it as a set or map key.
  String get dedupeKey =>
      '$packageName|${baseId(id)}\u0000$title\u0000$body\u0000${seconds(timestamp)}';

  /// The stored time, whole seconds.
  DateTime get storedTimestamp =>
      DateTime.fromMillisecondsSinceEpoch(seconds(timestamp) * 1000);
}

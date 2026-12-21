import 'package:drift/drift.dart' show Value;

// Row and companion types of the store seam (`NotificationStore`).
//
// Until schema 9 these were generated from two tables, `notifications` and
// `notification_history`. Schema 10 keeps one `messages` table, but the seam,
// the provider and the tests still talk in "an active row" and "a history
// row", so these plain classes keep that vocabulary. The icon is not a column
// of the row any more: the store joins it from `app_icons` on read and writes
// it there on insert.

/// An active message as read from the store.
class Notification {
  const Notification({
    required this.rowId,
    required this.id,
    required this.packageName,
    required this.appName,
    required this.title,
    required this.body,
    required this.timestamp,
    this.iconData,
    required this.isRemoved,
    this.key,
    required this.hasContentIntent,
    this.channelId,
    this.channelName,
    required this.saved,
    this.snoozedUntil,
    this.heldUntil,
  });

  final int rowId;
  final String id;
  final String packageName;
  final String appName;
  final String title;
  final String body;
  final DateTime timestamp;
  final String? iconData;
  final bool isRemoved;
  final String? key;
  final bool hasContentIntent;
  final String? channelId;
  final String? channelName;
  final bool saved;

  /// Epoch millis until which a snooze rule hides the row, or null.
  final int? snoozedUntil;

  /// Epoch millis until which quiet hours hold the row, or null.
  final int? heldUntil;
}

/// An archived message (history) as read from the store.
class NotificationHistoryData {
  const NotificationHistoryData({
    required this.rowId,
    required this.id,
    required this.packageName,
    required this.appName,
    required this.title,
    required this.body,
    required this.timestamp,
    this.iconData,
    required this.isRemoved,
    this.key,
    required this.hasContentIntent,
    this.channelId,
    this.channelName,
    this.archivedAt,
    required this.saved,
  });

  final int rowId;
  final String id;
  final String packageName;
  final String appName;
  final String title;
  final String body;
  final DateTime timestamp;
  final String? iconData;
  final bool isRemoved;
  final String? key;
  final bool hasContentIntent;
  final String? channelId;
  final String? channelName;

  /// When the entry was archived. Retention counts from here. Null only for
  /// rows that never had it; readers fall back to [timestamp].
  final DateTime? archivedAt;
  final bool saved;
}

/// Values for writing an active row. Absent values are not written.
class NotificationsCompanion {
  const NotificationsCompanion({
    this.rowId = const Value.absent(),
    this.id = const Value.absent(),
    this.packageName = const Value.absent(),
    this.appName = const Value.absent(),
    this.title = const Value.absent(),
    this.body = const Value.absent(),
    this.timestamp = const Value.absent(),
    this.iconData = const Value.absent(),
    this.isRemoved = const Value.absent(),
    this.key = const Value.absent(),
    this.hasContentIntent = const Value.absent(),
    this.channelId = const Value.absent(),
    this.channelName = const Value.absent(),
    this.saved = const Value.absent(),
  });

  NotificationsCompanion.insert({
    this.rowId = const Value.absent(),
    required String id,
    required String packageName,
    required String appName,
    required String title,
    required String body,
    required DateTime timestamp,
    this.iconData = const Value.absent(),
    this.isRemoved = const Value.absent(),
    this.key = const Value.absent(),
    this.hasContentIntent = const Value.absent(),
    this.channelId = const Value.absent(),
    this.channelName = const Value.absent(),
    this.saved = const Value.absent(),
  }) : id = Value(id),
       packageName = Value(packageName),
       appName = Value(appName),
       title = Value(title),
       body = Value(body),
       timestamp = Value(timestamp);

  final Value<int> rowId;
  final Value<String> id;
  final Value<String> packageName;
  final Value<String> appName;
  final Value<String> title;
  final Value<String> body;
  final Value<DateTime> timestamp;
  final Value<String?> iconData;
  final Value<bool> isRemoved;
  final Value<String?> key;
  final Value<bool> hasContentIntent;
  final Value<String?> channelId;
  final Value<String?> channelName;
  final Value<bool> saved;

  NotificationsCompanion copyWith({
    Value<int>? rowId,
    Value<String>? id,
    Value<String>? packageName,
    Value<String>? appName,
    Value<String>? title,
    Value<String>? body,
    Value<DateTime>? timestamp,
    Value<String?>? iconData,
    Value<bool>? isRemoved,
    Value<String?>? key,
    Value<bool>? hasContentIntent,
    Value<String?>? channelId,
    Value<String?>? channelName,
    Value<bool>? saved,
  }) => NotificationsCompanion(
    rowId: rowId ?? this.rowId,
    id: id ?? this.id,
    packageName: packageName ?? this.packageName,
    appName: appName ?? this.appName,
    title: title ?? this.title,
    body: body ?? this.body,
    timestamp: timestamp ?? this.timestamp,
    iconData: iconData ?? this.iconData,
    isRemoved: isRemoved ?? this.isRemoved,
    key: key ?? this.key,
    hasContentIntent: hasContentIntent ?? this.hasContentIntent,
    channelId: channelId ?? this.channelId,
    channelName: channelName ?? this.channelName,
    saved: saved ?? this.saved,
  );
}

/// Values for writing an archived row. Absent values are not written.
class NotificationHistoryCompanion {
  const NotificationHistoryCompanion({
    this.rowId = const Value.absent(),
    this.id = const Value.absent(),
    this.packageName = const Value.absent(),
    this.appName = const Value.absent(),
    this.title = const Value.absent(),
    this.body = const Value.absent(),
    this.timestamp = const Value.absent(),
    this.iconData = const Value.absent(),
    this.isRemoved = const Value.absent(),
    this.key = const Value.absent(),
    this.hasContentIntent = const Value.absent(),
    this.channelId = const Value.absent(),
    this.channelName = const Value.absent(),
    this.archivedAt = const Value.absent(),
    this.saved = const Value.absent(),
  });

  NotificationHistoryCompanion.insert({
    this.rowId = const Value.absent(),
    required String id,
    required String packageName,
    required String appName,
    required String title,
    required String body,
    required DateTime timestamp,
    this.iconData = const Value.absent(),
    this.isRemoved = const Value.absent(),
    this.key = const Value.absent(),
    this.hasContentIntent = const Value.absent(),
    this.channelId = const Value.absent(),
    this.channelName = const Value.absent(),
    this.archivedAt = const Value.absent(),
    this.saved = const Value.absent(),
  }) : id = Value(id),
       packageName = Value(packageName),
       appName = Value(appName),
       title = Value(title),
       body = Value(body),
       timestamp = Value(timestamp);

  /// The active row this entry comes from, when it is the archiving of one.
  /// The store then changes that row's state instead of adding another.
  final Value<int> rowId;
  final Value<String> id;
  final Value<String> packageName;
  final Value<String> appName;
  final Value<String> title;
  final Value<String> body;
  final Value<DateTime> timestamp;
  final Value<String?> iconData;
  final Value<bool> isRemoved;
  final Value<String?> key;
  final Value<bool> hasContentIntent;
  final Value<String?> channelId;
  final Value<String?> channelName;
  final Value<DateTime?> archivedAt;
  final Value<bool> saved;

  NotificationHistoryCompanion copyWith({
    Value<int>? rowId,
    Value<String>? id,
    Value<String>? packageName,
    Value<String>? appName,
    Value<String>? title,
    Value<String>? body,
    Value<DateTime>? timestamp,
    Value<String?>? iconData,
    Value<bool>? isRemoved,
    Value<String?>? key,
    Value<bool>? hasContentIntent,
    Value<String?>? channelId,
    Value<String?>? channelName,
    Value<DateTime?>? archivedAt,
    Value<bool>? saved,
  }) => NotificationHistoryCompanion(
    rowId: rowId ?? this.rowId,
    id: id ?? this.id,
    packageName: packageName ?? this.packageName,
    appName: appName ?? this.appName,
    title: title ?? this.title,
    body: body ?? this.body,
    timestamp: timestamp ?? this.timestamp,
    iconData: iconData ?? this.iconData,
    isRemoved: isRemoved ?? this.isRemoved,
    key: key ?? this.key,
    hasContentIntent: hasContentIntent ?? this.hasContentIntent,
    channelId: channelId ?? this.channelId,
    channelName: channelName ?? this.channelName,
    archivedAt: archivedAt ?? this.archivedAt,
    saved: saved ?? this.saved,
  );
}

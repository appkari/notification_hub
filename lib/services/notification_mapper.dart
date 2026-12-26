import 'package:drift/drift.dart' show Value;

import '../database/app_database.dart'
    show
        Notification,
        NotificationHistoryCompanion,
        NotificationHistoryData,
        NotificationsCompanion;
import '../models/notification_model.dart' show AppNotification;

/// Conversions between database rows and [AppNotification]. Plain Dart with no
/// state, so the provider and its collaborators (for example `BackupImporter`)
/// can share them as top-level functions or tear-offs.

/// An active row as an [AppNotification]. Keeps the row's identity.
AppNotification fromDbNotification(Notification n) => AppNotification(
  id: n.id,
  packageName: n.packageName,
  appName: n.appName,
  title: n.title,
  body: n.body,
  timestamp: n.timestamp,
  iconData: n.iconData,
  isRemoved: n.isRemoved,
  key: n.key,
  hasContentIntent: n.hasContentIntent,
  channelId: n.channelId,
  channelName: n.channelName,
  saved: n.saved,
  rowId: n.rowId,
);

/// A history row as an [AppNotification]. It keeps the row id, which is how an
/// ended snooze finds its row again after it was dismissed.
AppNotification fromDbNotificationHistory(NotificationHistoryData n) =>
    AppNotification(
      id: n.id,
      packageName: n.packageName,
      appName: n.appName,
      title: n.title,
      body: n.body,
      timestamp: n.timestamp,
      iconData: n.iconData,
      isRemoved: n.isRemoved,
      key: n.key,
      hasContentIntent: n.hasContentIntent,
      channelId: n.channelId,
      channelName: n.channelName,
      saved: n.saved,
      rowId: n.rowId,
    );

/// The active row to write for [notification]. The row id is absent when the
/// notification has none, so the database assigns one.
NotificationsCompanion toDbNotification(AppNotification notification) {
  final rowId = notification.rowId;
  return NotificationsCompanion(
    rowId: rowId == null ? const Value.absent() : Value(rowId),
    id: Value(notification.id),
    packageName: Value(notification.packageName),
    appName: Value(notification.appName),
    title: Value(notification.title),
    body: Value(notification.body),
    timestamp: Value(notification.timestamp),
    iconData: Value(notification.iconData),
    isRemoved: Value(notification.isRemoved),
    key: Value(notification.key),
    hasContentIntent: Value(notification.hasContentIntent),
    channelId: Value(notification.channelId),
    channelName: Value(notification.channelName),
    saved: savedValue(notification),
  );
}

// Absent when false: an upsert of a fresh copy of the same notification must
// not clear a bookmark that is already stored.
Value<bool> savedValue(AppNotification n) =>
    n.saved ? const Value(true) : const Value.absent();

/// The history row to write for [notification]. [archivedAt] defaults to now.
NotificationHistoryCompanion toDbHistory(
  AppNotification notification, {
  DateTime? archivedAt,
}) {
  final rowId = notification.rowId;
  return NotificationHistoryCompanion(
    // The active row this archives; the store changes that row's state.
    rowId: rowId == null ? const Value.absent() : Value(rowId),
    id: Value(notification.id),
    packageName: Value(notification.packageName),
    appName: Value(notification.appName),
    title: Value(notification.title),
    body: Value(notification.body),
    timestamp: Value(notification.timestamp),
    iconData: Value(notification.iconData),
    isRemoved: Value(notification.isRemoved),
    key: Value(notification.key),
    hasContentIntent: Value(notification.hasContentIntent),
    channelId: Value(notification.channelId),
    channelName: Value(notification.channelName),
    saved: savedValue(notification),
    archivedAt: Value(archivedAt ?? DateTime.now()),
  );
}

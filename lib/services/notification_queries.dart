import '../models/notification_model.dart'
    show AppNotification, NotificationChannelInfo;

/// Read-only views over lists of notifications: grouping, channel names and the
/// exclusion check. Plain Dart; the provider passes in its lists and settings.

/// The visible, not removed notifications of one page, grouped by package.
/// Each group is newest first. [visible] is read once, in order.
Map<String, List<AppNotification>> notificationsByApp(
  Iterable<AppNotification> visible, {
  required int page,
  required int pageSize,
}) {
  final groupedNotifications = <String, List<AppNotification>>{};
  final startIndex = page * pageSize;

  final paginatedNotifications = visible
      .where((n) => !n.isRemoved)
      .skip(startIndex)
      .take(pageSize);

  for (final notification in paginatedNotifications) {
    groupedNotifications
        .putIfAbsent(notification.packageName, () => [])
        .add(notification);
  }

  groupedNotifications.forEach((key, list) {
    list.sort((a, b) => b.timestamp.compareTo(a.timestamp));
  });

  return groupedNotifications;
}

/// [notifications] grouped by channel id (`__uncategorized__` when it has
/// none). Each group is newest first.
Map<String, List<AppNotification>> notificationsByChannel(
  List<AppNotification> notifications,
) {
  final groupedNotifications = <String, List<AppNotification>>{};

  for (final notification in notifications) {
    final channelKey = notification.channelId ?? '__uncategorized__';
    groupedNotifications.putIfAbsent(channelKey, () => []).add(notification);
  }

  groupedNotifications.forEach((key, list) {
    list.sort((a, b) => b.timestamp.compareTo(a.timestamp));
  });

  return groupedNotifications;
}

/// Every app and channel pair seen in [active] then [history], with how many
/// notifications each has, sorted by app name and then channel name (ignoring
/// case). The first icon found for a pair is kept.
List<NotificationChannelInfo> knownNotificationChannels(
  Iterable<AppNotification> active,
  Iterable<AppNotification> history,
) {
  final channels = <String, NotificationChannelInfo>{};

  void collect(AppNotification notification) {
    final channelId = notification.channelId;
    if (channelId == null || channelId.isEmpty) {
      return;
    }

    final storageKey = '${notification.packageName}|$channelId';
    final existing = channels[storageKey];
    channels[storageKey] = NotificationChannelInfo(
      packageName: notification.packageName,
      appName: notification.appName,
      channelId: channelId,
      channelName: displayChannelName(notification),
      notificationCount: (existing?.notificationCount ?? 0) + 1,
      iconData: existing?.iconData ?? notification.iconData,
    );
  }

  for (final notification in active) {
    collect(notification);
  }
  for (final notification in history) {
    collect(notification);
  }

  final result =
      channels.values.toList()..sort((a, b) {
        final appCompare = a.appName.toLowerCase().compareTo(
          b.appName.toLowerCase(),
        );
        if (appCompare != 0) {
          return appCompare;
        }
        return a.channelName.toLowerCase().compareTo(
          b.channelName.toLowerCase(),
        );
      });
  return result;
}

/// The channel name to show: its own name, else its prettified id, else
/// `Uncategorized`.
String displayChannelName(AppNotification notification) {
  final name = notification.channelName?.trim();
  if (name != null && name.isNotEmpty) {
    return name;
  }

  final id = notification.channelId?.trim();
  if (id != null && id.isNotEmpty) {
    return prettifyChannelId(id);
  }

  return 'Uncategorized';
}

String prettifyChannelId(String value) {
  final normalized =
      value
          .replaceAll(RegExp(r'[_\-.]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
  if (normalized.isEmpty) {
    return value;
  }

  return normalized
      .split(' ')
      .map((part) {
        if (part.isEmpty) {
          return part;
        }
        if (part.length == 1) {
          return part.toUpperCase();
        }
        return '${part[0].toUpperCase()}${part.substring(1)}';
      })
      .join(' ');
}

/// Whether [notification] passes the user's exclusions. [ownPackages] are this
/// app's own packages: always excluded as apps, but the only own notification
/// ever saved is the test one, so it must stay listed.
/// [excludedChannelKey] builds the key stored in [excludedChannels].
bool isNotificationAllowed(
  AppNotification notification,
  Set<String> excludedApps,
  Set<String> excludedChannels, {
  required Set<String> ownPackages,
  required String Function(String packageName, String channelId)
  excludedChannelKey,
}) {
  if (excludedApps.contains(notification.packageName) &&
      !ownPackages.contains(notification.packageName)) {
    return false;
  }
  final channelId = notification.channelId;
  if (channelId == null) {
    return true;
  }
  return !excludedChannels.contains(
    excludedChannelKey(notification.packageName, channelId),
  );
}

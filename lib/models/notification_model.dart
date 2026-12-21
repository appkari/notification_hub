// No imports needed for this model file

class AppNotification {
  final String id;
  final String packageName;
  final String appName;
  final String title;
  final String body;
  final DateTime timestamp;
  final String? iconData; // Can be a Base64 string representing the app icon
  final bool isRemoved;
  final String? key; // Android notification key for system tray removal
  final bool hasContentIntent; // Whether the notification has a specific action
  final String? channelId;
  final String? channelName;
  final bool saved; // Bookmarked: kept through history cleanup

  /// Identity of the stored active row. Package plus id is not enough: an app
  /// can reuse an id, and an undo can bring back a message next to a newer one.
  /// Null for a post that is not stored yet, and for items that came from
  /// history. Not part of [toMap].
  final int? rowId;

  /// True for an event replayed from the Android queue. Not stored.
  final bool fromQueue;

  /// Sequence number the Android queue gave this event, so the replay can
  /// acknowledge it once handled. Null for an event that did not come from the
  /// queue. Not stored and not part of [toMap].
  final int? pendingSeq;

  AppNotification({
    required this.id,
    required this.packageName,
    required this.appName,
    required this.title,
    required this.body,
    required this.timestamp,
    this.iconData,
    this.isRemoved = false,
    this.key,
    this.hasContentIntent = false,
    this.channelId,
    this.channelName,
    this.fromQueue = false,
    this.saved = false,
    this.rowId,
    this.pendingSeq,
  });

  /// Names this row in lists and selections. Two rows can share a package and
  /// id, so the row id is used once the row is stored; it does not include the
  /// id, so it survives a fold (the row takes the id of the newer post).
  String get rowKey =>
      rowId == null ? '$packageName|$id' : '$packageName#$rowId';

  factory AppNotification.fromMap(Map<String, dynamic> map) {
    // Apps may reuse the same id with different tags (e.g. chat apps), so a
    // non-empty tag becomes part of the identity. Built only here so post and
    // removal events agree. toMap() never emits 'tag', so stored maps re-read
    // without re-appending it.
    final rawTag = map['tag'];
    final tag = rawTag is String && rawTag.isNotEmpty ? rawTag : null;
    final baseId = map['id']?.toString() ?? '';
    return AppNotification(
      id: tag == null ? baseId : '$baseId|$tag',
      packageName: map['packageName'] ?? '',
      appName: map['appName'] ?? 'Unknown App',
      title: map['title'] ?? '',
      body: map['body'] ?? '',
      timestamp: DateTime.fromMillisecondsSinceEpoch(
        map['timestamp'] ?? DateTime.now().millisecondsSinceEpoch,
      ),
      iconData: map['iconData'],
      isRemoved: map['isRemoved'] ?? false,
      key: map['key'],
      hasContentIntent: map['hasContentIntent'] ?? false,
      channelId: map['channelId']?.toString(),
      channelName: map['channelName']?.toString(),
      fromQueue: map['fromQueue'] == true,
      saved: map['saved'] == true,
      pendingSeq: map['seq'] is int ? map['seq'] as int : null,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'packageName': packageName,
      'appName': appName,
      'title': title,
      'body': body,
      'timestamp': timestamp.millisecondsSinceEpoch,
      'iconData': iconData,
      'isRemoved': isRemoved,
      'key': key,
      'hasContentIntent': hasContentIntent,
      'channelId': channelId,
      'channelName': channelName,
      'saved': saved,
    };
  }

  AppNotification copyWith({
    String? id,
    String? packageName,
    String? appName,
    String? title,
    String? body,
    DateTime? timestamp,
    String? iconData,
    bool? isRemoved,
    String? key,
    bool? hasContentIntent,
    String? channelId,
    String? channelName,
    bool? saved,
    int? rowId,
    int? pendingSeq,
    bool? fromQueue,
    bool clearKey = false,
  }) {
    return AppNotification(
      id: id ?? this.id,
      packageName: packageName ?? this.packageName,
      appName: appName ?? this.appName,
      title: title ?? this.title,
      body: body ?? this.body,
      timestamp: timestamp ?? this.timestamp,
      iconData: iconData ?? this.iconData,
      isRemoved: isRemoved ?? this.isRemoved,
      key: clearKey ? null : (key ?? this.key),
      hasContentIntent: hasContentIntent ?? this.hasContentIntent,
      channelId: channelId ?? this.channelId,
      channelName: channelName ?? this.channelName,
      fromQueue: fromQueue ?? this.fromQueue,
      saved: saved ?? this.saved,
      rowId: rowId ?? this.rowId,
      pendingSeq: pendingSeq ?? this.pendingSeq,
    );
  }
}

/// A notification that is in the system notification bar right now.
class TrayNotification {
  const TrayNotification({
    required this.key,
    required this.packageName,
    required this.appName,
    required this.title,
    required this.body,
    required this.canRemove,
    bool? isOngoing,
    this.importance,
    this.channelId,
    this.channelName,
  }) : isOngoing = isOngoing ?? !canRemove;

  final String key;
  final String packageName;
  final String appName;
  final String title;
  final String body;

  /// False for ongoing and foreground-service notifications, which Android
  /// does not let other apps remove.
  final bool canRemove;

  /// True when the user cannot swipe the notification away. Not the same as
  /// [canRemove]: from Android 14 a foreground-service notification (a download
  /// in Firefox, say) can be swiped away although other apps still cannot cancel
  /// it. Only these are listed as Ongoing. Older native builds do not send it,
  /// so it then follows [canRemove].
  final bool isOngoing;

  /// Android importance level, if known (1 = min, 2 = low, 3 = default ...).
  final int? importance;
  final String? channelId;
  final String? channelName;

  String get importanceLabel {
    switch (importance) {
      case 0:
        return 'Blocked';
      case 1:
        return 'Min';
      case 2:
        return 'Low';
      case 3:
        return 'Default';
      case 4:
        return 'High';
      case 5:
        return 'Max';
      default:
        return 'Unknown';
    }
  }

  factory TrayNotification.fromMap(Map<dynamic, dynamic> map) {
    return TrayNotification(
      key: map['key']?.toString() ?? '',
      packageName: map['packageName']?.toString() ?? '',
      appName: map['appName']?.toString() ?? 'Unknown App',
      title: map['title']?.toString() ?? '',
      body: map['body']?.toString() ?? '',
      canRemove: map['canRemove'] != false,
      isOngoing: map['isOngoing'] is bool ? map['isOngoing'] as bool : null,
      importance: map['importance'] is int ? map['importance'] as int : null,
      channelId: map['channelId']?.toString(),
      channelName: map['channelName']?.toString(),
    );
  }
}

/// What the native side reports about the notification bar.
class TraySnapshot {
  const TraySnapshot({
    required this.items,
    required this.connected,
    this.error,
    this.snoozed,
  });

  final List<TrayNotification> items;

  /// What Android really has snoozed, or null when it could not be read. Null
  /// is "unknown", never "nothing is snoozed".
  final List<TrayNotification>? snoozed;

  /// False when the notification listener is not connected, so the list is
  /// not a real "nothing is there".
  final bool connected;
  final String? error;

  static List<TrayNotification>? _parseSnoozed(Object? raw) {
    if (raw is! List) return null;
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map(TrayNotification.fromMap)
        .where((n) => n.key.isNotEmpty)
        .toList();
  }

  factory TraySnapshot.failed(String error) =>
      TraySnapshot(items: const [], connected: false, error: error);

  factory TraySnapshot.fromMap(Map<dynamic, dynamic> map) {
    final raw = map['items'];
    return TraySnapshot(
      items:
          (raw is List ? raw : const [])
              .whereType<Map<dynamic, dynamic>>()
              .map(TrayNotification.fromMap)
              .where((n) => n.key.isNotEmpty)
              .toList(),
      connected: map['connected'] != false,
      error: map['error']?.toString(),
      snoozed: _parseSnoozed(map['snoozed']),
    );
  }
}

class NotificationChannelInfo {
  const NotificationChannelInfo({
    required this.packageName,
    required this.appName,
    required this.channelId,
    required this.channelName,
    required this.notificationCount,
    this.iconData,
  });

  final String packageName;
  final String appName;
  final String channelId;
  final String channelName;
  final int notificationCount;
  final String? iconData;

  String get storageKey => '$packageName|$channelId';
}

/// An ongoing notification Android has snoozed. Android has no way to bring a
/// snoozed notification back early, so the app remembers when it returns
/// ([until]). [until] is null for one the app did not snooze itself: Android
/// reports that it is snoozed but not for how long.
class SnoozedNotification {
  const SnoozedNotification({
    required this.key,
    required this.packageName,
    required this.appName,
    required this.title,
    required this.body,
    required this.until,
    this.channelId,
    this.channelName,
    this.snoozedAt,
  });

  final String key;
  final String packageName;
  final String appName;
  final String title;
  final String body;
  final DateTime? until;
  final String? channelId;
  final String? channelName;

  /// When the app snoozed it. Null in records saved by older versions.
  final DateTime? snoozedAt;

  factory SnoozedNotification.from(
    TrayNotification n,
    DateTime? until, {
    DateTime? snoozedAt,
  }) => SnoozedNotification(
    snoozedAt: snoozedAt,
    key: n.key,
    packageName: n.packageName,
    appName: n.appName,
    title: n.title,
    body: n.body,
    until: until,
    channelId: n.channelId,
    channelName: n.channelName,
  );

  /// The same notification with no known return time.
  SnoozedNotification withoutUntil() => SnoozedNotification(
    key: key,
    packageName: packageName,
    appName: appName,
    title: title,
    body: body,
    until: null,
    channelId: channelId,
    channelName: channelName,
    snoozedAt: snoozedAt,
  );

  Map<String, Object?> toJson() => {
    'key': key,
    'packageName': packageName,
    'appName': appName,
    'title': title,
    'body': body,
    'until': until?.millisecondsSinceEpoch,
    'channelId': channelId,
    'channelName': channelName,
    'snoozedAt': snoozedAt?.millisecondsSinceEpoch,
  };

  static SnoozedNotification? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['key'];
    final until = raw['until'];
    if (key is! String || key.isEmpty || until is! int) return null;
    return SnoozedNotification(
      key: key,
      packageName: (raw['packageName'] ?? '').toString(),
      appName: (raw['appName'] ?? '').toString(),
      title: (raw['title'] ?? '').toString(),
      body: (raw['body'] ?? '').toString(),
      until: DateTime.fromMillisecondsSinceEpoch(until),
      channelId: raw['channelId'] as String?,
      channelName: raw['channelName'] as String?,
      snoozedAt:
          raw['snoozedAt'] is int
              ? DateTime.fromMillisecondsSinceEpoch(raw['snoozedAt'] as int)
              : null,
    );
  }
}

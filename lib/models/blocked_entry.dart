import 'notification_model.dart' show AppNotification;

/// Why a notification was kept out of the app.
///
/// Only ignore rules are logged. Excluded apps and channels are dropped on the
/// Android side before Dart sees them, so they are not here. The reason is
/// stored with each entry so a later native log-only event can add more.
enum BlockedReason {
  rule('rule');

  const BlockedReason(this.wireName);

  /// The name written to disk.
  final String wireName;

  static BlockedReason? fromWireName(Object? name) {
    for (final r in values) {
      if (r.wireName == name) return r;
    }
    return null;
  }
}

/// One notification that was dropped, as kept in the blocked log.
class BlockedEntry {
  const BlockedEntry({
    required this.id,
    required this.packageName,
    required this.appName,
    required this.title,
    required this.body,
    required this.notificationTime,
    required this.blockedAt,
    required this.reason,
    this.ruleId,
    this.ruleName,
    this.channelId,
    this.channelName,
    this.key,
    this.hasContentIntent = false,
  });

  /// Longest body kept. The log holds message text, so it keeps little of it.
  static const int maxBodyLength = 200;

  /// Longest title, name and key kept.
  static const int maxFieldLength = 200;

  static String _cap(String v, [int max = maxFieldLength]) =>
      v.length > max ? v.substring(0, max) : v;

  static String? _capOrNull(String? v) => v == null ? null : _cap(v);

  final String id;
  final String packageName;
  final String appName;
  final String title;
  final String body;

  /// When the app posted the notification.
  final DateTime notificationTime;

  /// When it was dropped. Entries are ordered and pruned by this time.
  final DateTime blockedAt;
  final BlockedReason reason;
  final String? ruleId;
  final String? ruleName;
  final String? channelId;
  final String? channelName;

  /// Android notification key, kept so a restored copy matches the original.
  final String? key;
  final bool hasContentIntent;

  factory BlockedEntry.fromNotification(
    AppNotification n, {
    required BlockedReason reason,
    required DateTime blockedAt,
    String? ruleId,
    String? ruleName,
  }) {
    return BlockedEntry(
      id: n.id,
      packageName: n.packageName,
      appName: _cap(n.appName),
      title: _cap(n.title),
      body: _cap(n.body, maxBodyLength),
      notificationTime: n.timestamp,
      blockedAt: blockedAt,
      reason: reason,
      ruleId: ruleId,
      ruleName: _capOrNull(ruleName),
      channelId: n.channelId,
      channelName: _capOrNull(n.channelName),
      key: _capOrNull(n.key),
      hasContentIntent: n.hasContentIntent,
    );
  }

  /// Names the same blocked item. A newer post of it replaces the older entry.
  String get identity =>
      '$packageName|$id|${reason.wireName}|${ruleId ?? ''}|${channelId ?? ''}';

  /// The notification this entry was made from, with a shortened body.
  AppNotification toNotification() => AppNotification(
    id: id,
    packageName: packageName,
    appName: appName,
    title: title,
    body: body,
    timestamp: notificationTime,
    key: key,
    hasContentIntent: hasContentIntent,
    channelId: channelId,
    channelName: channelName,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'packageName': packageName,
    'appName': appName,
    'title': title,
    'body': body,
    'notificationTime': notificationTime.millisecondsSinceEpoch,
    'blockedAt': blockedAt.millisecondsSinceEpoch,
    'reason': reason.wireName,
    'ruleId': ruleId,
    'ruleName': ruleName,
    'channelId': channelId,
    'channelName': channelName,
    'key': key,
    'hasContentIntent': hasContentIntent,
  };

  /// Returns null when [json] is not a valid entry.
  static BlockedEntry? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final packageName = json['packageName'];
    final reason = BlockedReason.fromWireName(json['reason']);
    final blockedAt = json['blockedAt'];
    if (id is! String || packageName is! String || packageName.isEmpty) {
      return null;
    }
    if (reason == null || blockedAt is! int) return null;
    final notificationTime = json['notificationTime'];
    String? optional(String name) {
      final v = json[name];
      return v is String ? v : null;
    }

    return BlockedEntry(
      id: id,
      packageName: packageName,
      appName: optional('appName') ?? packageName,
      title: optional('title') ?? '',
      body: optional('body') ?? '',
      notificationTime: DateTime.fromMillisecondsSinceEpoch(
        notificationTime is int ? notificationTime : blockedAt,
      ),
      blockedAt: DateTime.fromMillisecondsSinceEpoch(blockedAt),
      reason: reason,
      ruleId: optional('ruleId'),
      ruleName: optional('ruleName'),
      channelId: optional('channelId'),
      channelName: optional('channelName'),
      key: optional('key'),
      hasContentIntent: json['hasContentIntent'] == true,
    );
  }
}

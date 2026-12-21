import 'notification_model.dart' show AppNotification;

enum RuleAction { ignore, snooze, important }

/// One user rule: when a notification matches, apply [action].
///
/// Rules are written as JSON so an AI service can create them from a plain
/// sentence. The JSON is untrusted, so [Rule.tryParse] checks every field and
/// returns null for anything it does not understand.
class Rule {
  final String name;
  final RuleAction action;
  final int? snoozeMinutes;
  final List<String> appNames;
  final List<String> packages;
  final List<String> channels;
  final List<String> anyWords;
  final List<String> allWords;
  final List<String> notWords;

  /// Hour range 0-23. When fromHour is greater than toHour the range wraps
  /// past midnight, for example 22 to 7.
  final int? fromHour;
  final int? toHour;

  const Rule({
    required this.name,
    required this.action,
    this.snoozeMinutes,
    this.appNames = const [],
    this.packages = const [],
    this.channels = const [],
    this.anyWords = const [],
    this.allWords = const [],
    this.notWords = const [],
    this.fromHour,
    this.toHour,
  });

  static const int maxSnoozeMinutes = 24 * 60;

  static List<String>? _strings(Object? v) {
    if (v == null) return const [];
    if (v is! List) return null;
    final out = <String>[];
    for (final e in v) {
      if (e is! String) return null;
      final t = e.trim().toLowerCase();
      if (t.isNotEmpty) out.add(t);
    }
    return out.length > 20 ? null : out;
  }

  static int? _hour(Object? v) => v is int && v >= 0 && v <= 23 ? v : null;

  /// Returns null when [json] is not a valid rule.
  static Rule? tryParse(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    if (name is! String || name.trim().isEmpty || name.length > 80) return null;
    final action = RuleAction.values.asNameMap()[json['action']];
    if (action == null) return null;

    int? snooze;
    if (action == RuleAction.snooze) {
      final m = json['snoozeMinutes'];
      if (m is! int || m < 1 || m > maxSnoozeMinutes) return null;
      snooze = m;
    }

    final lists = [
      for (final k in [
        'appNames',
        'packages',
        'channels',
        'anyWords',
        'allWords',
        'notWords',
      ])
        _strings(json[k]),
    ];
    if (lists.any((l) => l == null)) return null;

    final from = json['fromHour'];
    final to = json['toHour'];
    if ((from == null) != (to == null)) return null;
    if (from != null && (_hour(from) == null || _hour(to) == null)) return null;
    // An equal pair is an empty window (`matches` would never fire), so refuse it
    // like the editor does.
    if (from != null && from == to) return null;

    final rule = Rule(
      name: name.trim(),
      action: action,
      snoozeMinutes: snooze,
      appNames: lists[0]!,
      packages: lists[1]!,
      channels: lists[2]!,
      anyWords: lists[3]!,
      allWords: lists[4]!,
      notWords: lists[5]!,
      fromHour: from as int?,
      toHour: to as int?,
    );
    // A rule with no condition would hit every notification.
    return rule.hasCondition ? rule : null;
  }

  bool get hasCondition =>
      appNames.isNotEmpty ||
      packages.isNotEmpty ||
      channels.isNotEmpty ||
      anyWords.isNotEmpty ||
      allWords.isNotEmpty ||
      notWords.isNotEmpty ||
      fromHour != null;

  Map<String, dynamic> toJson() => {
    'name': name,
    'action': action.name,
    if (snoozeMinutes != null) 'snoozeMinutes': snoozeMinutes,
    if (appNames.isNotEmpty) 'appNames': appNames,
    if (packages.isNotEmpty) 'packages': packages,
    if (channels.isNotEmpty) 'channels': channels,
    if (anyWords.isNotEmpty) 'anyWords': anyWords,
    if (allWords.isNotEmpty) 'allWords': allWords,
    if (notWords.isNotEmpty) 'notWords': notWords,
    if (fromHour != null) 'fromHour': fromHour,
    if (toHour != null) 'toHour': toHour,
  };

  /// All given conditions must hold. Lists of names match any one entry.
  bool matches(AppNotification n, DateTime now) {
    bool anyOf(List<String> wanted, String value) =>
        wanted.isEmpty || wanted.any(value.toLowerCase().contains);

    if (!anyOf(appNames, n.appName)) return false;
    if (packages.isNotEmpty &&
        !packages.contains(n.packageName.toLowerCase())) {
      return false;
    }
    if (channels.isNotEmpty &&
        !anyOf(channels, '${n.channelName ?? ''} ${n.channelId ?? ''}')) {
      return false;
    }
    final text = '${n.title}\n${n.body}'.toLowerCase();
    if (anyWords.isNotEmpty && !anyWords.any(text.contains)) return false;
    if (!allWords.every(text.contains)) return false;
    if (notWords.any(text.contains)) return false;
    if (fromHour != null) {
      final h = now.hour;
      final inside =
          fromHour! <= toHour!
              ? h >= fromHour! && h < toHour!
              : h >= fromHour! || h < toHour!;
      if (!inside) return false;
    }
    return true;
  }
}

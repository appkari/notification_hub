import '../models/notification_model.dart' show AppNotification;
import '../models/rule_model.dart';

/// A rule saved on the device. [enabled] lets the user pause it.
class StoredRule {
  final String id;
  final Rule rule;
  final bool enabled;

  const StoredRule({required this.id, required this.rule, this.enabled = true});

  StoredRule copyWith({bool? enabled}) =>
      StoredRule(id: id, rule: rule, enabled: enabled ?? this.enabled);

  Map<String, dynamic> toJson() => {
    'id': id,
    'enabled': enabled,
    'rule': rule.toJson(),
  };

  static StoredRule? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final rule = Rule.tryParse(json['rule']);
    if (id is! String || id.isEmpty || rule == null) return null;
    return StoredRule(id: id, rule: rule, enabled: json['enabled'] != false);
  }
}

/// What the rules decided for one incoming notification.
class RuleOutcome {
  final bool ignore;
  final int? snoozeMinutes;
  final bool important;

  const RuleOutcome({
    this.ignore = false,
    this.snoozeMinutes,
    this.important = false,
  });

  static const none = RuleOutcome();
}

/// Combines every enabled rule that matches [n].
///
/// Ignore wins over snooze, and the longest snooze wins when several match.
/// An important mark can be combined with a snooze.
RuleOutcome evaluateRules(
  Iterable<StoredRule> rules,
  AppNotification n,
  DateTime now,
) {
  var ignore = false;
  var important = false;
  int? snooze;
  for (final stored in rules) {
    if (!stored.enabled || !stored.rule.matches(n, now)) continue;
    switch (stored.rule.action) {
      case RuleAction.ignore:
        ignore = true;
      case RuleAction.snooze:
        final m = stored.rule.snoozeMinutes ?? 0;
        if (m > (snooze ?? 0)) snooze = m;
      case RuleAction.important:
        important = true;
    }
  }
  if (ignore) return const RuleOutcome(ignore: true);
  return RuleOutcome(snoozeMinutes: snooze, important: important);
}

/// The first enabled ignore rule that matches [n], or null. Used to say which
/// rule hid a notification.
StoredRule? firstIgnoringRule(
  Iterable<StoredRule> rules,
  AppNotification n,
  DateTime now,
) {
  for (final stored in rules) {
    if (stored.enabled &&
        stored.rule.action == RuleAction.ignore &&
        stored.rule.matches(n, now)) {
      return stored;
    }
  }
  return null;
}

String _hour(int h) => '${h.toString().padLeft(2, '0')}:00';

/// One short sentence that says what a rule does, for the Rules screen.
String describeRule(Rule r) {
  final what = switch (r.action) {
    RuleAction.ignore => 'Hide',
    RuleAction.snooze => 'Snooze for ${r.snoozeMinutes} min',
    RuleAction.important => 'Mark important',
  };
  final parts = <String>[];
  if (r.appNames.isNotEmpty) parts.add('from ${r.appNames.join(' or ')}');
  if (r.packages.isNotEmpty) parts.add('package ${r.packages.join(' or ')}');
  if (r.channels.isNotEmpty) parts.add('in ${r.channels.join(' or ')}');
  if (r.anyWords.isNotEmpty) {
    parts.add('mentioning ${r.anyWords.map((w) => '"$w"').join(' or ')}');
  }
  if (r.allWords.isNotEmpty) {
    parts.add('with all of ${r.allWords.map((w) => '"$w"').join(', ')}');
  }
  if (r.notWords.isNotEmpty) {
    parts.add('without ${r.notWords.map((w) => '"$w"').join(' or ')}');
  }
  if (r.fromHour != null) {
    parts.add('between ${_hour(r.fromHour!)} and ${_hour(r.toHour!)}');
  }
  return parts.isEmpty ? what : '$what ${parts.join(', ')}';
}

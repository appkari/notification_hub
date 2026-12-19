import '../models/rule_model.dart';
import 'rule_engine.dart' show describeRule;

/// Splits typed text into rule terms: trimmed, lower case, no duplicates.
List<String> splitTerms(String text) {
  final out = <String>[];
  for (final part in text.split(',')) {
    final t = part.trim().toLowerCase();
    if (t.isNotEmpty && !out.contains(t)) out.add(t);
  }
  return out;
}

/// The values on the rule editor form, before they become a [Rule].
///
/// The checks here only repeat what [Rule.tryParse] requires, so the editor
/// accepts exactly the rules the rest of the app can load, and explains why
/// it refuses the others.
class RuleDraft {
  RuleDraft({
    this.name = '',
    this.action = RuleAction.ignore,
    this.snoozeMinutes,
    this.appNames = const [],
    this.packages = const [],
    this.channels = const [],
    this.anyWords = const [],
    this.allWords = const [],
    this.notWords = const [],
    this.useWindow = false,
    this.fromHour = 22,
    this.toHour = 7,
  });

  factory RuleDraft.fromRule(Rule r) => RuleDraft(
    name: r.name,
    action: r.action,
    snoozeMinutes: r.snoozeMinutes,
    appNames: r.appNames,
    packages: r.packages,
    channels: r.channels,
    anyWords: r.anyWords,
    allWords: r.allWords,
    notWords: r.notWords,
    useWindow: r.fromHour != null,
    fromHour: r.fromHour ?? 22,
    toHour: r.toHour ?? 7,
  );

  String name;
  RuleAction action;
  int? snoozeMinutes;
  List<String> appNames;
  List<String> packages;
  List<String> channels;
  List<String> anyWords;
  List<String> allWords;
  List<String> notWords;
  bool useWindow;
  int fromHour;
  int toHour;

  static const int maxNameLength = 80;
  static const int maxListLength = 20;

  /// Trims, lower-cases and de-duplicates. It never splits a term, because a
  /// loaded rule may have a comma inside one term. The editor splits typed
  /// text with [splitTerms] before it reaches the draft.
  static List<String> _clean(List<String> values) {
    final out = <String>[];
    for (final v in values) {
      final t = v.trim().toLowerCase();
      if (t.isNotEmpty && !out.contains(t)) out.add(t);
    }
    return out;
  }

  /// The draft as a rule, without checking it. Use [build] to save.
  Rule toRule() => Rule(
    name: name.trim(),
    action: action,
    snoozeMinutes: action == RuleAction.snooze ? snoozeMinutes : null,
    appNames: _clean(appNames),
    packages: _clean(packages),
    channels: _clean(channels),
    anyWords: _clean(anyWords),
    allWords: _clean(allWords),
    notWords: _clean(notWords),
    fromHour: useWindow ? fromHour : null,
    toHour: useWindow ? toHour : null,
  );

  /// A message that says what to fix, or null when the draft can be saved.
  String? validate() {
    final rule = toRule();
    if (rule.name.isEmpty) return 'Give the rule a name.';
    if (rule.name.length > maxNameLength) {
      return 'The name can have at most $maxNameLength characters.';
    }
    if (action == RuleAction.snooze) {
      final m = snoozeMinutes;
      if (m == null || m < 1 || m > Rule.maxSnoozeMinutes) {
        return 'Snooze needs a number of minutes from 1 to '
            '${Rule.maxSnoozeMinutes}.';
      }
    }
    final lists = [
      rule.appNames,
      rule.packages,
      rule.channels,
      rule.anyWords,
      rule.allWords,
      rule.notWords,
    ];
    if (lists.any((l) => l.length > maxListLength)) {
      return 'Each list can have at most $maxListLength entries.';
    }
    if (useWindow && fromHour == toHour) {
      return 'The time window needs different From and Until hours.';
    }
    if (!rule.hasCondition) {
      return 'Add at least one condition: an app, a channel, some words or a '
          'time window.';
    }
    if (Rule.tryParse(rule.toJson()) == null) return 'This rule is not valid.';
    return null;
  }

  /// The rule as the app stores it, or null when [validate] finds a problem.
  Rule? build() => validate() == null ? Rule.tryParse(toRule().toJson()) : null;

  /// One line that says what the rule will do.
  String get preview {
    final rule = toRule();
    final base = describeRule(
      Rule(
        name: rule.name,
        action: rule.action,
        snoozeMinutes: rule.snoozeMinutes ?? 0,
        appNames: rule.appNames,
        packages: rule.packages,
        channels: rule.channels,
        anyWords: rule.anyWords,
        allWords: rule.allWords,
        notWords: rule.notWords,
        fromHour: rule.fromHour,
        toHour: rule.toHour,
      ),
    );
    final named =
        action == RuleAction.snooze && snoozeMinutes == null
            ? base.replaceFirst('Snooze for 0 min', 'Snooze')
            : base;
    return rule.hasCondition ? named : '$named (add a condition)';
  }
}

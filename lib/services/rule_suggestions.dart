import '../models/notification_model.dart' show AppNotification;
import '../models/rule_model.dart' show Rule, RuleAction;
import 'rule_engine.dart' show RuleOutcome, StoredRule, evaluateRules;

/// One rule the app offers to create, with the evidence behind it.
class RuleSuggestion {
  /// Stable for the same cause (action, app, channel and word), so a "Not now"
  /// survives restarts and later runs.
  final String id;

  /// Plain sentence for the card, for example
  /// "You received 40 Swiggy notifications mentioning 'offer' this week.
  /// Hide them?".
  final String text;

  /// The same card text without any word taken from a message. Shown while
  /// "hide message text" is on.
  final String maskedText;

  /// How many archived notifications fit the cause.
  final int evidence;

  /// Ready to save through the normal add-rule path.
  final Rule rule;

  /// Rule name with no message word, used while hiding is on.
  final String maskedName;

  /// [rule] saved under [maskedName].
  Rule get maskedRule {
    final json = Map<String, dynamic>.from(rule.toJson());
    json['name'] = maskedName;
    return Rule.tryParse(json) ?? rule;
  }

  const RuleSuggestion({
    required this.id,
    required this.text,
    required this.maskedText,
    required this.maskedName,
    required this.evidence,
    required this.rule,
  });
}

/// Finds rules worth suggesting from the notifications the user received.
///
/// Pure and deterministic: no network, no clock except [now], no storage. The
/// same input always gives the same output.
class SuggestionEngine {
  const SuggestionEngine._();

  /// Only the last week of history counts.
  static const int windowDays = 7;

  /// Fewest archived items in one app (or channel) before a word is looked for.
  static const int minItems = 15;

  /// Share of those items that must contain the word.
  static const double dominantShare = 0.6;

  /// An app with no dominant word still gets a snooze at this many items.
  static const int snoozeMinItems = 30;
  static const int snoozeMinutes = 60;

  /// How many suggestions are shown at once.
  static const int maxSuggestions = 3;

  /// Newest items looked at, so a huge history cannot slow the screen down.
  static const int maxRows = 5000;

  /// Share of an app's items holding a sensitive word that blocks the snooze.
  static const double _sensitiveShare = 0.2;

  /// A suggestion the user dismissed stays hidden for this long.
  static const int dismissDays = 30;

  static const int _minWordLength = 4;

  /// A rule already handles this share of the matching items: do not repeat it.
  static const double _coveredShare = 0.8;

  /// Words that mark codes and secrets. A suggestion never hides by these, so
  /// it cannot silence one-time passwords or security messages.
  static const Set<String> _sensitiveWords = {
    'otp',
    'code',
    'codes',
    'pin',
    'password',
    'passcode',
    'cvv',
    'verification',
    'verify',
  };

  static const Set<String> _stopWords = {
    'about',
    'after',
    'again',
    'also',
    'been',
    'before',
    'being',
    'could',
    'delivered',
    'does',
    'from',
    'have',
    'here',
    'into',
    'just',
    'message',
    'messages',
    'more',
    'most',
    'must',
    'need',
    'new',
    'notification',
    'notifications',
    'only',
    'order',
    'other',
    'over',
    'please',
    'some',
    'such',
    'than',
    'that',
    'their',
    'them',
    'then',
    'there',
    'these',
    'they',
    'this',
    'those',
    'today',
    'update',
    'updates',
    'very',
    'want',
    'were',
    'what',
    'when',
    'where',
    'which',
    'will',
    'with',
    'would',
    'your',
    'yours',
  };

  /// Ranked suggestions, at most [limit].
  ///
  /// [history] is the archived notifications. [rules] are the user's rules.
  /// [dismissedIds] are suggestions the user already said "Not now" to (the
  /// caller drops the ones older than [dismissDays]). [excludedPackages] are
  /// apps the user excluded from capture.
  static List<RuleSuggestion> suggest({
    required Iterable<AppNotification> history,
    required Iterable<StoredRule> rules,
    required DateTime now,
    Set<String> dismissedIds = const {},
    Set<String> excludedPackages = const {},
    int limit = maxSuggestions,
  }) {
    final since = now.subtract(const Duration(days: windowDays));
    final recent = <AppNotification>[
      for (final n in history)
        if (!n.timestamp.isBefore(since) &&
            !n.timestamp.isAfter(now) &&
            !excludedPackages.contains(n.packageName))
          n,
    ];

    if (recent.length > maxRows) {
      recent.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      recent.removeRange(maxRows, recent.length);
    }

    final byApp = <String, List<AppNotification>>{};
    for (final n in recent) {
      byApp.putIfAbsent(n.packageName, () => []).add(n);
    }
    final enabledRules = rules.where((r) => r.enabled).toList();

    final found = <RuleSuggestion>[];
    final appWords = <String>{};

    // Keys are visited in sorted order so the result never depends on the
    // order of [history].
    for (final pkg in byApp.keys.toList()..sort()) {
      final items = byApp[pkg]!;
      if (items.length < minItems) continue;
      final appName = _displayName(items);
      final word = _dominantWord(items, appName, pkg);
      if (word != null) {
        appWords.add('$pkg|$word');
        final s = _wordSuggestion(
          items: items,
          word: word,
          pkg: pkg,
          appName: appName,
          rules: enabledRules,
        );
        if (s != null) found.add(s);
      } else if (items.length >= snoozeMinItems && !_looksSensitive(items)) {
        final s = _snoozeSuggestion(
          items: items,
          pkg: pkg,
          appName: appName,
          rules: enabledRules,
        );
        if (s != null) found.add(s);
      }
    }

    final byChannel = <String, List<AppNotification>>{};
    for (final n in recent) {
      final channel = _channelOf(n);
      if (channel == null) continue;
      byChannel.putIfAbsent('${n.packageName}\u0000$channel', () => []).add(n);
    }
    for (final key in byChannel.keys.toList()..sort()) {
      final items = byChannel[key]!;
      if (items.length < minItems) continue;
      final pkg = items.first.packageName;
      final appName = _displayName(items);
      final word = _dominantWord(items, appName, pkg);
      // The app-wide suggestion for the same word already covers this channel.
      if (word == null || appWords.contains('$pkg|$word')) continue;
      final s = _wordSuggestion(
        items: items,
        word: word,
        pkg: pkg,
        appName: appName,
        channel: _channelOf(items.first),
        rules: enabledRules,
      );
      if (s != null) found.add(s);
    }

    found.removeWhere((s) => dismissedIds.contains(s.id));
    found.sort((a, b) {
      final byEvidence = b.evidence.compareTo(a.evidence);
      return byEvidence != 0 ? byEvidence : a.id.compareTo(b.id);
    });
    return found.take(limit < 0 ? 0 : limit).toList();
  }

  static RuleSuggestion? _wordSuggestion({
    required List<AppNotification> items,
    required String word,
    required String pkg,
    required String appName,
    required List<StoredRule> rules,
    String? channel,
  }) {
    final rule = Rule.tryParse({
      'name': _limit('Hide $appName "$word"', 80),
      'action': RuleAction.ignore.name,
      // Exact package: a short app name such as "Mi" would match many apps.
      'packages': [pkg.toLowerCase()],
      if (channel != null) 'channels': [channel.toLowerCase()],
      'anyWords': [word],
    });
    if (rule == null) return null;
    // Counted with the saved rule itself, so the number is what it will hit.
    final matching = [
      for (final n in items)
        if (rule.matches(n, n.timestamp)) n,
    ];
    if (matching.isEmpty || _covered(matching, rules, (o) => o.ignore)) {
      return null;
    }
    final where = channel == null ? appName : '$appName in "$channel"';
    return RuleSuggestion(
      id: _id('ignore', pkg, channel, word),
      text:
          "You received ${matching.length} $where notifications mentioning "
          "'$word' this week. Hide them?",
      maskedName: _limit('Hide $appName repeats', 80),
      maskedText:
          'You received ${matching.length} $where notifications that look '
          'alike this week. Hide them?',
      evidence: matching.length,
      rule: rule,
    );
  }

  static RuleSuggestion? _snoozeSuggestion({
    required List<AppNotification> items,
    required String pkg,
    required String appName,
    required List<StoredRule> rules,
  }) {
    if (_covered(
      items,
      rules,
      (o) => o.ignore || (o.snoozeMinutes ?? 0) >= snoozeMinutes,
    )) {
      return null;
    }
    final rule = Rule.tryParse({
      'name': _limit('Snooze $appName', 80),
      'action': RuleAction.snooze.name,
      'snoozeMinutes': snoozeMinutes,
      'packages': [pkg.toLowerCase()],
    });
    if (rule == null) return null;
    final text =
        'You received ${items.length} $appName notifications this week. '
        'Snooze them for 1 hour?';
    return RuleSuggestion(
      id: _id('snooze', pkg, null, ''),
      text: text,
      maskedText: text,
      maskedName: _limit('Snooze $appName', 80),
      evidence: items.length,
      rule: rule,
    );
  }

  /// True when the existing rules already handle most of [items].
  static bool _covered(
    List<AppNotification> items,
    List<StoredRule> rules,
    bool Function(RuleOutcome outcome) handled,
  ) {
    if (items.isEmpty || rules.isEmpty) return false;
    var count = 0;
    for (final n in items) {
      if (handled(evaluateRules(rules, n, n.timestamp))) count++;
    }
    return count >= items.length * _coveredShare;
  }

  /// The word in the largest share of [items], or null below [dominantShare].
  static String? _dominantWord(
    List<AppNotification> items,
    String appName,
    String pkg,
  ) {
    final skip = <String>{
      ..._tokens(appName),
      for (final part in pkg.split('.')) ..._tokens(part),
    };
    final counts = <String, int>{};
    for (final n in items) {
      for (final t in _tokens(_text(n)).toSet()) {
        // Length in code points. Text without spaces (Chinese, Japanese) is
        // not split into words and is not supported.
        if (t.runes.length < _minWordLength ||
            _stopWords.contains(t) ||
            _sensitiveWords.contains(t) ||
            _hasLetterAndDigit(t) ||
            skip.contains(t) ||
            int.tryParse(t) != null) {
          continue;
        }
        counts[t] = (counts[t] ?? 0) + 1;
      }
    }
    String? best;
    var bestCount = 0;
    for (final e in counts.entries) {
      if (e.value > bestCount ||
          (e.value == bestCount && best != null && e.key.compareTo(best) < 0)) {
        best = e.key;
        bestCount = e.value;
      }
    }
    if (best == null || bestCount < items.length * dominantShare) return null;
    return best;
  }

  // \p{M} keeps vowel signs inside Indic words (Devanagari and others).
  /// True when OTP or code style words are common in [items]. Such an app
  /// never gets a snooze suggestion: it would delay the codes the word deny
  /// list exists to protect.
  static bool _looksSensitive(List<AppNotification> items) {
    final counts = <String, int>{};
    for (final n in items) {
      for (final t in _tokens(_text(n)).toSet()) {
        if (_sensitiveWords.contains(t)) counts[t] = (counts[t] ?? 0) + 1;
      }
    }
    return counts.values.any((c) => c >= items.length * _sensitiveShare);
  }

  static final RegExp _splitter = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
  static final RegExp _letter = RegExp(r'[\p{L}\p{M}]', unicode: true);
  static final RegExp _digit = RegExp(r'\p{N}', unicode: true);

  /// Tracking codes such as ab12cd34 mix letters and digits.
  static bool _hasLetterAndDigit(String t) =>
      _letter.hasMatch(t) && _digit.hasMatch(t);

  static List<String> _tokens(String s) => [
    for (final t in s.toLowerCase().split(_splitter))
      if (t.isNotEmpty) t,
  ];

  static String _text(AppNotification n) =>
      '${n.title}\n${n.body}'.toLowerCase();

  /// The newest app name seen for the package.
  static String _displayName(List<AppNotification> items) {
    var newest = items.first;
    for (final n in items) {
      if (n.timestamp.isAfter(newest.timestamp)) newest = n;
    }
    final name = newest.appName.trim();
    return name.isEmpty ? newest.packageName : name;
  }

  static String? _channelOf(AppNotification n) {
    for (final c in [n.channelName, n.channelId]) {
      final t = c?.trim();
      if (t != null && t.isNotEmpty) return t;
    }
    return null;
  }

  static String _limit(String s, int max) =>
      s.length <= max ? s : s.substring(0, max);

  /// FNV-1a over the cause, as 8 hex digits. Stable across runs and devices.
  static String _id(String kind, String pkg, String? channel, String word) {
    final input =
        '$kind|${pkg.toLowerCase()}|${(channel ?? '').toLowerCase()}|$word';
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }
}

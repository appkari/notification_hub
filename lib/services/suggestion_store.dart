import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'rule_suggestions.dart' show SuggestionEngine;

/// Remembers which suggestions the user dismissed with "Not now".
///
/// Kept in SharedPreferences as one JSON map of suggestion id to the epoch
/// milliseconds of the dismissal.
class SuggestionStore {
  static const _key = 'dismissed_rule_suggestions_v1';

  Future<Map<String, int>> _read() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.key is String && e.value is int)
            e.key as String: e.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  /// Ids dismissed less than [SuggestionEngine.dismissDays] days before [now].
  Future<Set<String>> activeDismissed(DateTime now) async {
    final cutoff =
        now
            .subtract(const Duration(days: SuggestionEngine.dismissDays))
            .millisecondsSinceEpoch;
    final all = await _read();
    return {
      for (final e in all.entries)
        if (e.value > cutoff) e.key,
    };
  }

  /// Records a dismissal and drops the ones that have expired.
  Future<void> dismiss(String id, DateTime now) async {
    final prefs = await SharedPreferences.getInstance();
    final cutoff =
        now
            .subtract(const Duration(days: SuggestionEngine.dismissDays))
            .millisecondsSinceEpoch;
    final all =
        await _read()
          ..removeWhere((_, at) => at <= cutoff)
          ..[id] = now.millisecondsSinceEpoch;
    await prefs.setString(_key, jsonEncode(all));
  }
}

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'rule_engine.dart' show StoredRule;

/// Keeps the user's rules in SharedPreferences as one JSON list.
class RuleStore {
  static const _key = 'notification_rules_v1';
  static const maxRules = 50;

  Future<List<StoredRule>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return list.map(StoredRule.tryParse).whereType<StoredRule>().toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<StoredRule> rules) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(rules.take(maxRules).map((r) => r.toJson()).toList()),
    );
  }
}

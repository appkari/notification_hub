import 'package:flutter/foundation.dart' show debugPrint;

import '../models/notification_model.dart' show AppNotification;
import 'rule_engine.dart' show StoredRule;
import 'rule_suggestions.dart' show RuleSuggestion, SuggestionEngine;
import 'suggestion_store.dart' show SuggestionStore;

/// Rule suggestions: works them out from the archived history and remembers
/// which ones the user dismissed. A plain object the provider delegates to.
class SuggestionsController {
  SuggestionsController({
    required SuggestionStore store,
    required Future<Set<String>> Function() excludedApps,
    required List<AppNotification> Function() history,
    required List<StoredRule> Function() rules,
  }) : _store = store,
       _excludedApps = excludedApps,
       _history = history,
       _rules = rules;

  final SuggestionStore _store;
  final Future<Set<String>> Function() _excludedApps;
  final List<AppNotification> Function() _history;
  final List<StoredRule> Function() _rules;

  /// Rules worth offering. Read-only: it changes nothing, and any failure
  /// gives an empty list.
  Future<List<RuleSuggestion>> load({DateTime? now}) async {
    try {
      final at = now ?? DateTime.now();
      final excluded = await _excludedApps();
      final dismissed = await _store.activeDismissed(at);
      return SuggestionEngine.suggest(
        history: List.of(_history()),
        rules: _rules(),
        now: at,
        dismissedIds: dismissed,
        excludedPackages: excluded,
      );
    } catch (e) {
      debugPrint('NotificationProvider: could not load suggestions: $e');
      return const [];
    }
  }

  /// "Not now": hides the suggestion for 30 days. A failed write is ignored.
  Future<void> dismiss(String id, {DateTime? now}) async {
    try {
      await _store.dismiss(id, now ?? DateTime.now());
    } catch (e) {
      debugPrint('NotificationProvider: could not save dismissal: $e');
    }
  }
}

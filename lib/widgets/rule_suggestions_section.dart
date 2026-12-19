import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart'
    show Provider, ProviderNotFoundException;

import '../providers/notification_provider.dart' show NotificationProvider;
import '../providers/subscription_provider.dart' show SubscriptionProvider;
import '../services/ai_rule_client.dart' show kAiRulesRequirePremium;
import '../models/rule_model.dart' show Rule;
import '../services/rule_suggestions.dart' show RuleSuggestion;
import '../theme/app_theme.dart';
import 'premium_banner.dart' show PremiumBanner;
import 'privacy/privacy_lock_gate.dart' show PrivacyScope;

/// "Suggestions" cards at the top of the Rules screen.
///
/// Suggestions are worked out on the phone from the notifications the user
/// dismissed, so they need no network and cost nothing.
class RuleSuggestionsSection extends StatefulWidget {
  const RuleSuggestionsSection({
    super.key,
    this.requirePremium = kAiRulesRequirePremium,
    this.showTeaser = true,
  });

  /// False when the screen already shows its own upgrade banner, so the
  /// user does not see two at once. A locked section then shows nothing.
  final bool showTeaser;

  /// Premium hook. It reads the same switch as the AI rules gate, so turning
  /// that gate on also locks this section for users who are not premium; they
  /// see a teaser instead of the cards. While the switch is false (today) every
  /// user sees the suggestions. Replaceable in tests.
  final bool requirePremium;

  @override
  State<RuleSuggestionsSection> createState() => _RuleSuggestionsSectionState();
}

class _RuleSuggestionsSectionState extends State<RuleSuggestionsSection> {
  Future<List<RuleSuggestion>>? _future;
  String? _error;
  final Set<String> _busy = {};
  final Set<String> _shown = {};

  SubscriptionProvider? _subscription({bool listen = false}) {
    try {
      return Provider.of<SubscriptionProvider>(context, listen: listen);
    } on ProviderNotFoundException {
      return null;
    }
  }

  bool _lockedNow({bool listen = false}) =>
      widget.requirePremium &&
      !(_subscription(listen: listen)?.isPremium ?? false);

  Future<List<RuleSuggestion>> _load() =>
      Provider.of<NotificationProvider>(
        context,
        listen: false,
      ).loadSuggestions();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Listening here re-runs this when the subscription state changes.
    if (!_lockedNow(listen: true)) _future ??= _load();
  }

  bool _sameRule(Rule a, Rule b) =>
      a.action == b.action &&
      a.snoozeMinutes == b.snoozeMinutes &&
      _sameList(a.appNames, b.appNames) &&
      _sameList(a.packages, b.packages) &&
      _sameList(a.channels, b.channels) &&
      _sameList(a.anyWords, b.anyWords);

  bool _sameList(List<String> a, List<String> b) =>
      a.length == b.length && a.every(b.contains);

  Future<void> _add(RuleSuggestion s, bool hideText) async {
    if (!_busy.add(s.id)) return;
    setState(() {});
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    try {
      final exists = provider.rules.any((r) => _sameRule(r.rule, s.rule));
      final added =
          exists
              ? true
              : await provider.addRule(hideText ? s.maskedRule : s.rule);
      if (!mounted) return;
      if (added) {
        _error = null;
        _future = _load();
      } else {
        _error = 'Rule limit reached. Delete a rule first.';
      }
    } finally {
      _busy.remove(s.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _notNow(RuleSuggestion s) async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    await provider.dismissSuggestion(s.id);
    if (!mounted) return;
    setState(() {
      _error = null;
      _future = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_lockedNow(listen: true)) {
      // The banner needs the subscription provider; without one there is
      // nothing to upgrade, so show nothing.
      if (!widget.showTeaser || _subscription() == null) {
        return const SizedBox.shrink();
      }
      return const PremiumBanner(
        message: 'Premium suggests rules from the notifications you dismiss.',
        forceShow: true,
      );
    }
    final hideText = PrivacyScope.maybeOf(context)?.hideText ?? false;
    return FutureBuilder<List<RuleSuggestion>>(
      future: _future,
      builder: (context, snapshot) {
        final items = snapshot.data ?? const <RuleSuggestion>[];
        if (items.isEmpty) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Suggestions', style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpace.s),
            for (final s in items)
              Card(
                key: ValueKey('suggestion-${s.id}'),
                margin: const EdgeInsets.only(bottom: AppSpace.s),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.m),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hideText && !_shown.contains(s.id)
                            ? s.maskedText
                            : s.text,
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: AppSpace.s),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: AppSpace.s,
                        children: [
                          if (hideText && !_shown.contains(s.id))
                            TextButton(
                              onPressed: () => setState(() => _shown.add(s.id)),
                              child: const Text('Show word'),
                            ),
                          TextButton(
                            onPressed: () => _notNow(s),
                            child: const Text('Not now'),
                          ),
                          FilledButton(
                            onPressed:
                                _busy.contains(s.id)
                                    ? null
                                    : () => _add(s, hideText),
                            child: const Text('Add rule'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (_error != null)
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            const SizedBox(height: AppSpace.m),
          ],
        );
      },
    );
  }
}

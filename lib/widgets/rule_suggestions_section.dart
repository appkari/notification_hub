import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart'
    show Provider, ProviderNotFoundException;

import '../providers/notification_provider.dart' show NotificationProvider;
import '../providers/subscription_provider.dart' show SubscriptionProvider;
import '../services/ai_rule_client.dart' show kAiRulesRequirePremium;
import '../services/rule_suggestions.dart' show RuleSuggestion;
import '../theme/app_theme.dart';
import 'premium_banner.dart' show PremiumBanner;

/// "Suggestions" cards at the top of the Rules screen.
///
/// Suggestions are worked out on the phone from the notifications the user
/// dismissed, so they need no network and cost nothing.
class RuleSuggestionsSection extends StatefulWidget {
  const RuleSuggestionsSection({
    super.key,
    this.requirePremium = kAiRulesRequirePremium,
  });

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

  SubscriptionProvider? _subscription() {
    try {
      return Provider.of<SubscriptionProvider>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  bool get _locked =>
      widget.requirePremium && !(_subscription()?.isPremium ?? false);

  Future<List<RuleSuggestion>> _load() =>
      Provider.of<NotificationProvider>(
        context,
        listen: false,
      ).loadSuggestions();

  @override
  void initState() {
    super.initState();
    if (!_locked) _future = _load();
  }

  Future<void> _add(RuleSuggestion s) async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final added = await provider.addRule(s.rule);
    if (!mounted) return;
    if (added) {
      setState(() {
        _error = null;
        _future = _load();
      });
    } else {
      setState(() => _error = 'Rule limit reached. Delete a rule first.');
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
    if (_locked) {
      // The banner needs the subscription provider; without one there is
      // nothing to upgrade, so show nothing.
      if (_subscription() == null) return const SizedBox.shrink();
      return const PremiumBanner(
        message: 'Premium suggests rules from the notifications you dismiss.',
        forceShow: true,
      );
    }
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
                      Text(s.text, style: theme.textTheme.bodyMedium),
                      const SizedBox(height: AppSpace.s),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => _notNow(s),
                            child: const Text('Not now'),
                          ),
                          const SizedBox(width: AppSpace.s),
                          FilledButton(
                            onPressed: () => _add(s),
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

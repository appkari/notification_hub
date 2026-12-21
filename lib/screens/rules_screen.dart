import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart'
    show Consumer, Provider, ProviderNotFoundException;

import '../models/rule_model.dart' show Rule;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../providers/subscription_provider.dart' show SubscriptionProvider;
import '../services/ai_rule_client.dart';
import '../services/rule_engine.dart' show StoredRule, describeRule;
import '../services/rule_store.dart' show RuleStore;
import '../theme/app_theme.dart';
import '../widgets/premium_banner.dart' show PremiumBanner;
import '../widgets/rule_suggestions_section.dart' show RuleSuggestionsSection;

/// Lists the user's rules and creates new ones from a sentence.
class RulesScreen extends StatefulWidget {
  const RulesScreen({
    super.key,
    this.client,
    this.requirePremium = kAiRulesRequirePremium,
  });

  /// Replaceable in tests.
  final AiRuleClient? client;

  /// Whether AI rules need a premium subscription. Replaceable in tests.
  final bool requirePremium;

  @override
  State<RulesScreen> createState() => _RulesScreenState();
}

class _RulesScreenState extends State<RulesScreen> {
  final TextEditingController _text = TextEditingController();
  late final AiRuleClient _client = widget.client ?? AiRuleClient();
  bool _busy = false;
  String? _error;
  bool _needsPremium = false;

  /// Rules swiped away whose delete is still being saved. They stay hidden so
  /// the dismissed row is never left in the tree.
  final _dismissed = <String>{};

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  SubscriptionProvider? _subscription(BuildContext context) {
    try {
      return Provider.of<SubscriptionProvider>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  bool _allowed(BuildContext context) {
    if (!widget.requirePremium) return true;
    return _subscription(context)?.isPremium ?? false;
  }

  Future<void> _create() async {
    final sentence = _text.text.trim();
    if (sentence.isEmpty || _busy) return;
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    // Check before spending an AI call on a rule that cannot be saved.
    if (provider.rules.length >= RuleStore.maxRules) {
      setState(() => _error = 'Rule limit reached. Delete a rule first.');
      return;
    }
    if (!_allowed(context)) {
      setState(() {
        _error = 'AI rules need a premium subscription.';
        _needsPremium = true;
      });
      return;
    }
    // The token is read from memory when the request is made, never from
    // storage. With the switch on it is required (one more restore is tried
    // when missing). With the switch off it is still sent when there is one;
    // the Worker ignores it until its own check is turned on.
    final subscription = _subscription(context);
    final PurchaseTokenSource? tokenSource =
        widget.requirePremium && subscription != null
            ? subscription.purchaseTokenForRequest
            : null;
    final String? knownToken =
        tokenSource == null ? subscription?.purchaseToken : null;
    setState(() {
      _busy = true;
      _error = null;
      _needsPremium = false;
    });
    Rule? rule;
    try {
      rule = await _client.createRule(
        sentence,
        apps: provider.knownAppNames,
        purchaseToken: knownToken,
        tokenSource: tokenSource,
      );
    } on AiRuleException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _needsPremium = e.code == 'subscription_required';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Something went wrong. Try again.');
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (rule == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text(rule!.name),
            content: Text(describeRule(rule)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Discard'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save rule'),
              ),
            ],
          ),
    );
    if (ok == true) {
      final added = await provider.addRule(rule);
      if (!mounted) return;
      if (added) {
        _text.clear();
      } else {
        setState(() => _error = 'Rule limit reached. Delete a rule first.');
      }
    }
  }

  void _delete(NotificationProvider provider, String id) {
    setState(() => _dismissed.add(id));
    final messenger = ScaffoldMessenger.of(context);
    provider
        .removeRule(id)
        .catchError((Object _) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Could not delete the rule.')),
          );
        })
        .whenComplete(() {
          // Wait for the frame that drops the swiped row, so a fast failure
          // cannot rebuild it while Flutter still counts it as dismissed.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _dismissed.remove(id));
          });
          WidgetsBinding.instance.ensureVisualUpdate();
        });
  }

  /// Opens the manual editor. It needs no network and no subscription.
  void _openEditor({StoredRule? existing}) {
    if (existing == null &&
        Provider.of<NotificationProvider>(
              context,
              listen: false,
            ).rules.length >=
            RuleStore.maxRules) {
      setState(() => _error = 'Rule limit reached. Delete a rule first.');
      return;
    }
    Navigator.pushNamed(context, '/rules/edit', arguments: existing);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Rules')),
      body: Consumer<NotificationProvider>(
        builder: (context, provider, _) {
          final rules = [
            for (final r in provider.rules)
              if (!_dismissed.contains(r.id)) r,
          ];
          return ListView(
            padding: const EdgeInsets.all(AppSpace.m),
            children: [
              _NewRuleButton(onPressed: _openEditor),
              const SizedBox(height: AppSpace.m),
              RuleSuggestionsSection(requirePremium: widget.requirePremium),
              Text(
                'Say what you want, for example "hide Swiggy promotions '
                'between 10pm and 7am".',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpace.s),
              TextField(
                controller: _text,
                maxLength: 300,
                minLines: 1,
                maxLines: 3,
                enabled: !_busy,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _create(),
                decoration: InputDecoration(
                  hintText: 'Describe a rule',
                  errorText: _error,
                  suffixIcon:
                      _busy
                          ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                          : IconButton(
                            tooltip: 'Create rule',
                            icon: const Icon(Icons.auto_awesome),
                            onPressed: _create,
                          ),
                ),
              ),
              // The suggestions teaser is the banner while the gate is locked.
              if (_needsPremium && _allowed(context))
                const PremiumBanner(
                  message: 'Subscribe to create rules with AI.',
                  forceShow: true,
                ),
              const SizedBox(height: AppSpace.s),
              Text(
                'Only your sentence and app names are sent. Notification '
                'contents stay on this phone. Rules apply to new '
                'notifications.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpace.l),
              if (rules.isEmpty)
                Center(
                  child: Text(
                    'No rules yet.',
                    style: theme.textTheme.bodySmall,
                  ),
                )
              else
                for (final stored in rules)
                  Dismissible(
                    key: ValueKey(stored.id),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: theme.colorScheme.errorContainer,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.l,
                      ),
                      child: Icon(
                        Icons.delete_outline,
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                    onDismissed: (_) => _delete(provider, stored.id),
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(stored.rule.name),
                      subtitle: Text(describeRule(stored.rule)),
                      onTap: () => _openEditor(existing: stored),
                      trailing: Semantics(
                        label:
                            '${stored.rule.name}, '
                            '${stored.enabled ? 'on' : 'off'}',
                        child: Switch(
                          value: stored.enabled,
                          onChanged:
                              (v) => provider.setRuleEnabled(stored.id, v),
                        ),
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }
}

/// Starts the manual rule editor. Always available, with or without network.
class _NewRuleButton extends StatelessWidget {
  const _NewRuleButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.add),
        label: const Text('New rule'),
      ),
    );
  }
}

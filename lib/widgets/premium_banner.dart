import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/subscription_provider.dart';
import '../theme/app_theme.dart';

class PremiumBanner extends StatelessWidget {
  final String message;
  final VoidCallback? onTap;
  final bool showUpgradeButton;

  const PremiumBanner({
    super.key,
    this.message = 'Upgrade to Premium for advanced features',
    this.onTap,
    this.showUpgradeButton = true,
  });

  @override
  Widget build(BuildContext context) {
    return Consumer<SubscriptionProvider>(
      builder: (context, subscriptionProvider, child) {
        // Don't show banner if user is already premium
        if (subscriptionProvider.isPremium) {
          return const SizedBox.shrink();
        }

        final theme = Theme.of(context);
        final scheme = theme.colorScheme;

        return Container(
          margin: const EdgeInsets.all(AppSpace.m),
          padding: const EdgeInsets.all(AppSpace.m),
          decoration: BoxDecoration(
            border: Border.all(color: scheme.outlineVariant),
            borderRadius: AppRadius.medium,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Premium Features Available',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: AppSpace.xs),
                    Text(message, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              if (showUpgradeButton) ...[
                const SizedBox(width: AppSpace.s),
                FilledButton(
                  onPressed:
                      onTap ??
                      () => Navigator.pushNamed(context, '/subscription'),
                  child: const Text('Upgrade'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

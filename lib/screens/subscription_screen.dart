import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/subscription_provider.dart';
import '../models/subscription_model.dart';
import '../theme/app_theme.dart';

class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key});

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Premium Subscription')),
      body: Consumer<SubscriptionProvider>(
        builder: (context, subscriptionProvider, child) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpace.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeader(subscriptionProvider),
                _buildPricing(subscriptionProvider),
                if (subscriptionProvider.isPremium)
                  _buildSubscriptionStatus(subscriptionProvider),
                _buildFeaturesList(),
                const SizedBox(height: AppSpace.l),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader(SubscriptionProvider subscriptionProvider) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            subscriptionProvider.isPremium
                ? 'Premium Active'
                : 'Unlock Premium',
            style: theme.textTheme.displaySmall,
          ),
          const SizedBox(height: AppSpace.s),
          Text(
            subscriptionProvider.isPremium
                ? 'Enjoy all premium features'
                : 'Get advanced features for just ₹1/month',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeaturesList() {
    final features = [
      _FeatureItem(
        title: 'Advanced Notifications',
        description: 'Enhanced notification management and categorization',
      ),
      _FeatureItem(
        title: 'Detailed Analytics',
        description: 'Get insights into your notification patterns',
      ),
      _FeatureItem(
        title: 'Cloud Backup',
        description: 'Automatic backup of your notification data',
      ),
      _FeatureItem(
        title: 'Custom Themes',
        description: 'Multiple themes and customization options',
      ),
      _FeatureItem(
        title: 'Priority Filtering',
        description: 'Smart filtering and priority-based sorting',
      ),
      _FeatureItem(
        title: 'Priority Support',
        description: '24/7 premium customer support',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpace.l),
        Text(
          'Premium Features',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: AppSpace.s),
        for (final feature in features) _buildFeatureItem(feature),
      ],
    );
  }

  Widget _buildFeatureItem(_FeatureItem feature) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.m),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(feature.title, style: textTheme.titleSmall),
                const SizedBox(height: AppSpace.xs),
                Text(feature.description, style: textTheme.bodySmall),
              ],
            ),
          ),
        ),
        const Divider(),
      ],
    );
  }

  Widget _buildPricing(SubscriptionProvider subscriptionProvider) {
    if (subscriptionProvider.isPremium) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(AppSpace.l),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: AppRadius.medium,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Monthly Premium', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpace.s),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('₹1', style: theme.textTheme.displaySmall),
              const SizedBox(width: AppSpace.xs),
              Text('/month', style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            'Billed monthly • Cancel anytime',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpace.l),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed:
                  subscriptionProvider.isLoading
                      ? null
                      : () => _handlePurchase(subscriptionProvider),
              child:
                  subscriptionProvider.isLoading
                      ? SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: scheme.onPrimary,
                        ),
                      )
                      : const Text('Subscribe Now'),
            ),
          ),
          if (subscriptionProvider.error != null) ...[
            const SizedBox(height: AppSpace.m),
            Container(
              padding: const EdgeInsets.all(AppSpace.s + AppSpace.xs),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: AppRadius.small,
              ),
              child: Row(
                children: [
                  Icon(Icons.error_outline, color: scheme.onErrorContainer),
                  const SizedBox(width: AppSpace.s),
                  Expanded(
                    child: Text(
                      subscriptionProvider.error!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSubscriptionStatus(SubscriptionProvider subscriptionProvider) {
    final subscription = subscriptionProvider.currentSubscription;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Subscription Status',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: AppSpace.s),
        _buildStatusRow('Status', _getStatusText(subscription.status)),
        if (subscription.startDate != null)
          _buildStatusRow('Started', _formatDate(subscription.startDate!)),
        if (subscription.nextBillingDate != null)
          _buildStatusRow(
            'Next Billing',
            _formatDate(subscription.nextBillingDate!),
          ),
        _buildStatusRow(
          'Price',
          '₹${subscription.price.toStringAsFixed(0)}/month',
        ),
      ],
    );
  }

  Widget _buildStatusRow(String label, String value) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.s + 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: textTheme.bodySmall),
              Text(value, style: textTheme.titleSmall),
            ],
          ),
        ),
        const Divider(),
      ],
    );
  }

  String _getStatusText(SubscriptionStatus status) {
    switch (status) {
      case SubscriptionStatus.active:
        return 'Active';
      case SubscriptionStatus.expired:
        return 'Expired';
      case SubscriptionStatus.cancelled:
        return 'Cancelled';
      case SubscriptionStatus.pending:
        return 'Pending';
      case SubscriptionStatus.free:
        return 'Free';
    }
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year}';
  }

  Future<void> _handlePurchase(
    SubscriptionProvider subscriptionProvider,
  ) async {
    final success = await subscriptionProvider.purchaseSubscription();

    if (success) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Purchase started. Premium will activate after store confirmation.',
            ),
          ),
        );
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              subscriptionProvider.error ?? 'Failed to purchase subscription',
            ),
          ),
        );
      }
    }
  }
}

class _FeatureItem {
  final String title;
  final String description;

  _FeatureItem({required this.title, required this.description});
}

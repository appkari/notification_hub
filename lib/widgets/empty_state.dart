import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart' show AppRadius, AppSpace;

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.l),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: AppRadius.medium,
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Icon(icon, size: 22, color: scheme.onSurface),
              ),
              const SizedBox(height: AppSpace.m),
              Text(title, style: theme.textTheme.headlineMedium),
              const SizedBox(height: AppSpace.s),
              Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (action != null) ...[
                const SizedBox(height: AppSpace.l),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

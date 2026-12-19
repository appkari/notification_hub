import 'package:material_ui/material_ui.dart';

/// Explains why Notification Hub needs notification access and offers to open
/// the system screen. Returns true when the user chose to allow it.
Future<bool> showNotificationAccessSheet(BuildContext context) async {
  final allow = await showModalBottomSheet<bool>(
    context: context,
    isDismissible: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.notifications_active_outlined,
                  size: 36,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  'Allow notification access',
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  'Notification Hub saves your notifications so you can find '
                  'them later. Android needs you to allow this once, and asks '
                  'again after a reinstall. Tap Allow access, then switch on '
                  '"Notification Hub" in the list.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(sheetContext, true),
                    child: const Text('Allow access'),
                  ),
                ),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheetContext, false),
                    child: const Text('Not now'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
  return allow ?? false;
}

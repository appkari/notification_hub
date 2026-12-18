import 'package:material_ui/material_ui.dart'
    show
        BuildContext,
        FilledButton,
        Icons,
        ScaffoldMessenger,
        SnackBar,
        SnackBarAction,
        Text,
        Widget,
        StatelessWidget;
import 'package:provider/provider.dart' show Provider;

import '../../providers/notification_provider.dart' show NotificationProvider;
import '../empty_state.dart' show EmptyState;

class PermissionRequestWidget extends StatelessWidget {
  const PermissionRequestWidget({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<NotificationProvider>(context);

    return EmptyState(
      icon: Icons.notifications_none,
      title: 'Notification Access Required',
      message:
          'This app needs notification access permissions to capture and display notifications.',
      action: FilledButton(
        onPressed: () {
          provider.openNotificationSettings();
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(
              SnackBar(
                content: const Text(
                  'Enable "Notification Hub" in the list, then return to the app',
                ),
                duration: const Duration(seconds: 8),
                action: SnackBarAction(
                  label: 'Open Settings',
                  onPressed: provider.openNotificationSettings,
                ),
              ),
            );
        },
        child: const Text('Grant Permission'),
      ),
    );
  }
}

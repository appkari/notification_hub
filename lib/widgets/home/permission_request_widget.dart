import 'package:material_ui/material_ui.dart'
    show
        AppLifecycleListener,
        BuildContext,
        FilledButton,
        Icons,
        ScaffoldMessenger,
        SnackBar,
        SnackBarAction,
        SizedBox,
        State,
        StatefulWidget,
        Text,
        Widget;
import 'package:provider/provider.dart' show Provider;

import '../../providers/notification_provider.dart' show NotificationProvider;
import '../empty_state.dart' show EmptyState;

/// Shown on the home screen while nothing is being captured: either Android has
/// not given access, or capture is switched off in Settings.
class PermissionRequestWidget extends StatefulWidget {
  const PermissionRequestWidget({super.key});

  @override
  State<PermissionRequestWidget> createState() =>
      _PermissionRequestWidgetState();
}

class _PermissionRequestWidgetState extends State<PermissionRequestWidget> {
  /// Null until Android has answered.
  bool? _hasAccess;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The user may grant or take away access in system settings and come back.
    _lifecycle = AppLifecycleListener(onResume: _checkAccess);
    _checkAccess();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _checkAccess() async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final hasAccess = await provider.hasNotificationAccess();
    if (mounted) setState(() => _hasAccess = hasAccess);
  }

  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<NotificationProvider>(context);
    final hasAccess = _hasAccess;
    if (hasAccess == null) return const SizedBox.shrink();

    if (hasAccess) {
      return EmptyState(
        icon: Icons.notifications_paused_outlined,
        title: 'Capture is off',
        message:
            'Notification Hub is not capturing notifications. Turn it on to see them here.',
        action: FilledButton(
          onPressed: provider.startListening,
          child: const Text('Turn on'),
        ),
      );
    }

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

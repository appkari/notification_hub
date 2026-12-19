import 'package:material_ui/material_ui.dart'
    show
        AlertDialog,
        AppBar,
        BuildContext,
        Center,
        CircularProgressIndicator,
        Column,
        Expanded,
        MaterialBanner,
        Colors,
        AnimationController,
        SingleTickerProviderStateMixin,
        Icon,
        IconButton,
        Icons,
        MaterialPageRoute,
        Navigator,
        Scaffold,
        ScaffoldMessenger,
        SnackBar,
        Stack,
        SnackBarAction,
        State,
        StatefulWidget,
        Text,
        Theme,
        TextButton,
        Widget,
        WidgetsBinding,
        showDialog;
import 'package:provider/provider.dart' show Consumer, Provider;

import '../providers/notification_provider.dart' show NotificationProvider;
import '../services/new_apps_service.dart' show NewAppsService;
import '../widgets/new_apps_dialog.dart' show showNewAppsDialog;
import '../widgets/notification_access_sheet.dart'
    show showNotificationAccessSheet;
import '../theme/gradients.dart' show AuroraBackground, GradientText;
import '../widgets/empty_state.dart' show EmptyState;
import 'notification_history_screen.dart' show NotificationHistoryScreen;

import '../widgets/home/permission_request_widget.dart';
import '../widgets/home/notification_list_view.dart';
import '../widgets/home/draggable_clear_button.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.newAppsService});

  /// Replaceable in tests.
  final NewAppsService? newAppsService;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  /// Slides the saved groups away before they are cleared.
  late final AnimationController _sweep;

  @override
  void initState() {
    super.initState();
    _sweep = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _askOnOpen());
  }

  Future<void> _askOnOpen() async {
    final openedSystemScreen = await _askForNotificationAccess();
    // The system screen is in front now, so the new-app question waits for the
    // next open instead of appearing behind it.
    if (!mounted || openedSystemScreen) return;
    await _askAboutNewApps();
  }

  /// A new install or a reinstall starts without notification access, so ask
  /// for it once each time the app opens until it is granted.
  /// Returns true when the system settings screen was opened.
  Future<bool> _askForNotificationAccess() async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    if (await provider.hasNotificationAccess() || !mounted) return false;
    final allow = await showNotificationAccessSheet(context);
    if (allow) await provider.openNotificationSettings();
    return allow;
  }

  /// Offers to exclude apps installed since the last visit. Tracking is the
  /// default, so closing the dialog by "Done" with nothing changed keeps them.
  Future<void> _askAboutNewApps() async {
    final service = widget.newAppsService ?? NewAppsService();
    final newApps = await service.checkForNewApps();
    if (newApps.isEmpty || !mounted) return;
    final excluded = await showNewAppsDialog(context, newApps);
    if (!mounted) return;
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    for (final pkg in excluded) {
      await provider.excludeApp(pkg);
    }
    await service.markKnown(newApps);
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  /// True while a clear-all is running, so a second tap cannot start another.
  bool _clearing = false;

  Future<void> _confirmClearAllNotifications(
    BuildContext context,
    NotificationProvider provider,
  ) async {
    if (_clearing) return;
    _clearing = true;
    try {
      await _confirmAndClear(context, provider);
    } finally {
      _clearing = false;
    }
  }

  Future<void> _confirmAndClear(
    BuildContext context,
    NotificationProvider provider,
  ) async {
    final shouldClear = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Clear All Notifications'),
            content: const Text(
              'Are you sure you want to clear all notifications? This action cannot be undone.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Clear All'),
              ),
            ],
          ),
    );

    if (shouldClear != true || !mounted) return;

    await _sweep.forward(from: 0);
    final cleared = await provider.clearAllNotifications();
    if (mounted) _sweep.value = 0;

    if (!mounted) return;
    ScaffoldMessenger.of(this.context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text('${cleared.length} notifications cleared'),
          action: SnackBarAction(
            label: 'UNDO',
            onPressed: () async {
              await provider.restoreNotifications(cleared);
            },
          ),
          duration: const Duration(seconds: 5),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<NotificationProvider>(
      builder: (context, provider, child) {
        final groupedNotifications = provider.getNotificationsByApp();
        final showClearAllButton =
            provider.isListening && groupedNotifications.isNotEmpty;

        return AuroraBackground(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(
              backgroundColor: Colors.transparent,
              title: GradientText(
                'Notification Hub',
                style: Theme.of(context).appBarTheme.titleTextStyle,
              ),
              actions: [
                IconButton(
                  icon: const Icon(Icons.settings_outlined),
                  tooltip: 'Settings',
                  onPressed: () {
                    Navigator.pushNamed(context, '/settings');
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.history),
                  tooltip: 'Notification History',
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const NotificationHistoryScreen(),
                      ),
                    );
                  },
                ),
              ],
            ),
            body: () {
              if (!provider.isInitialized) {
                return const Center(child: CircularProgressIndicator());
              }

              if (provider.initError != null) {
                return Center(
                  child: EmptyState(
                    icon: Icons.error_outline,
                    title: 'Could not start',
                    message: provider.initError!,
                    action: TextButton(
                      onPressed: provider.retryInitialize,
                      child: const Text('Retry'),
                    ),
                  ),
                );
              }

              if (!provider.isListening) {
                return const PermissionRequestWidget();
              }

              final list = Stack(
                children: [
                  NotificationListView(sweep: _sweep),
                  if (showClearAllButton)
                    DraggableClearButton(
                      onPressed:
                          () =>
                              _confirmClearAllNotifications(context, provider),
                    ),
                ],
              );
              final loadError = provider.loadError;
              if (loadError == null) return list;
              return Column(
                children: [
                  MaterialBanner(
                    content: Text(loadError),
                    leading: const Icon(Icons.error_outline),
                    actions: [
                      TextButton(
                        onPressed: provider.reloadAll,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                  Expanded(child: list),
                ],
              );
            }(),
          ),
        );
      },
    );
  }
}

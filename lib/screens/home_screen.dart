import 'package:material_ui/material_ui.dart'
    show
        AlertDialog,
        AppBar,
        BuildContext,
        Center,
        GlobalKey,
        CircularProgressIndicator,
        Column,
        Expanded,
        MaterialBanner,
        Colors,
        AnimationController,
        SingleTickerProviderStateMixin,
        Icon,
        IconButton,
        ListenableBuilder,
        PopScope,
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

import '../models/notification_model.dart' show AppNotification;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../services/share_service.dart' show ShareService;
import 'notification_detail_screen.dart' show NotificationDetailScreen;
import '../utils/notification_selection.dart' show NotificationSelection;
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
    _selection.dispose();
    _sweep.dispose();
    super.dispose();
  }

  final _selection = NotificationSelection();
  final _list = GlobalKey<NotificationListViewState>();

  /// Notifications currently selected, looked up in the live list.
  List<AppNotification> _selectedNow(NotificationProvider provider) =>
      _selection.resolve(
        provider.getNotificationsByApp().values.expand((e) => e),
      );

  void _selectAll() {
    final items = _list.currentState?.visibleNotifications();
    if (items != null) _selection.selectAll(items);
  }

  Future<void> _saveSelected(NotificationProvider provider) async {
    final items = _selectedNow(provider);
    if (items.isEmpty) return;
    final save = !NotificationSelection.allSaved(items);
    final refs = [for (final n in items) (n.packageName, n.id)];
    final messenger = ScaffoldMessenger.of(context);
    _selection.clear();
    final count = await provider.setSavedMany(refs, save);
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '$count notification${count == 1 ? '' : 's'} '
            '${save ? 'saved' : 'unsaved'}',
          ),
          duration: const Duration(seconds: 3),
        ),
      );
  }

  Future<void> _shareSelected(NotificationProvider provider) async {
    final items = _selectedNow(provider);
    if (items.isEmpty) return;
    _selection.clear();
    await ShareService.shareMany(items);
  }

  Future<void> _dismissSelected(NotificationProvider provider) async {
    final items = _selectedNow(provider);
    if (items.isEmpty) return;
    final refs = [for (final n in items) (n.packageName, n.id)];
    final messenger = ScaffoldMessenger.of(context);
    _selection.clear();
    final removed = await provider.dismissMany(refs);
    if (removed.isEmpty) return;
    // The snackbar must show even if this screen is gone, or there is no undo.
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '${removed.length} notification${removed.length == 1 ? '' : 's'} '
            'dismissed',
          ),
          action: SnackBarAction(
            label: 'UNDO',
            onPressed: () async {
              await provider.restoreNotifications(removed);
            },
          ),
          duration: const Duration(seconds: 5),
        ),
      );
  }

  void _openDetails(AppNotification notification) {
    _selection.clear();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NotificationDetailScreen(notification: notification),
      ),
    );
  }

  AppBar _selectionAppBar(NotificationProvider provider) {
    final items = _selectedNow(provider);
    final allSaved = NotificationSelection.allSaved(items);
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        tooltip: 'Close selection',
        onPressed: _selection.clear,
      ),
      title: Text('${_selection.length} selected'),
      actions: [
        // Long press no longer opens the detail screen (it starts selecting),
        // so a single selected row offers it here.
        if (items.length == 1)
          IconButton(
            icon: const Icon(Icons.info_outline),
            tooltip: 'Details',
            onPressed: () => _openDetails(items.single),
          ),
        IconButton(
          icon: const Icon(Icons.select_all),
          tooltip: 'Select all',
          onPressed: _selectAll,
        ),
        IconButton(
          icon: Icon(allSaved ? Icons.bookmark_remove : Icons.bookmark_add),
          tooltip: allSaved ? 'Unsave' : 'Save',
          onPressed: () => _saveSelected(provider),
        ),
        IconButton(
          icon: const Icon(Icons.share),
          tooltip: 'Share',
          onPressed: () => _shareSelected(provider),
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: 'Dismiss',
          onPressed: () => _dismissSelected(provider),
        ),
      ],
    );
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
              'Are you sure you want to clear all notifications? This action '
              'cannot be undone. Snoozed notifications and those held for '
              'quiet hours are not cleared.',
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

        // Drop selected rows that disappeared (e.g. removed by their app).
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_selection.isActive) return;
          _selection.retainOnly(
            provider.getNotificationsByApp().values.expand((e) => e),
          );
        });

        return ListenableBuilder(
          listenable: _selection,
          builder:
              (context, _) => PopScope(
                canPop: !_selection.isActive,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) _selection.clear();
                },
                child: AuroraBackground(
                  child: Scaffold(
                    backgroundColor: Colors.transparent,
                    appBar:
                        _selection.isActive
                            ? _selectionAppBar(provider)
                            : AppBar(
                              backgroundColor: Colors.transparent,
                              title: GradientText(
                                'Notification Hub',
                                style:
                                    Theme.of(
                                      context,
                                    ).appBarTheme.titleTextStyle,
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
                                        builder:
                                            (context) =>
                                                const NotificationHistoryScreen(),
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
                          NotificationListView(
                            key: _list,
                            sweep: _sweep,
                            selection: _selection,
                          ),
                          if (showClearAllButton && !_selection.isActive)
                            DraggableClearButton(
                              onPressed:
                                  () => _confirmClearAllNotifications(
                                    context,
                                    provider,
                                  ),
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
                ),
              ),
        );
      },
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Provider, Selector;

import '../providers/notification_provider.dart' show NotificationProvider;
import '../services/notification_service.dart' show NotificationService;
import 'home_screen.dart' show HomeScreen;
import 'notification_history_screen.dart' show NotificationHistoryScreen;
import 'saved_notifications_screen.dart' show SavedNotificationsScreen;
import 'settings_screen.dart' show SettingsScreen;
import 'snoozed_screen.dart' show SnoozedScreen;

/// The bottom navigation bar and the screens behind it.
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.inbox = const HomeScreen()});

  /// Replaceable in tests.
  final Widget inbox;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _snoozed = 2;

  int _index = 0;
  final _visited = <int>{0};
  late final NotificationService _service;

  @override
  void initState() {
    super.initState();
    _service =
        Provider.of<NotificationProvider>(
          context,
          listen: false,
        ).notificationService;
    _service.openTabRequests.addListener(_openRequested);
    _openRequested();
  }

  @override
  void dispose() {
    _service.openTabRequests.removeListener(_openRequested);
    super.dispose();
  }

  Future<void> _openRequested() async {
    final tab = await _service.takeLaunchTab();
    if (!mounted || tab != 'snoozed') return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _select(_snoozed);
  }

  void _select(int index) => setState(() {
    _index = index;
    _visited.add(index);
  });

  Widget _page(int index) => switch (index) {
    0 => widget.inbox,
    1 => const SavedNotificationsScreen(),
    // Built afresh on each visit, so it reads what Android holds now.
    _snoozed =>
      _index == _snoozed ? const SnoozedScreen() : const SizedBox.shrink(),
    3 => const NotificationHistoryScreen(),
    _ => const SettingsScreen(),
  };

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _index,
          children: [
            for (var i = 0; i < 5; i++)
              _visited.contains(i) ? _page(i) : const SizedBox.shrink(),
          ],
        ),
        bottomNavigationBar: Selector<NotificationProvider, int>(
          selector: (_, provider) => provider.unreadSnoozeCount,
          builder: (context, unread, _) {
            // Opening the Snoozed tab, or a snooze ending while on it, clears
            // the badge.
            if (_index == _snoozed && unread > 0) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!context.mounted) return;
                Provider.of<NotificationProvider>(
                  context,
                  listen: false,
                ).markSnoozesSeen();
              });
            }
            return NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: _select,
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.inbox_outlined),
                  selectedIcon: Icon(Icons.inbox),
                  label: 'Inbox',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.bookmark_border),
                  selectedIcon: Icon(Icons.bookmark),
                  label: 'Saved',
                ),
                NavigationDestination(
                  icon: Badge.count(
                    count: unread,
                    isLabelVisible: unread > 0,
                    child: const Icon(Icons.snooze),
                  ),
                  label: 'Snoozed',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.history),
                  label: 'History',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: 'Settings',
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

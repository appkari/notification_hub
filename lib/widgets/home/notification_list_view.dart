import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/notification_provider.dart';
import '../../theme/app_theme.dart' show AppSpace;
import 'app_notification_card.dart';
import 'notification_bar_view.dart';

class NotificationListView extends StatefulWidget {
  const NotificationListView({super.key});

  @override
  State<NotificationListView> createState() => _NotificationListViewState();
}

class _NotificationListViewState extends State<NotificationListView> {
  final _bar = GlobalKey<NotificationBarViewState>();

  @override
  Widget build(BuildContext context) {
    return Consumer<NotificationProvider>(
      builder: (context, provider, child) {
        final groupedNotifications = provider.getNotificationsByApp();
        final appEntries =
            groupedNotifications.entries
                .where((entry) => entry.value.isNotEmpty)
                .toList();

        // getNotificationsByApp() already sorts each group descending, so
        // [0] is the newest notification — no need to fold across all items.
        appEntries.sort(
          (a, b) => b.value.first.timestamp.compareTo(a.value.first.timestamp),
        );

        return RefreshIndicator(
          onRefresh: () async {
            await provider.loadNotifications();
            await _bar.currentState?.refresh();
          },
          child: Column(
            children: [
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 96),
                  itemCount: appEntries.length + (appEntries.isEmpty ? 2 : 1),
                  addAutomaticKeepAlives: false,
                  addRepaintBoundaries: true,
                  itemBuilder: (context, index) {
                    // Below the saved notifications, like the Silent section
                    // of the notification shade.
                    if (appEntries.isEmpty && index == 0) {
                      final theme = Theme.of(context);
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpace.m,
                          AppSpace.l,
                          AppSpace.m,
                          0,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Nothing saved yet',
                              style: theme.textTheme.headlineMedium,
                            ),
                            const SizedBox(height: AppSpace.s),
                            Text(
                              'No notifications yet. Notifications will appear here as they arrive.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    if (index ==
                        appEntries.length + (appEntries.isEmpty ? 1 : 0)) {
                      return NotificationBarView(key: _bar);
                    }
                    final packageName = appEntries[index].key;
                    // Already sorted descending by getNotificationsByApp().
                    final appNotifications = appEntries[index].value;
                    if (appNotifications.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return AppNotificationCard(
                      key: ValueKey(packageName),
                      packageName: packageName,
                      appNotifications: appNotifications,
                    );
                  },
                ),
              ),
              if (provider.isLoadingMore)
                const Padding(
                  padding: EdgeInsets.all(16.0),
                  child: CircularProgressIndicator(),
                ),
            ],
          ),
        );
      },
    );
  }
}

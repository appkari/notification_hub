import 'dart:convert' show base64Decode;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Consumer;

import '../models/notification_model.dart' show AppNotification;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../theme/app_theme.dart';
import '../utils/notification_search.dart'
    show bodyMaskedWith, notificationMatches;
import '../widgets/privacy/privacy_lock_gate.dart' show PrivacyScope;
import '../widgets/home/notification_item_widget.dart';

class NotificationHistoryScreen extends StatefulWidget {
  const NotificationHistoryScreen({super.key});

  @override
  State<NotificationHistoryScreen> createState() =>
      _NotificationHistoryScreenState();
}

class _NotificationHistoryScreenState extends State<NotificationHistoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Widget _icon(BuildContext context, String appName, String? iconData) {
    final scheme = Theme.of(context).colorScheme;
    Widget fallback() => Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        appName.isEmpty ? '?' : appName.characters.first.toUpperCase(),
        style: Theme.of(context).textTheme.titleSmall,
      ),
    );
    if (iconData == null || iconData.isEmpty) return fallback();
    try {
      return ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: Image.memory(
          base64Decode(iconData),
          width: 36,
          height: 36,
          gaplessPlayback: true,
        ),
      );
    } catch (e) {
      return fallback();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Notification History')),
      body: Consumer<NotificationProvider>(
        builder: (context, provider, child) {
          final allHistory = provider.notificationHistory;
          if (allHistory.isEmpty) {
            return Center(
              child: Text(
                'No cleared notifications.',
                style: theme.textTheme.bodySmall,
              ),
            );
          }
          final history =
              allHistory
                  .where(
                    (n) => notificationMatches(
                      n,
                      _query,
                      bodyMasked: bodyMaskedWith(
                        PrivacyScope.maybeOf(context)?.isMasked,
                      ),
                    ),
                  )
                  .toList();
          // Group by package to avoid merging separate apps with the same label.
          final Map<String, List<AppNotification>> grouped = {};
          for (final n in history) {
            grouped.putIfAbsent(n.packageName, () => []).add(n);
          }
          final apps =
              grouped.keys.toList()..sort(
                (a, b) => grouped[b]!.first.timestamp.compareTo(
                  grouped[a]!.first.timestamp,
                ),
              );
          final searchField = Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.m,
              AppSpace.s,
              AppSpace.m,
              AppSpace.xs,
            ),
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search title, text, app or channel',
                prefixIcon: const Icon(Icons.search),
                suffixIcon:
                    _query.isEmpty
                        ? null
                        : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                        ),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          );
          if (history.isEmpty) {
            return Column(
              children: [
                searchField,
                Expanded(
                  child: Center(
                    child: Text(
                      'No matches for "$_query".',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ),
              ],
            );
          }
          final list = ListView.separated(
            padding: const EdgeInsets.only(bottom: AppSpace.l),
            itemCount: apps.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (context, index) {
              final packageName = apps[index];
              final appNotifications = grouped[packageName]!;
              final appName = appNotifications.first.appName;
              final iconData = appNotifications.first.iconData;
              final groupedByChannel = provider.getNotificationsByChannel(
                appNotifications,
              );
              final channelEntries =
                  groupedByChannel.entries.toList()..sort((a, b) {
                    final channelA =
                        provider
                            .displayChannelName(a.value.first)
                            .toLowerCase();
                    final channelB =
                        provider
                            .displayChannelName(b.value.first)
                            .toLowerCase();
                    return channelA.compareTo(channelB);
                  });
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.m,
                      AppSpace.m,
                      AppSpace.m,
                      AppSpace.xs,
                    ),
                    child: Row(
                      children: [
                        _icon(context, appName, iconData),
                        const SizedBox(width: AppSpace.m),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                appName,
                                style: theme.textTheme.titleMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                '${appNotifications.length} cleared',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final entry in channelEntries) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.m,
                        AppSpace.s,
                        AppSpace.m,
                        0,
                      ),
                      child: Text(
                        '${provider.displayChannelName(entry.value.first)} (${entry.value.length})',
                        style: theme.textTheme.labelMedium,
                      ),
                    ),
                    for (final notification in entry.value)
                      NotificationItemWidget(
                        notification: notification,
                        enableInteractions: false,
                      ),
                  ],
                  const SizedBox(height: AppSpace.s),
                ],
              );
            },
          );
          return Column(children: [searchField, Expanded(child: list)]);
        },
      ),
    );
  }
}

import 'dart:convert' show base64Decode;

import 'package:flutter/foundation.dart' show Uint8List, VoidCallback;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Consumer, Provider;

import '../../models/notification_model.dart' show AppNotification;
import '../../providers/notification_provider.dart' show NotificationProvider;
import '../../theme/app_theme.dart' show AppSpace;
import '../../utils/notification_selection.dart' show NotificationSelection;
import '../app_icon.dart' show AppIcon;
import 'notification_item.dart' show DismissibleNotificationItem;

/// One app's saved notifications: a header row with the app icon, name and
/// count, then the notifications grouped by channel. Flat, separated from the
/// next app by a hairline. Swipe the whole group away to clear the app.
class AppNotificationCard extends StatefulWidget {
  final String packageName;
  final List<AppNotification> appNotifications;
  final VoidCallback? onDismissed;

  /// False hides the swipe-to-clear gesture. Swiping clears every notification
  /// of the app, so it is off while the list shows only some of them.
  final bool dismissible;

  /// Selection state of the home screen. While it is active the header and
  /// channel rows do nothing, so a tap cannot leave selection mode by accident.
  final NotificationSelection? selection;

  const AppNotificationCard({
    super.key,
    required this.packageName,
    required this.appNotifications,
    this.onDismissed,
    this.dismissible = true,
    this.selection,
  });

  @override
  AppNotificationCardState createState() => AppNotificationCardState();
}

class AppNotificationCardState extends State<AppNotificationCard> {
  Future<void> _showExcludeAppDialog(String packageName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Exclude App'),
            content: const Text(
              'Do you want to exclude this app from notification capture? Notifications from this app will no longer be collected.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Exclude'),
              ),
            ],
          ),
    );

    if (confirmed != true || !mounted) return;

    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final removed = await provider.excludeApp(packageName);

    if (!mounted) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text('App will no longer be tracked'),
          action: SnackBarAction(
            label: 'UNDO',
            onPressed: () async {
              await provider.includeApp(packageName);
              await provider.restoreNotifications(removed);
            },
          ),
          duration: const Duration(seconds: 5),
        ),
      );
  }

  Future<void> _showAppActionsSheet(String packageName, String appName) async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);

    Future<void> handleAction(Future<bool> Function() action) async {
      Navigator.pop(context);
      final success = await action();
      if (!mounted || success) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open settings for $appName'),
          duration: const Duration(seconds: 2),
        ),
      );
    }

    await showModalBottomSheet<void>(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.block_outlined),
                title: const Text('Exclude app'),
                onTap: () async {
                  Navigator.pop(context);
                  await _showExcludeAppDialog(packageName);
                },
              ),
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('Notification settings'),
                onTap:
                    () => handleAction(
                      () => provider.openAppNotificationSettings(packageName),
                    ),
              ),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('App info'),
                onTap:
                    () => handleAction(() => provider.openAppInfo(packageName)),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showChannelActionsSheet({
    required String appName,
    required String channelId,
    required String channelLabel,
  }) async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);

    await showModalBottomSheet<void>(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.block_outlined),
                title: const Text('Exclude channel'),
                subtitle: Text(channelLabel),
                onTap: () async {
                  Navigator.pop(context);
                  try {
                    await provider.setChannelEnabled(
                      packageName: widget.packageName,
                      channelId: channelId,
                      enabled: false,
                    );
                  } catch (_) {
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text('Could not save the channel setting'),
                      ),
                    );
                    return;
                  }
                  if (!mounted) return;
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text(
                        '$channelLabel in $appName will be ignored',
                      ),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('Notification settings'),
                subtitle: Text(channelLabel),
                onTap: () async {
                  Navigator.pop(context);
                  final success = await provider
                      .openChannelNotificationSettings(
                        packageName: widget.packageName,
                        channelId: channelId,
                      );
                  if (!mounted || success) return;
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('Could not open channel settings'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  String _headerSummary(NotificationProvider provider) {
    final channelCount =
        provider.getNotificationsByChannel(widget.appNotifications).length;
    final channelText = '$channelCount channel${channelCount == 1 ? '' : 's'}';
    return channelCount > 1 ? channelText : '';
  }

  Uint8List? _embeddedIcon(AppNotification n) {
    final data = n.iconData;
    if (data == null || data.isEmpty) return null;
    try {
      return base64Decode(data);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final selection = widget.selection;
    if (selection == null) return _buildCard(context);
    return ListenableBuilder(
      listenable: selection,
      builder: (context, _) => _buildCard(context),
    );
  }

  Widget _buildCard(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final newest = widget.appNotifications.first;
    final appName =
        (newest.appName.isNotEmpty && newest.appName != newest.packageName)
            ? newest.appName
            : widget.packageName.split('.').last;

    return Dismissible(
      key: ValueKey(widget.packageName),
      direction:
          widget.dismissible && !(widget.selection?.isActive ?? false)
              ? DismissDirection.horizontal
              : DismissDirection.none,
      background: _swipeBackground(scheme, Alignment.centerLeft),
      secondaryBackground: _swipeBackground(scheme, Alignment.centerRight),
      onDismissed: (direction) async {
        final provider = Provider.of<NotificationProvider>(
          context,
          listen: false,
        );
        final messenger = ScaffoldMessenger.of(context);
        final cleared = await provider.clearAppNotifications(
          widget.packageName,
        );
        // The card is already gone from the list by now, so it is normal that
        // this State is unmounted. The snackbar must still show, or the user
        // gets no way to undo.
        if (mounted) widget.onDismissed?.call();
        messenger
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text('All notifications for $appName cleared'),
              action: SnackBarAction(
                label: 'UNDO',
                onPressed: () async {
                  await provider.restoreNotifications(cleared);
                },
              ),
              duration: const Duration(seconds: 5),
            ),
          );
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Consumer<NotificationProvider>(
                builder: (context, provider, _) {
                  final summary = _headerSummary(provider);
                  final selecting = widget.selection?.isActive ?? false;
                  return InkWell(
                    onTap:
                        selecting
                            ? null
                            : () async {
                              final success = await provider.launchApp(
                                widget.packageName,
                              );
                              if (!success) {
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Could not launch $appName'),
                                    duration: const Duration(seconds: 2),
                                  ),
                                );
                              }
                            },
                    onLongPress:
                        selecting
                            ? null
                            : () => _showAppActionsSheet(
                              widget.packageName,
                              appName,
                            ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.m,
                        AppSpace.m,
                        AppSpace.m,
                        AppSpace.s,
                      ),
                      child: Row(
                        children: [
                          AppIcon(
                            packageName: widget.packageName,
                            label: appName,
                            fallbackBytes: _embeddedIcon(newest),
                          ),
                          const SizedBox(width: 12),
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
                                if (summary.isNotEmpty)
                                  Text(
                                    summary,
                                    style: theme.textTheme.bodySmall,
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            '${widget.appNotifications.length}',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              Consumer<NotificationProvider>(
                builder: (context, provider, _) {
                  final groupedByChannel = provider.getNotificationsByChannel(
                    widget.appNotifications,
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
                  final showChannelLabels = channelEntries.length > 1;

                  return Column(
                    children: [
                      for (final entry in channelEntries) ...[
                        if (showChannelLabels)
                          _channelLabel(
                            context,
                            provider,
                            appName,
                            entry.value,
                          ),
                        for (final notification in entry.value)
                          DismissibleNotificationItem(
                            // Without a key, State is matched by position, so after
                            // one item is swiped away the next one inherits its
                            // "dismissed" flag and disappears.
                            key: ValueKey(notification.rowKey),
                            notification: notification,
                            selection: widget.selection,
                            onDismissed: (notificationId) {},
                          ),
                      ],
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _channelLabel(
    BuildContext context,
    NotificationProvider provider,
    String appName,
    List<AppNotification> channelNotifications,
  ) {
    final theme = Theme.of(context);
    final label = provider.displayChannelName(channelNotifications.first);
    final channelId = channelNotifications.first.channelId;
    final hasChannel =
        channelId != null &&
        channelId.isNotEmpty &&
        !(widget.selection?.isActive ?? false);
    return InkWell(
      onTap:
          hasChannel
              ? () async {
                final success = await provider.openChannelNotificationSettings(
                  packageName: widget.packageName,
                  channelId: channelId,
                );
                if (!context.mounted || success) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Could not open channel settings'),
                    duration: Duration(seconds: 2),
                  ),
                );
              }
              : null,
      onLongPress:
          hasChannel
              ? () => _showChannelActionsSheet(
                appName: appName,
                channelId: channelId,
                channelLabel: label,
              )
              : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.m + 36 + 12,
          AppSpace.s,
          AppSpace.m,
          2,
        ),
        child: Row(
          children: [
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: AppSpace.s),
            Text(
              '${channelNotifications.length}',
              style: theme.textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _swipeBackground(ColorScheme scheme, Alignment alignment) => Container(
    color: scheme.errorContainer,
    alignment: alignment,
    padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
    child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
  );
}

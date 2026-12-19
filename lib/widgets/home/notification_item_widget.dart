import 'package:material_ui/material_ui.dart'
    show
        MaterialPageRoute,
        Padding,
        Column,
        Row,
        Expanded,
        Navigator,
        Text,
        TextOverflow,
        Widget,
        BuildContext,
        StatelessWidget,
        Theme,
        EdgeInsets,
        CrossAxisAlignment,
        InkWell,
        FontFeature,
        TextBaseline,
        ScaffoldMessenger,
        SnackBar,
        SizedBox,
        SnackBarAction,
        Icon,
        Icons,
        debugPrint;
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart' show Provider;

import '../../models/notification_model.dart' show AppNotification;
import '../../screens/notification_detail_screen.dart'
    show NotificationDetailScreen;
import '../../providers/notification_provider.dart' show NotificationProvider;
import '../../theme/app_theme.dart' show AppSpace;
import 'otp_copy_chip.dart' show OtpCopyChip;

class NotificationItemWidget extends StatelessWidget {
  final AppNotification notification;
  final bool enableInteractions;

  const NotificationItemWidget({
    super.key,
    required this.notification,
    this.enableInteractions = true,
  });

  /// "12:41" today, "Yesterday", otherwise "18 Dec".
  static String timeLabel(DateTime timestamp, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(timestamp.year, timestamp.month, timestamp.day);
    if (day == today) return DateFormat('HH:mm').format(timestamp);
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return DateFormat('d MMM').format(timestamp);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final timeText = timeLabel(notification.timestamp, DateTime.now());
    final channel =
        notification.channelName?.isNotEmpty == true
            ? notification.channelName!
            : notification.channelId;

    return InkWell(
      onTap: () async {
        if (!enableInteractions) {
          return;
        }
        final provider = Provider.of<NotificationProvider>(
          context,
          listen: false,
        );

        bool success = false;

        // Try to execute the original notification action first
        if (notification.hasContentIntent && notification.key != null) {
          debugPrint(
            'Attempting to execute notification action for ${notification.key}',
          );
          success = await provider.executeNotificationAction(notification.key);
          debugPrint('Notification action result: $success');
        }

        // If that failed or wasn't available, try to launch the app
        if (!success) {
          debugPrint('Attempting to launch app: ${notification.packageName}');
          success = await provider.launchApp(notification.packageName);
          debugPrint('App launch result: $success');
        }

        // Only show feedback on failure — success is self-evident since the
        // target app opens in front of the user.
        if (!success && context.mounted) {
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Could not open ${notification.appName}'),
              duration: const Duration(seconds: 2),
              action: SnackBarAction(
                label: 'Try Again',
                onPressed: () async {
                  final retrySuccess = await provider.launchApp(
                    notification.packageName,
                  );
                  if (!retrySuccess && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '${notification.appName} could not be opened. It may have been uninstalled.',
                        ),
                        duration: const Duration(seconds: 3),
                      ),
                    );
                  }
                },
              ),
            ),
          );
        }
      },
      onLongPress: () {
        if (!enableInteractions) {
          return;
        }
        // Long press shows the notification detail screen
        Navigator.push(
          context,
          MaterialPageRoute(
            builder:
                (context) =>
                    NotificationDetailScreen(notification: notification),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.m + 36 + 12,
          AppSpace.s,
          AppSpace.m,
          AppSpace.s,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                if (enableInteractions &&
                    Provider.of<NotificationProvider>(
                      context,
                      listen: false,
                    ).isImportant(notification))
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpace.xs),
                    child: Icon(
                      Icons.star_rounded,
                      size: 16,
                      color: scheme.tertiary,
                      semanticLabel: 'Important',
                    ),
                  ),
                Expanded(
                  child: Text(
                    notification.title.isNotEmpty
                        ? notification.title
                        : notification.appName,
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: AppSpace.s),
                Text(
                  timeText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            if (notification.body.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  notification.body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (enableInteractions)
              OtpCopyChip(title: notification.title, body: notification.body),
            if (!enableInteractions && channel != null && channel.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  channel,
                  style: theme.textTheme.labelSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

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
        ListenableBuilder,
        Positioned,
        Stack,
        ColoredBox,
        IconButton,
        MainAxisSize,
        VisualDensity,
        GestureDetector,
        HitTestBehavior,
        FontStyle,
        debugPrint;
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart' show Consumer, Provider;

import '../../models/notification_model.dart' show AppNotification;
import '../../screens/notification_detail_screen.dart'
    show NotificationDetailScreen;
import '../../providers/notification_provider.dart' show NotificationProvider;
import '../../theme/app_theme.dart' show AppSpace;
import '../../utils/notification_selection.dart' show NotificationSelection;
import '../../utils/message_masking.dart' show maskMessageBody;
import '../privacy/privacy_reveal.dart' show PrivacyReveal;
import 'otp_copy_chip.dart' show OtpCopyChip;
import 'smart_chips.dart' show CopyText, OpenUri, SmartChips;
import '../snooze_sheet.dart' show pickSnoozeTime;

class NotificationItemWidget extends StatelessWidget {
  final AppNotification notification;
  final bool enableInteractions;

  /// When set, a long press starts selecting and, while something is selected,
  /// a tap toggles this row instead of opening the app.
  final NotificationSelection? selection;

  /// Replace what smart chips do, for tests.
  final OpenUri? smartChipOpen;
  final CopyText? smartChipCopy;

  const NotificationItemWidget({
    super.key,
    required this.notification,
    this.enableInteractions = true,
    this.selection,
    this.smartChipOpen,
    this.smartChipCopy,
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
    final selection = this.selection;
    if (selection == null) return _buildRow(context, selecting: false);
    return ListenableBuilder(
      listenable: selection,
      builder: (context, _) {
        final selected = selection.containsItem(notification);
        final row = _buildRow(context, selecting: selection.isActive);
        if (!selected) return row;
        final scheme = Theme.of(context).colorScheme;
        return Stack(
          children: [
            ColoredBox(
              color: scheme.primaryContainer.withValues(alpha: 0.4),
              child: row,
            ),
            Positioned(
              left: AppSpace.m + 6,
              top: AppSpace.s,
              child: Icon(
                Icons.check_circle,
                color: scheme.primary,
                semanticLabel: 'Selected',
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildRow(BuildContext context, {required bool selecting}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final timeText = timeLabel(notification.timestamp, DateTime.now());
    final channel =
        notification.channelName?.isNotEmpty == true
            ? notification.channelName!
            : notification.channelId;

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.m + 36 + 12,
        AppSpace.s,
        AppSpace.s,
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
          PrivacyReveal(
            packageName: notification.packageName,
            id: notification.id,
            text: notification.body,
            builder:
                (context, masked, reveal) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (notification.body.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          // Selecting a row must select it, not unmask it.
                          onTap: masked && !selecting ? reveal : null,
                          child: Text(
                            masked
                                ? maskMessageBody(notification.body)
                                : notification.body,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontStyle: masked ? FontStyle.italic : null,
                            ),
                          ),
                        ),
                      ),
                    // The chips would show the code or link, so they wait.
                    if (enableInteractions && !masked)
                      OtpCopyChip(
                        title: notification.title,
                        body: notification.body,
                      ),
                    if (enableInteractions && !masked)
                      SmartChips(
                        title: notification.title,
                        body: notification.body,
                        enabled: !selecting,
                        open: smartChipOpen,
                        copy: smartChipCopy,
                      ),
                  ],
                ),
          ),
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
    );

    return InkWell(
      onTap: () async {
        if (!enableInteractions) {
          return;
        }
        if (selecting) {
          selection!.toggle(notification);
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
        final selection = this.selection;
        if (selection != null) {
          if (!selecting) selection.toggle(notification);
          return;
        }
        // Without selection support, long press shows the detail screen
        Navigator.push(
          context,
          MaterialPageRoute(
            builder:
                (context) =>
                    NotificationDetailScreen(notification: notification),
          ),
        );
      },
      child:
          selecting
              ? content
              : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: content),
                  _RowActions(
                    notification: notification,
                    canSnooze: enableInteractions,
                  ),
                ],
              ),
    );
  }
}

/// Save and snooze, always visible so neither needs a long press.
class _RowActions extends StatelessWidget {
  const _RowActions({required this.notification, required this.canSnooze});

  final AppNotification notification;
  final bool canSnooze;

  Future<void> _snooze(BuildContext context) async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final until = await pickSnoozeTime(context);
    if (until == null) return;
    await provider.snooze(notification, until);
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text('Snoozed'),
          action: SnackBarAction(
            label: 'UNDO',
            onPressed: () => provider.unsnooze(notification),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<NotificationProvider>(
      builder: (context, provider, _) {
        final saved = provider.isMessageSaved(notification);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 20,
              tooltip: saved ? 'Unsave' : 'Save',
              icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
              onPressed: () => provider.toggleSavedMessage(notification),
            ),
            if (canSnooze)
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 20,
                tooltip: 'Snooze',
                icon: const Icon(Icons.snooze),
                onPressed: () => _snooze(context),
              ),
          ],
        );
      },
    );
  }
}

import 'dart:convert' show base64Decode;

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart' show Consumer, Provider;

import '../models/notification_model.dart' show AppNotification;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../services/share_service.dart' show ShareService;
import '../theme/app_theme.dart';
import '../utils/message_masking.dart' show maskMessageBody;
import '../widgets/privacy/privacy_reveal.dart' show PrivacyReveal;
import '../widgets/home/otp_copy_chip.dart' show OtpCopyChip;
import '../widgets/home/smart_chips.dart' show SmartChips;

class NotificationDetailScreen extends StatelessWidget {
  final AppNotification notification;

  const NotificationDetailScreen({super.key, required this.notification});

  @override
  Widget build(BuildContext context) {
    final dateTimeFormat = DateFormat('MMM d, y - h:mm a');
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text('Notification from ${notification.appName}'),
        actions: [
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.share_outlined),
            onPressed: () => ShareService.share(notification),
          ),
          Consumer<NotificationProvider>(
            builder: (context, provider, _) {
              final saved = provider.isMessageSaved(notification);
              return IconButton(
                tooltip: saved ? 'Unsave' : 'Save',
                icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
                onPressed: () => provider.toggleSavedMessage(notification),
              );
            },
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(AppSpace.m),
        child: FilledButton.icon(
          onPressed: () async {
            final provider = Provider.of<NotificationProvider>(
              context,
              listen: false,
            );

            bool success = false;

            // If the notification has a content intent, execute it; otherwise launch the app
            if (notification.hasContentIntent && notification.key != null) {
              success = await provider.executeNotificationAction(
                notification.key,
              );
              // The tap action is gone: open the app instead.
              if (!success) {
                success = await provider.launchApp(notification.packageName);
              }
            } else {
              success = await provider.launchApp(notification.packageName);
            }

            if (!success && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Could not open ${notification.appName}'),
                  duration: const Duration(seconds: 2),
                ),
              );
            }
          },
          icon: Icon(
            notification.hasContentIntent ? Icons.open_in_new : Icons.launch,
            size: 18,
          ),
          label: Text(
            notification.hasContentIntent
                ? 'Open Content'
                : 'Open ${notification.appName}',
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpace.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _buildAppAvatar(context),
                const SizedBox(width: AppSpace.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        notification.appName,
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        dateTimeFormat.format(notification.timestamp),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.l),
            if (notification.title.isNotEmpty)
              Text(notification.title, style: theme.textTheme.headlineSmall),
            PrivacyReveal(
              packageName: notification.packageName,
              id: notification.id,
              text: notification.body,
              builder:
                  (context, masked, reveal) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (notification.body.isNotEmpty) ...[
                        const SizedBox(height: AppSpace.s),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: masked ? reveal : null,
                          child: Text(
                            masked
                                ? maskMessageBody(notification.body)
                                : notification.body,
                            style: theme.textTheme.bodyLarge,
                          ),
                        ),
                      ],
                      if (!masked) ...[
                        OtpCopyChip(
                          title: notification.title,
                          body: notification.body,
                        ),
                        SmartChips(
                          title: notification.title,
                          body: notification.body,
                        ),
                      ],
                    ],
                  ),
            ),
            if (notification.channelId?.isNotEmpty == true) ...[
              const SizedBox(height: AppSpace.l),
              const Divider(),
              Text('Channel controls', style: theme.textTheme.titleLarge),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.block_outlined),
                title: const Text('Stop saving this channel'),
                subtitle: Text(_channelLabel),
                onTap: () => _stopSavingChannel(context),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('Open system channel settings'),
                subtitle: Text(_channelLabel),
                onTap: () => _openSystemSettings(context),
              ),
            ],
            const SizedBox(height: AppSpace.l),
            const Divider(),
            const SizedBox(height: AppSpace.m),
            Text('Technical Details', style: theme.textTheme.titleLarge),
            const SizedBox(height: AppSpace.s),
            _buildDetailRow(context, 'Package Name:', notification.packageName),
            _buildDetailRow(
              context,
              'Channel:',
              notification.channelName?.isNotEmpty == true
                  ? notification.channelName!
                  : (notification.channelId?.isNotEmpty == true
                      ? notification.channelId!
                      : 'Uncategorized'),
            ),
            _buildDetailRow(context, 'Notification ID:', notification.id),
            _buildDetailRow(
              context,
              'Received at:',
              dateTimeFormat.format(notification.timestamp),
            ),
          ],
        ),
      ),
    );
  }

  String get _channelLabel =>
      notification.channelName?.isNotEmpty == true
          ? notification.channelName!
          : notification.channelId ?? '';

  Future<void> _stopSavingChannel(BuildContext context) async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await provider.setChannelEnabled(
        packageName: notification.packageName,
        channelId: notification.channelId!,
        enabled: false,
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not save the channel setting')),
      );
      return;
    }
    navigator.pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text('$_channelLabel will be ignored'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            try {
              await provider.setChannelEnabled(
                packageName: notification.packageName,
                channelId: notification.channelId!,
                enabled: true,
              );
            } catch (_) {
              messenger.showSnackBar(
                const SnackBar(
                  content: Text('Could not save the channel setting'),
                ),
              );
            }
          },
        ),
      ),
    );
  }

  Future<void> _openSystemSettings(BuildContext context) async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await provider.openChannelNotificationSettings(
      packageName: notification.packageName,
      channelId: notification.channelId!,
    );
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not open settings for $_channelLabel')),
      );
    }
  }

  Widget _buildDetailRow(BuildContext context, String label, String value) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 128, child: Text(label, style: textTheme.bodySmall)),
          Expanded(child: SelectableText(value, style: textTheme.bodyMedium)),
        ],
      ),
    );
  }

  Widget _buildAppAvatar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget letter() => Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Text(
        notification.appName.isEmpty
            ? '?'
            : notification.appName.characters.first.toUpperCase(),
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );

    final iconData = notification.iconData;
    if (iconData != null && iconData.isNotEmpty) {
      try {
        return ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: Image.memory(
            base64Decode(iconData),
            width: 44,
            height: 44,
            gaplessPlayback: true,
          ),
        );
      } catch (e) {
        return letter();
      }
    }
    return letter();
  }
}

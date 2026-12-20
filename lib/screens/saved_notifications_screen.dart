import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart' show Consumer;

import '../models/message_key.dart' show MessageKey;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../services/share_service.dart' show ShareService;
import '../widgets/empty_state.dart' show EmptyState;
import 'notification_detail_screen.dart' show NotificationDetailScreen;

/// Bookmarked notifications. They stay here through history cleanup.
class SavedNotificationsScreen extends StatelessWidget {
  const SavedNotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final format = DateFormat('MMM d, y - h:mm a');
    return Scaffold(
      appBar: AppBar(title: const Text('Saved Notifications')),
      body: Consumer<NotificationProvider>(
        builder: (context, provider, _) {
          final saved = provider.savedNotifications;
          if (saved.isEmpty) {
            return const EmptyState(
              icon: Icons.bookmark_border,
              title: 'Nothing saved yet',
              message:
                  'Save a notification from its detail screen to keep it here.',
            );
          }
          return ListView.builder(
            itemCount: saved.length,
            itemBuilder: (context, index) {
              final n = saved[index];
              return ListTile(
                key: ValueKey('saved-${MessageKey.of(n).dedupeKey}'),
                leading: CircleAvatar(
                  child: Text(
                    n.appName.isEmpty
                        ? '?'
                        : n.appName.characters.first.toUpperCase(),
                  ),
                ),
                title: Text(
                  n.title.isEmpty ? n.appName : n.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${n.appName} - ${format.format(n.timestamp)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap:
                    () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder:
                            (_) => NotificationDetailScreen(notification: n),
                      ),
                    ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Share',
                      icon: const Icon(Icons.share_outlined),
                      onPressed: () => ShareService.share(n),
                    ),
                    IconButton(
                      tooltip: 'Unsave',
                      icon: const Icon(Icons.bookmark),
                      onPressed: () => provider.toggleSavedMessage(n),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart' show Consumer;

import '../models/notification_model.dart' show AppNotification;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../widgets/empty_state.dart' show EmptyState;
import '../widgets/home/notification_bar_view.dart'
    show NotificationBarPart, NotificationBarView;
import 'notification_detail_screen.dart' show NotificationDetailScreen;

/// What is snoozed now, and what has come back from the user's own snoozes.
class SnoozedScreen extends StatefulWidget {
  const SnoozedScreen({super.key});

  @override
  State<SnoozedScreen> createState() => _SnoozedScreenState();
}

class _SnoozedScreenState extends State<SnoozedScreen> {
  static final _format = DateFormat('EEE, MMM d, h:mm a');

  /// Persistent ones Android is holding, reported by the list below.
  int _persistent = 0;

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _tile(
    BuildContext context,
    AppNotification n,
    String when,
    Widget trailing,
  ) => ListTile(
    title: Text(
      n.title.isEmpty ? n.appName : n.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    subtitle: Text('${n.appName} - $when', maxLines: 2),
    trailing: trailing,
    onTap:
        () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => NotificationDetailScreen(notification: n),
          ),
        ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Snoozed')),
      body: Consumer<NotificationProvider>(
        builder: (context, provider, _) {
          final ended = provider.endedSnoozes;
          final snoozed = provider.snoozedNotifications;
          return ListView(
            children: [
              if (ended.isEmpty && snoozed.isEmpty && _persistent == 0)
                const EmptyState(
                  icon: Icons.snooze,
                  title: 'Nothing snoozed',
                  message:
                      'Tap the clock on a notification to hide it for a while.',
                ),
              if (ended.isNotEmpty) _heading(context, 'Back now'),
              for (final (n, reminder) in ended)
                _tile(
                  context,
                  n,
                  'Ended ${_format.format(reminder.until)}',
                  IconButton(
                    tooltip: 'Remove from this list',
                    icon: const Icon(Icons.close),
                    onPressed: () => provider.forgetEndedSnooze(reminder),
                  ),
                ),
              if (snoozed.isNotEmpty) _heading(context, 'Waiting'),
              for (final n in snoozed)
                _tile(
                  context,
                  n,
                  'Until ${_format.format(provider.snoozedUntil(n)!)}',
                  IconButton(
                    tooltip: 'Unsnooze',
                    icon: const Icon(Icons.alarm_off_outlined),
                    onPressed: () => provider.unsnooze(n),
                  ),
                ),
              NotificationBarView(
                part: NotificationBarPart.snoozed,
                onSnoozedCount: (count) {
                  if (count != _persistent) {
                    setState(() => _persistent = count);
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../models/notification_model.dart' show AppNotification;
import '../../theme/app_theme.dart' show AppSpace;
import '../../utils/quiet_hours.dart' show DigestSummary;
import 'app_notification_card.dart' show AppNotificationCard;

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The one summary of notifications held by quiet hours. Collapsed it says how
/// many are held, from which apps, and when they return to the inbox. Tapping
/// it lists them, grouped by app, with the usual app cards.
///
/// Pure rendering: the held items and the summary come from the caller.
class DigestCard extends StatefulWidget {
  const DigestCard({
    super.key,
    required this.held,
    required this.summary,
    this.releaseAt,
    this.onRelease,
    this.forceExpanded = false,
  });

  /// The items to list when expanded, newest first.
  final List<AppNotification> held;
  final DigestSummary summary;

  /// When the held items return to the inbox by themselves.
  final DateTime? releaseAt;

  /// Moves everything held to the inbox now.
  final VoidCallback? onRelease;

  /// Shown open regardless of taps, used while a search is showing matches.
  final bool forceExpanded;

  @override
  State<DigestCard> createState() => _DigestCardState();
}

class _DigestCardState extends State<DigestCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final open = _open || widget.forceExpanded;
    final s = widget.summary;
    final appsText = s.apps
        .take(4)
        .map((a) => '${a.appName} ${a.count}')
        .join(', ');
    final more = s.apps.length > 4 ? ' and ${s.apps.length - 4} more' : '';

    final byApp = <String, List<AppNotification>>{};
    for (final n in widget.held) {
      byApp.putIfAbsent(n.packageName, () => []).add(n);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.m,
        AppSpace.s,
        AppSpace.m,
        AppSpace.s,
      ),
      child: Material(
        key: const Key('digest_card'),
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              key: const Key('digest_header'),
              leading: const Icon(Icons.bedtime_outlined),
              title: Text(
                '${s.count} held during quiet hours',
                style: theme.textTheme.titleMedium,
              ),
              subtitle: Text(
                '$appsText$more'
                '${widget.releaseAt == null ? '' : '\nBack in the inbox at ${_hhmm(widget.releaseAt!)}'}',
              ),
              isThreeLine: widget.releaseAt != null,
              trailing: Icon(open ? Icons.expand_less : Icons.expand_more),
              onTap:
                  widget.forceExpanded
                      ? null
                      : () => setState(() => _open = !_open),
            ),
            if (open) ...[
              for (final e in byApp.entries)
                AppNotificationCard(
                  key: ValueKey('digest-${e.key}'),
                  packageName: e.key,
                  appNotifications: e.value,
                  dismissible: false,
                ),
              if (widget.onRelease != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const Key('digest_release'),
                    onPressed: widget.onRelease,
                    child: const Text('Move to inbox now'),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

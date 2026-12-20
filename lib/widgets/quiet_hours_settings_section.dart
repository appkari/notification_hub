import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Consumer;

import '../providers/notification_provider.dart' show NotificationProvider;
import '../theme/app_theme.dart' show AppSpace;

String minuteLabel(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:'
    '${(minute % 60).toString().padLeft(2, '0')}';

/// The "Quiet hours and digest" block of Settings. Off by default.
class QuietHoursSettingsSection extends StatelessWidget {
  const QuietHoursSettingsSection({super.key});

  static const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  Future<void> _pick(
    BuildContext context,
    NotificationProvider p, {
    required bool start,
  }) async {
    final c = p.quietHours;
    final minute = start ? c.startMinute : c.endMinute;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    if (picked == null) return;
    final value = picked.hour * 60 + picked.minute;
    await p.setQuietHours(
      start ? c.copyWith(startMinute: value) : c.copyWith(endMinute: value),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<NotificationProvider>(
      builder: (context, p, _) {
        final c = p.quietHours;
        final theme = Theme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.m,
                AppSpace.l,
                AppSpace.m,
                AppSpace.xs,
              ),
              child: Text(
                'Quiet hours and digest',
                style: theme.textTheme.titleLarge,
              ),
            ),
            SwitchListTile(
              key: const Key('quiet_switch'),
              title: const Text('Hold low-priority notifications'),
              subtitle: const Text(
                'During quiet hours, notifications from apps you mark as low '
                'priority are held and shown as one digest at the top of the '
                'inbox. When quiet hours end they return to the inbox.',
              ),
              value: c.enabled,
              onChanged: (v) => p.setQuietHours(c.copyWith(enabled: v)),
            ),
            if (p.quietHoursUnreadable)
              const ListTile(
                key: Key('quiet_unreadable'),
                leading: Icon(Icons.warning_amber_outlined),
                title: Text(
                  'Quiet hours settings could not be read, so nothing is held.',
                ),
              ),
            if (c.enabled) ...[
              ListTile(
                key: const Key('quiet_start'),
                title: const Text('Start'),
                trailing: Text(minuteLabel(c.startMinute)),
                onTap: () => _pick(context, p, start: true),
              ),
              ListTile(
                key: const Key('quiet_end'),
                title: const Text('End'),
                trailing: Text(minuteLabel(c.endMinute)),
                onTap: () => _pick(context, p, start: false),
              ),
              if (c.startMinute == c.endMinute)
                const ListTile(
                  key: Key('quiet_same_time'),
                  leading: Icon(Icons.info_outline),
                  title: Text(
                    'Start and end are the same, so nothing is held. Pick two '
                    'different times.',
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
                child: Wrap(
                  spacing: AppSpace.s,
                  children: [
                    for (var i = 0; i < 7; i++)
                      FilterChip(
                        key: Key('quiet_day_$i'),
                        label: Text(_dayNames[i]),
                        selected: c.days & (1 << i) != 0,
                        onSelected: (on) {
                          final days =
                              on ? c.days | (1 << i) : c.days & ~(1 << i);
                          // At least one day stays on; turn the feature off
                          // with the switch instead.
                          if (days != 0) {
                            p.setQuietHours(c.copyWith(days: days));
                          }
                        },
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.m,
                  AppSpace.xs,
                  AppSpace.m,
                  0,
                ),
                child: Text(
                  'A window that crosses midnight belongs to the day it starts '
                  'on.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              ListTile(
                key: const Key('quiet_apps'),
                title: const Text('Low-priority apps'),
                subtitle: Text(
                  p.lowPriorityApps.isEmpty
                      ? 'None yet. Mark apps in Manage Apps (moon icon).'
                      : '${p.lowPriorityApps.length} '
                          'app${p.lowPriorityApps.length == 1 ? '' : 's'}. '
                          'Change in Manage Apps (moon icon).',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pushNamed(context, '/apps'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.m,
                  AppSpace.xs,
                  AppSpace.m,
                  AppSpace.s,
                ),
                child: Text(
                  'Held notifications are never deleted: they stay saved, '
                  'searchable and in exports. Notifications matching an '
                  'Important rule are never held. The original notification '
                  'in the Android shade is not changed.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

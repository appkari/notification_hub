import 'dart:typed_data' show Uint8List;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart' show Consumer, Provider;

import '../../models/notification_model.dart'
    show SnoozedNotification, TrayNotification, TraySnapshot;
import '../../providers/notification_provider.dart' show NotificationProvider;
import '../../services/icon_cache_service.dart' show IconCacheService;
import '../empty_state.dart' show EmptyState;

/// Lists what is in the notification bar right now: alerting, silent, then
/// ongoing. Tapping an alerting or silent one saves it in Notification Hub and
/// removes it from the notification bar. Ongoing ones can be snoozed.
class NotificationBarView extends StatefulWidget {
  const NotificationBarView({super.key});

  @override
  State<NotificationBarView> createState() => _NotificationBarViewState();
}

class _NotificationBarViewState extends State<NotificationBarView> {
  List<TrayNotification>? _active;
  TraySnapshot? _snapshot;
  Set<String> _excludedApps = {};
  Set<String> _excludedChannels = {};
  List<SnoozedNotification> _snoozed = [];

  static bool _isOwn(TrayNotification n) =>
      n.packageName.startsWith('in.appkari.notihub');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final snapshot = await provider.notificationService.getTraySnapshot();
    final excludedApps = await provider.getExcludedApps();
    final excludedChannels = await provider.getExcludedChannelKeys();
    final snoozed = await _currentSnoozed(provider, snapshot);
    if (!mounted) return;
    setState(() {
      _snoozed = snoozed;
      _snapshot = snapshot;
      _active = snapshot.items.where((n) => !_isOwn(n)).toList();
      _excludedApps = excludedApps;
      _excludedChannels = excludedChannels;
    });
  }

  /// Snoozed notifications still to come back. A snoozed one is dropped once
  /// its time has passed or Android has posted it again.
  Future<List<SnoozedNotification>> _currentSnoozed(
    NotificationProvider provider,
    TraySnapshot snapshot,
  ) async {
    final service = provider.notificationService;
    final stored = await service.loadSnoozed();
    if (!snapshot.connected) return stored;
    final now = DateTime.now();
    final activeKeys = snapshot.items.map((n) => n.key).toSet();
    final kept =
        stored
            .where((s) => s.until.isAfter(now) && !activeKeys.contains(s.key))
            .toList();
    if (kept.length != stored.length) await service.saveSnoozed(kept);
    return kept;
  }

  bool _isExcluded(NotificationProvider provider, TrayNotification n) {
    if (_excludedApps.contains(n.packageName)) return true;
    final channelId = n.channelId;
    return channelId != null &&
        _excludedChannels.contains(
          provider.notificationService.excludedChannelKey(
            n.packageName,
            channelId,
          ),
        );
  }

  bool _canMove(NotificationProvider provider, TrayNotification n) =>
      n.canRemove && !_isExcluded(provider, n);

  Future<void> _move(
    NotificationProvider provider,
    List<TrayNotification> items,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final movable = items.where((n) => _canMove(provider, n)).toList();
    if (movable.isEmpty) return;
    final moved = await provider.notificationService.moveActiveToApp(
      movable.map((n) => n.key),
    );
    if (!mounted) return;
    setState(
      () => _active = _active?.where((n) => !moved.contains(n.key)).toList(),
    );
    final skipped = movable.length - moved.length;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            moved.isEmpty
                ? 'Could not remove them from the notification bar'
                : '${moved.length} removed from the notification bar and saved in Notification Hub'
                    '${skipped > 0 ? ' ($skipped could not be moved)' : ''}',
          ),
        ),
      );
  }

  Future<Duration?> _pickDuration() => showModalBottomSheet<Duration>(
    context: context,
    builder:
        (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('Snooze for'),
                subtitle: Text(
                  'Android cannot bring a snoozed notification back early.',
                ),
              ),
              for (final option in const [
                ('1 hour', Duration(hours: 1)),
                ('8 hours', Duration(hours: 8)),
                ('1 day', Duration(days: 1)),
                ('7 days', Duration(days: 7)),
              ])
                ListTile(
                  title: Text(option.$1),
                  onTap: () => Navigator.pop(context, option.$2),
                ),
            ],
          ),
        ),
  );

  /// Ongoing notifications cannot be cancelled, so ask Android to snooze them.
  /// Android may refuse, so read the notification bar again to find out. The
  /// ones that went away stay listed below, under Snoozed, until they return.
  Future<void> _snooze(
    NotificationProvider provider,
    List<TrayNotification> items,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    if (items.isEmpty) return;
    final duration = await _pickDuration();
    if (duration == null || !mounted) return;
    final keys = items.map((n) => n.key).toList();
    await provider.notificationService.snoozeActive(keys, duration: duration);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    final snapshot = await provider.notificationService.getTraySnapshot();
    final activeKeys = snapshot.items.map((n) => n.key).toSet();
    final gone = items.where((n) => !activeKeys.contains(n.key)).toList();
    if (gone.isNotEmpty) {
      final until = DateTime.now().add(duration);
      final stored = await provider.notificationService.loadSnoozed();
      final goneKeys = gone.map((n) => n.key).toSet();
      await provider.notificationService.saveSnoozed([
        ...stored.where((s) => !goneKeys.contains(s.key)),
        ...gone.map((n) => SnoozedNotification.from(n, until)),
      ]);
    }
    await _load();
    if (!mounted) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            gone.isEmpty
                ? 'Android did not remove it. Use the settings button to turn it off there.'
                : '${gone.length} snoozed'
                    '${items.length > gone.length ? ' (${items.length - gone.length} stayed)' : ''}',
          ),
        ),
      );
  }

  Future<void> _openSettings(
    NotificationProvider provider,
    TrayNotification n,
  ) async {
    final channelId = n.channelId;
    if (channelId != null) {
      await provider.openChannelNotificationSettings(
        packageName: n.packageName,
        channelId: channelId,
      );
    } else {
      await provider.openAppNotificationSettings(n.packageName);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<NotificationProvider>(
      builder: (context, provider, _) {
        final active = _active;
        final all = active ?? const <TrayNotification>[];
        final silent = all.where((n) => n.canRemove && n.isSilent).toList();
        final other = all.where((n) => n.canRemove && !n.isSilent).toList();
        final ongoing = all.where((n) => !n.canRemove).toList();

        return Column(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    tooltip: 'Refresh',
                    onPressed: _load,
                  ),
                  IconButton(
                    icon: const Icon(Icons.visibility_off_outlined),
                    tooltip: 'Remove all silent from the notification bar',
                    onPressed:
                        silent.any((n) => _canMove(provider, n))
                            ? () => _move(provider, silent)
                            : null,
                  ),
                ],
              ),
            ),
            Expanded(
              child: () {
                if (active == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!provider.isListening) {
                  return const EmptyState(
                    icon: Icons.notifications_off,
                    title: 'Notification access is off',
                    message:
                        'Turn on notification access to see what is in the notification bar.',
                  );
                }
                final snapshot = _snapshot;
                if (snapshot != null && !snapshot.connected) {
                  return EmptyState(
                    icon: Icons.error_outline,
                    title: 'Cannot read the notification bar',
                    message:
                        '${snapshot.error ?? 'Unknown error'}\n\n'
                        'Tap refresh. If it keeps failing, turn notification access off and on again for this app in system settings.',
                  );
                }
                if (active.isEmpty && _snoozed.isEmpty) {
                  return const EmptyState(
                    icon: Icons.notifications_none,
                    title: 'Nothing in the notification bar',
                    message: 'There are no notifications to show right now.',
                  );
                }
                return RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                        child: Text(
                          'Read ${active.length} notifications from the notification bar: '
                          '${silent.length} silent, ${other.length} not silent, '
                          '${ongoing.length} ongoing. '
                          'Removed notifications are saved in Notification Hub.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      if (other.isNotEmpty) ...[
                        _header(
                          context,
                          'Alerting (${other.length})',
                          'Make a sound or pop up. Tap to save in Notification Hub and remove from the bar.',
                        ),
                        for (final n in other) _tile(provider, n),
                      ],
                      _header(
                        context,
                        'Silent (${silent.length})',
                        'No sound, shown in the Silent section. Tap to save in Notification Hub and remove from the bar.',
                      ),
                      if (silent.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: Text(
                            'None of the notifications in the notification bar are silent.',
                          ),
                        ),
                      for (final n in silent) _tile(provider, n),
                      if (ongoing.isNotEmpty || _snoozed.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Ongoing - cannot be removed (${ongoing.length + _snoozed.length})',
                                  style:
                                      Theme.of(context).textTheme.titleMedium,
                                ),
                              ),
                              if (ongoing.isNotEmpty)
                                TextButton(
                                  onPressed: () => _snooze(provider, ongoing),
                                  child: const Text('Snooze all'),
                                ),
                            ],
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                          child: Text(
                            'Running services and similar. Tap one to snooze it (Android may refuse), or use the settings button.',
                          ),
                        ),
                        for (final n in ongoing) _tile(provider, n),
                        for (final n in _snoozed) _snoozedTile(provider, n),
                      ],
                    ],
                  ),
                );
              }(),
            ),
          ],
        );
      },
    );
  }

  Widget _header(BuildContext context, String title, String subtitle) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      );

  Widget _snoozedTile(NotificationProvider provider, SnoozedNotification n) {
    final until = TimeOfDay.fromDateTime(n.until).format(context);
    final sameDay = n.until.difference(DateTime.now()).inHours < 24;
    final when = sameDay ? until : '${n.until.day}/${n.until.month} $until';
    return ListTile(
      leading: _AppIcon(packageName: n.packageName),
      title: Text(
        n.title.isEmpty ? n.appName : n.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (n.body.isNotEmpty) n.body,
          '${n.appName}${n.channelName != null ? ' - ${n.channelName}' : ''}',
          'Snoozed - comes back around $when',
        ].join('\n'),
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: true,
      trailing: IconButton(
        icon: const Icon(Icons.settings_outlined),
        tooltip: 'Open notification settings',
        onPressed: () {
          final channelId = n.channelId;
          if (channelId != null) {
            provider.openChannelNotificationSettings(
              packageName: n.packageName,
              channelId: channelId,
            );
          } else {
            provider.openAppNotificationSettings(n.packageName);
          }
        },
      ),
    );
  }

  Widget _tile(NotificationProvider provider, TrayNotification n) {
    final excluded = _isExcluded(provider, n);
    final blocked = !n.canRemove;
    final note =
        blocked
            ? 'Ongoing - tap to snooze it for 7 days'
            : excluded
            ? 'This app is excluded in Manage Apps, so it would not be saved.'
            : null;
    final lines = <String>[
      n.appName,
      if (n.channelName != null) n.channelName!,
      'Importance: ${n.importanceLabel}',
    ].join(' - ');

    return ListTile(
      leading: _AppIcon(packageName: n.packageName),
      title: Text(
        n.title.isEmpty ? n.appName : n.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (n.body.isNotEmpty) n.body,
          lines,
          if (note != null) note,
        ].join('\n'),
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: true,
      trailing:
          blocked
              ? IconButton(
                icon: const Icon(Icons.settings_outlined),
                tooltip: 'Open notification settings',
                onPressed: () => _openSettings(provider, n),
              )
              : Icon(
                Icons.visibility_off_outlined,
                color: excluded ? Theme.of(context).disabledColor : null,
              ),
      onTap:
          blocked
              ? () => _snooze(provider, [n])
              : excluded
              ? null
              : () => _move(provider, [n]),
    );
  }
}

class _AppIcon extends StatefulWidget {
  const _AppIcon({required this.packageName});

  final String packageName;

  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  late final Future<Uint8List?> _icon = IconCacheService().getIcon(
    widget.packageName,
  );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40,
      height: 40,
      child: FutureBuilder<Uint8List?>(
        future: _icon,
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (bytes == null) return const Icon(Icons.notifications_outlined);
          return Image.memory(bytes, gaplessPlayback: true);
        },
      ),
    );
  }
}

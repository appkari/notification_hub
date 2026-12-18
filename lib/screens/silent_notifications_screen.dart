import 'dart:typed_data' show Uint8List;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart' show Consumer, Provider;

import '../models/notification_model.dart' show TrayNotification, TraySnapshot;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../services/icon_cache_service.dart' show IconCacheService;
import '../widgets/empty_state.dart' show EmptyState;

/// Lists what is in the notification bar right now, silent ones first. Tapping
/// a notification saves it in Notification Hub and removes it from the
/// notification bar.
class SilentNotificationsScreen extends StatefulWidget {
  const SilentNotificationsScreen({super.key});

  @override
  State<SilentNotificationsScreen> createState() =>
      _SilentNotificationsScreenState();
}

class _SilentNotificationsScreenState extends State<SilentNotificationsScreen> {
  List<TrayNotification>? _active;
  TraySnapshot? _snapshot;
  Set<String> _excludedApps = {};
  Set<String> _excludedChannels = {};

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
    if (!mounted) return;
    setState(() {
      _snapshot = snapshot;
      _active = snapshot.items.where((n) => !_isOwn(n)).toList();
      _excludedApps = excludedApps;
      _excludedChannels = excludedChannels;
    });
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
        final silent =
            (active ?? const <TrayNotification>[])
                .where((n) => n.isSilent)
                .toList();
        final other =
            (active ?? const <TrayNotification>[])
                .where((n) => !n.isSilent)
                .toList();

        return Scaffold(
          appBar: AppBar(
            title: const Text('Silent notifications'),
            actions: [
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
          body: () {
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
            if (active.isEmpty) {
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
                      '${silent.length} silent, ${other.length} not silent. '
                      'Tap one to remove it from the notification bar. '
                      'It is saved in Notification Hub, so you do not lose it.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  _header(context, 'Silent (${silent.length})'),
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
                  if (other.isNotEmpty) ...[
                    _header(context, 'Not silent (${other.length})'),
                    for (final n in other) _tile(provider, n),
                  ],
                ],
              ),
            );
          }(),
        );
      },
    );
  }

  Widget _header(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );

  Widget _tile(NotificationProvider provider, TrayNotification n) {
    final excluded = _isExcluded(provider, n);
    final blocked = !n.canRemove;
    final disabled = blocked || excluded;
    final note =
        blocked
            ? 'Ongoing - Android does not let any app remove it. Tap to open its settings and turn this notification off there.'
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
      trailing: Icon(
        blocked ? Icons.settings_outlined : Icons.visibility_off_outlined,
        color: disabled && !blocked ? Theme.of(context).disabledColor : null,
      ),
      onTap:
          blocked
              ? () => _openSettings(provider, n)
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

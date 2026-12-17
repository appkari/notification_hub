import 'dart:typed_data' show Uint8List;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart' show Consumer, Provider;

import '../models/notification_model.dart' show TrayNotification;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../services/icon_cache_service.dart' show IconCacheService;
import '../widgets/empty_state.dart' show EmptyState;

/// Lists the silent notifications that are in the notification bar right now.
/// Tapping one hides it from the Notification Hub list (or shows it again).
/// Nothing is dismissed from the notification bar.
class SilentNotificationsScreen extends StatefulWidget {
  const SilentNotificationsScreen({super.key});

  @override
  State<SilentNotificationsScreen> createState() =>
      _SilentNotificationsScreenState();
}

class _SilentNotificationsScreenState extends State<SilentNotificationsScreen> {
  List<TrayNotification>? _active;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final active = await provider.notificationService.getTrayNotifications();
    if (!mounted) return;
    setState(() => _active = active);
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<NotificationProvider>(
      builder: (context, provider, _) {
        final active = _active;
        final silent =
            (active ?? const <TrayNotification>[])
                .where((n) => n.isSilent)
                .toList()
              ..sort(
                (a, b) =>
                    a.appName.toLowerCase().compareTo(b.appName.toLowerCase()),
              );
        final keys = silent.map((n) => n.key).toList();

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
                tooltip: 'Hide all',
                onPressed:
                    keys.isEmpty
                        ? null
                        : () => provider.setNotificationsHidden(keys, true),
              ),
              IconButton(
                icon: const Icon(Icons.visibility_outlined),
                tooltip: 'Show all',
                onPressed:
                    keys.isEmpty
                        ? null
                        : () => provider.setNotificationsHidden(keys, false),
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
            if (silent.isEmpty) {
              return EmptyState(
                icon: Icons.volume_up_outlined,
                title: 'No silent notifications',
                message:
                    'None of the ${active.length} notifications in the notification bar are silent.',
              );
            }
            return RefreshIndicator(
              onRefresh: _load,
              child: ListView.builder(
                itemCount: silent.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Text(
                        '${silent.length} of ${active.length} notifications in the notification bar are silent. '
                        'Tap one to hide it here. It is not dismissed and stays in the notification bar.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    );
                  }
                  final n = silent[index - 1];
                  final hidden = provider.isNotificationHidden(n.key);
                  return ListTile(
                    leading: _AppIcon(packageName: n.packageName),
                    title: Text(
                      n.title.isEmpty ? n.appName : n.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          hidden
                              ? TextStyle(
                                color: Theme.of(context).disabledColor,
                              )
                              : null,
                    ),
                    subtitle: Text(
                      [
                        n.appName,
                        if (n.channelName != null) n.channelName!,
                        if (n.body.isNotEmpty) n.body,
                      ].join(' - '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Icon(
                      hidden ? Icons.visibility_off : Icons.visibility,
                      color: hidden ? Theme.of(context).disabledColor : null,
                    ),
                    onTap:
                        () => provider.setNotificationsHidden([n.key], !hidden),
                  );
                },
              ),
            );
          }(),
        );
      },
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

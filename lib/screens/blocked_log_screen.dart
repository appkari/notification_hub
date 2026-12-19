import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Provider;

import '../models/blocked_entry.dart' show BlockedEntry, BlockedReason;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../theme/app_theme.dart' show AppSpace;
import '../widgets/app_icon.dart' show AppIcon;
import '../widgets/empty_state.dart' show EmptyState;

/// Lists notifications that rules or exclusions kept out of the app, so the
/// user can see what was hidden. Each one can be restored, or its cause
/// (rule, app or channel exclusion) can be switched off.
///
/// The log is local to the device and is pruned (see BlockedLogStore).
/// Notifications that the Android side drops before they reach Dart are not
/// listed.
class BlockedLogScreen extends StatefulWidget {
  const BlockedLogScreen({super.key});

  @override
  State<BlockedLogScreen> createState() => _BlockedLogScreenState();
}

class _BlockedLogScreenState extends State<BlockedLogScreen> {
  List<BlockedEntry>? _entries;
  Object? _error;

  NotificationProvider get _provider =>
      Provider.of<NotificationProvider>(context, listen: false);

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final entries = await _provider.blockedLog.load();
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
    }
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _restore(BlockedEntry entry) async {
    final restored = await _provider.restoreBlocked(entry);
    if (!mounted) return;
    _say(
      restored
          ? 'Restored to your notifications'
          : 'This ${entry.reason == BlockedReason.excludedApp ? 'app' : 'channel'} '
              'is still excluded. Tap Stop blocking first.',
    );
    await _reload();
  }

  Future<void> _stopBlocking(BlockedEntry entry) async {
    await _provider.stopBlocking(entry);
    if (!mounted) return;
    _say(switch (entry.reason) {
      BlockedReason.rule => 'Rule deleted',
      BlockedReason.excludedApp => '${entry.appName} is no longer excluded',
      BlockedReason.excludedChannel =>
        '${entry.channelName ?? entry.channelId} is no longer excluded',
    });
    await _reload();
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Clear blocked log?'),
            content: const Text(
              'This removes the list of hidden notifications. Your rules and '
              'excluded apps stay as they are.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Clear log'),
              ),
            ],
          ),
    );
    if (ok != true || !mounted) return;
    await _provider.blockedLog.clear();
    if (!mounted) return;
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Blocked log'),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_sweep_outlined),
            tooltip: 'Clear log',
            onPressed:
                entries == null || entries.isEmpty ? null : _confirmClear,
          ),
        ],
      ),
      body: _body(entries),
    );
  }

  Widget _body(List<BlockedEntry>? entries) {
    if (_error != null) {
      return const EmptyState(
        icon: Icons.error_outline,
        title: 'Could not load the log',
        message: 'Go back and try again.',
      );
    }
    if (entries == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (entries.isEmpty) {
      return const EmptyState(
        icon: Icons.visibility_off_outlined,
        title: 'Nothing blocked',
        message:
            'Notifications hidden by your rules or excluded apps show up '
            'here for 7 days.',
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
        itemCount: entries.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, i) {
          final entry = entries[i];
          return _BlockedTile(
            key: ValueKey(entry.identity),
            entry: entry,
            onRestore: () => _restore(entry),
            onStopBlocking: () => _stopBlocking(entry),
          );
        },
      ),
    );
  }
}

String _reasonLabel(BlockedEntry e) => switch (e.reason) {
  BlockedReason.rule => 'Rule: ${e.ruleName ?? 'deleted rule'}',
  BlockedReason.excludedApp => 'App excluded',
  BlockedReason.excludedChannel =>
    'Channel excluded: ${e.channelName ?? e.channelId ?? 'unknown'}',
};

String _timeAgo(DateTime at, DateTime now) {
  final d = now.difference(at);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

class _BlockedTile extends StatelessWidget {
  const _BlockedTile({
    super.key,
    required this.entry,
    required this.onRestore,
    required this.onStopBlocking,
  });

  final BlockedEntry entry;
  final VoidCallback onRestore;
  final VoidCallback onStopBlocking;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final title = entry.title.isEmpty ? entry.appName : entry.title;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.m,
        vertical: AppSpace.s,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppIcon(packageName: entry.packageName, label: entry.appName),
              const SizedBox(width: AppSpace.s + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall,
                    ),
                    if (entry.body.isNotEmpty)
                      Text(
                        entry.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall,
                      ),
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      '${entry.appName} - '
                      '${_timeAgo(entry.blockedAt, DateTime.now())}',
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.xs),
          Wrap(
            spacing: AppSpace.s,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Chip(
                label: Text(_reasonLabel(entry)),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              TextButton(onPressed: onRestore, child: const Text('Restore')),
              TextButton(
                onPressed: onStopBlocking,
                child: const Text('Stop blocking'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Provider;

import '../models/blocked_entry.dart' show BlockedEntry, BlockedReason;
import '../providers/notification_provider.dart'
    show NotificationProvider, RestoreResult;
import '../theme/app_theme.dart' show AppSpace;
import '../widgets/app_icon.dart' show AppIcon;
import '../utils/message_masking.dart' show maskMessageBody;
import '../widgets/empty_state.dart' show EmptyState;
import '../widgets/privacy/privacy_reveal.dart' show PrivacyReveal;

/// Lists notifications that your rules hid, so you can see what a rule hides.
/// Each one can be restored, or its rule can be turned off.
///
/// The log is local to the device and is pruned (see BlockedLogStore). Apps and
/// channels you excluded are handled by Android before the app sees the
/// notification, so they are not listed here.
class BlockedLogScreen extends StatefulWidget {
  const BlockedLogScreen({super.key});

  @override
  State<BlockedLogScreen> createState() => _BlockedLogScreenState();
}

class _BlockedLogScreenState extends State<BlockedLogScreen> {
  List<BlockedEntry>? _entries;
  Object? _error;

  // Entries with an action in progress, so a second tap does nothing.
  final Set<String> _busy = {};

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

  /// Runs [action] once per [busyKey] at a time, and reports a failure.
  Future<void> _run(String busyKey, Future<String> Function() action) async {
    if (!_busy.add(busyKey)) return;
    try {
      final message = await action();
      if (!mounted) return;
      _say(message);
    } catch (e) {
      debugPrint('BlockedLogScreen: action failed: $e');
      if (!mounted) return;
      _say('Something went wrong. Try again.');
    } finally {
      _busy.remove(busyKey);
    }
    if (mounted) await _reload();
  }

  Future<void> _restore(BlockedEntry entry) => _run(entry.identity, () async {
    final result = await _provider.restoreBlocked(entry);
    return switch (result) {
      RestoreResult.restored =>
        // The log keeps little text, so a long message comes back cut.
        entry.body.length >= BlockedEntry.maxBodyLength
            ? 'Restored. The log keeps only the first '
                '${BlockedEntry.maxBodyLength} characters of text.'
            : 'Restored to your notifications',
      RestoreResult.newerExists =>
        'A newer notification from this app is already in your list.',
    };
  });

  Future<void> _turnOffRule(BlockedEntry entry) =>
      _run(entry.identity, () async {
        final r = await _provider.turnOffRuleFor(entry);
        if (!r.ruleFound) return 'That rule no longer exists.';
        final base =
            r.wasEnabled ? 'Rule turned off.' : 'That rule was already off.';
        return r.othersStillMatch
            ? '$base Another rule still hides this. You can turn rules back on '
                'in Rules.'
            : '$base You can turn it back on in Rules.';
      });

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Clear blocked log?'),
            content: const Text(
              'This removes the list of hidden notifications. Your rules '
              'stay as they are.',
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
    await _run('clear', () async {
      await _provider.blockedLog.clear();
      return 'Log cleared';
    });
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
            'Notifications hidden by your rules show up here for 7 days. '
            'They are not saved and stay in the notification shade. '
            'Apps and channels you excluded are handled by Android and are '
            'not listed.',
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
            onTurnOffRule: () => _turnOffRule(entry),
          );
        },
      ),
    );
  }
}

String _reasonLabel(BlockedEntry e) => switch (e.reason) {
  BlockedReason.rule => e.ruleName == null ? 'Rule' : 'Rule: ${e.ruleName}',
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
    required this.onTurnOffRule,
  });

  final BlockedEntry entry;
  final VoidCallback onRestore;
  final VoidCallback onTurnOffRule;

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
                      // Same hide-message setting as the other lists. Only the
                      // body is hidden there, so the title stays as it is.
                      PrivacyReveal(
                        packageName: entry.packageName,
                        id: entry.id,
                        text: entry.body,
                        builder:
                            (context, masked, reveal) => GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: masked ? reveal : null,
                              child: Text(
                                masked
                                    ? maskMessageBody(entry.body)
                                    : entry.body,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  fontStyle: masked ? FontStyle.italic : null,
                                ),
                              ),
                            ),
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
                onPressed: onTurnOffRule,
                child: const Text('Turn off rule'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

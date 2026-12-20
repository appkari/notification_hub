import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Consumer, Provider;

import '../../models/notification_model.dart'
    show SnoozedNotification, TrayNotification, TraySnapshot;
import '../../providers/notification_provider.dart' show NotificationProvider;
import '../../theme/app_theme.dart' show AppSpace;
import '../../utils/message_masking.dart' show maskMessageBody;
import '../privacy/privacy_reveal.dart' show PrivacyReveal;
import '../motion.dart' show FadeSlideIn;
import '../app_icon.dart' show AppIcon;
import '../section_header.dart' show SectionHeader;

/// The silent and ongoing notifications in the notification bar, shown below
/// the saved notifications. Tapping a silent one saves it in Notification Hub
/// and removes it from the notification bar. Ongoing ones can be snoozed.
class NotificationBarView extends StatefulWidget {
  const NotificationBarView({super.key});

  @override
  State<NotificationBarView> createState() => NotificationBarViewState();
}

class NotificationBarViewState extends State<NotificationBarView> {
  List<TrayNotification>? _active;
  TraySnapshot? _snapshot;
  Set<String> _excludedApps = {};
  Set<String> _excludedChannels = {};
  List<SnoozedNotification> _snoozed = [];
  int _lastSavedCount = -1;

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
    String packageName,
    String? channelId,
  ) async {
    if (channelId != null) {
      await provider.openChannelNotificationSettings(
        packageName: packageName,
        channelId: channelId,
      );
    } else {
      await provider.openAppNotificationSettings(packageName);
    }
  }

  /// Reloads the notification bar. Called by the home list on pull-to-refresh.
  Future<void> refresh() => _load();

  @override
  Widget build(BuildContext context) {
    return Consumer<NotificationProvider>(
      builder: (context, provider, _) {
        // A new saved notification usually means the notification bar changed.
        final savedCount = provider.notifications.length;
        if (_lastSavedCount != savedCount) {
          final first = _lastSavedCount == -1;
          _lastSavedCount = savedCount;
          if (!first) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _load();
            });
          }
        }
        final active = _active;
        if (active == null || !provider.isListening) {
          return const SizedBox.shrink();
        }
        final snapshot = _snapshot;
        if (snapshot != null && !snapshot.connected) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Cannot read the notification bar: ${snapshot.error ?? 'Unknown error'}. '
              'Pull down to retry. If it keeps failing, turn notification access off and on again for this app in system settings.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          );
        }
        final silent = active.where((n) => n.canRemove && n.isSilent).toList();
        final ongoing =
            active.where((n) => !n.canRemove && n.isOngoing).toList();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (silent.isNotEmpty) ...[
              SectionHeader(
                title: 'Silent',
                count: silent.length,
                subtitle:
                    'No sound. Tap one to save it here and remove it from the notification bar.',
                trailing: Tooltip(
                  message: 'Remove all silent from the notification bar',
                  child: TextButton(
                    onPressed:
                        silent.any((n) => _canMove(provider, n))
                            ? () => _move(provider, silent)
                            : null,
                    child: const Text('Save all'),
                  ),
                ),
              ),
              for (final n in silent) _tile(provider, n),
            ],
            if (ongoing.isNotEmpty || _snoozed.isNotEmpty) ...[
              SectionHeader(
                title: 'Ongoing',
                count: ongoing.length + _snoozed.length,
                subtitle:
                    'Android will not let any app remove these. Tap one to snooze it, or open its settings.',
                trailing:
                    ongoing.isEmpty
                        ? null
                        : TextButton(
                          onPressed: () => _snooze(provider, ongoing),
                          child: const Text('Snooze all'),
                        ),
              ),
              for (final n in ongoing) _tile(provider, n),
              for (final n in _snoozed) _snoozedTile(provider, n),
            ],
          ],
        );
      },
    );
  }

  /// A row in the notification bar lists. Shared by live and snoozed ones.
  Widget _row({
    required String packageName,
    required String revealId,
    required String appName,
    required String title,
    required String body,
    required String meta,
    required Widget trailing,
    VoidCallback? onTap,
    bool dimmed = false,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final content = InkWell(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
        ),
        padding: const EdgeInsets.fromLTRB(AppSpace.m, 12, AppSpace.s, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppIcon(packageName: packageName, label: appName),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isEmpty ? appName : title,
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (body.isNotEmpty)
                    PrivacyReveal(
                      packageName: packageName,
                      id: revealId,
                      text: body,
                      builder:
                          (context, masked, reveal) => Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: masked ? reveal : null,
                              child: Text(
                                masked ? maskMessageBody(body) : body,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontStyle: masked ? FontStyle.italic : null,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      meta,
                      style: theme.textTheme.labelSmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
    return FadeSlideIn(
      child: dimmed ? Opacity(opacity: 0.7, child: content) : content,
    );
  }

  Widget _snoozedTile(NotificationProvider provider, SnoozedNotification n) {
    final until = TimeOfDay.fromDateTime(n.until).format(context);
    final sameDay = n.until.difference(DateTime.now()).inHours < 24;
    final when = sameDay ? until : '${n.until.day}/${n.until.month} $until';
    return _row(
      packageName: n.packageName,
      revealId: n.key,
      appName: n.appName,
      title: n.title,
      body: n.body,
      meta:
          '${n.appName}${n.channelName != null ? ' - ${n.channelName}' : ''}'
          '\nSnoozed till $when',
      dimmed: true,
      trailing: IconButton(
        icon: const Icon(Icons.settings_outlined),
        tooltip: 'Open notification settings',
        onPressed: () => _openSettings(provider, n.packageName, n.channelId),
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
    final meta = [
      [
        n.appName,
        if (n.channelName != null) n.channelName!,
        'Importance: ${n.importanceLabel}',
      ].join(' - '),
      if (note != null) note,
    ].join('\n');

    return _row(
      packageName: n.packageName,
      revealId: n.key,
      appName: n.appName,
      title: n.title,
      body: n.body,
      meta: meta,
      trailing:
          blocked
              ? IconButton(
                icon: const Icon(Icons.settings_outlined),
                tooltip: 'Open notification settings',
                onPressed:
                    () => _openSettings(provider, n.packageName, n.channelId),
              )
              : Padding(
                padding: const EdgeInsets.all(12),
                child: Icon(
                  Icons.archive_outlined,
                  color:
                      excluded
                          ? Theme.of(context).disabledColor
                          : Theme.of(context).colorScheme.onSurface,
                ),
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

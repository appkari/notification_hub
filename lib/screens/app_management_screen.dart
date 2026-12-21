import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Provider;

import '../models/notification_model.dart' show NotificationChannelInfo;
import '../providers/notification_provider.dart' show NotificationProvider;

import 'package:installed_apps/installed_apps.dart'
    show InstalledApps; // Changed import
import 'package:installed_apps/app_info.dart' show AppInfo;

import 'dart:async' show Timer;
import 'dart:typed_data' show Uint8List;

import '../services/icon_cache_service.dart' show IconCacheService;
import '../theme/app_theme.dart';
import '../utils/excluded_apps.dart' show pruneUninstalledApps;
import '../utils/history_retention.dart'
    show appRetentionChoices, isShorterRetention, retentionLabel;

import 'dart:convert' show base64Encode;

/// Loads installed apps. [packageNames] limits the result to those packages.
///
/// Preinstalled apps (Chrome, Gmail, Phone) carry the system flag, so the
/// screen never hides system apps. It hides non-launchable background
/// components instead.
typedef InstalledAppsLoader =
    Future<List<AppInfo>> Function({
      required bool excludeNonLaunchableApps,
      List<String>? packageNames,
    });

/// Whether an app is installed; null when the check itself fails.
typedef AppInstalledCheck = Future<bool?> Function(String packageName);

/// Loads the icon of one app, or null when it has none.
typedef AppIconLoader = Future<Uint8List?> Function(String packageName);

Future<List<AppInfo>> loadInstalledApps({
  required bool excludeNonLaunchableApps,
  List<String>? packageNames,
}) => InstalledApps.getInstalledApps(
  excludeSystemApps: false,
  excludeNonLaunchableApps: excludeNonLaunchableApps,
  withIcon: false,
  detectPlatformType: false,
  packageNames: packageNames,
);

Future<Uint8List?> loadAppIcon(String packageName) async =>
    (await InstalledApps.getAppInfo(packageName))?.icon;

class AppManagementScreen extends StatefulWidget {
  const AppManagementScreen({
    super.key,
    this.appsLoader = loadInstalledApps,
    this.iconLoader = loadAppIcon,
    this.installedCheck = InstalledApps.isAppInstalled,
  });

  /// Replaceable so tests do not need the platform plugin.
  final InstalledAppsLoader appsLoader;
  final AppIconLoader iconLoader;
  final AppInstalledCheck installedCheck;

  @override
  State<AppManagementScreen> createState() => _AppManagementScreenState();
}

class _AppManagementScreenState extends State<AppManagementScreen> {
  List<AppInfo> _apps = [];
  List<AppInfo> _filteredApps = [];
  bool _isLoading = true;
  String _searchQuery = '';
  Timer? _debounce;
  final IconCacheService _iconCacheService = IconCacheService();
  bool _showBackground = false;
  int _loadToken = 0;
  Set<String> _excludedApps = {};
  Set<String> _excludedChannels = {};
  Set<String> _lowPriority = {};
  Map<String, int> _retention = {};
  bool _retentionUnreadable = false;
  final Map<String, Future<Uint8List?>> _iconFutures = {};

  @override
  void initState() {
    super.initState();
    _loadApps();
  }

  Future<void> _loadApps() async {
    if (!mounted) return;
    // A slower, older response must not overwrite a newer one.
    final token = ++_loadToken;

    setState(() {
      _isLoading = true;
    });

    try {
      // No icons here: they load lazily per visible row.
      final apps = await widget.appsLoader(
        excludeNonLaunchableApps: !_showBackground,
      );
      if (!mounted || token != _loadToken) return;

      final provider = Provider.of<NotificationProvider>(
        context,
        listen: false,
      );
      var excludedApps = await provider.getExcludedApps();
      if (!mounted || token != _loadToken) return;
      // An excluded app that is no longer installed has no row to undo it
      // from, so its exclusion is dropped. A failed check keeps it.
      try {
        excludedApps = await pruneUninstalledApps(
          excludedApps,
          widget.installedCheck,
          provider.includeApp,
        );
      } catch (_) {}
      if (!mounted || token != _loadToken) return;
      final excludedChannels = await provider.getExcludedChannelKeys();
      if (!mounted || token != _loadToken) return;
      // Keep apps the user excluded visible even when they are system apps
      // hidden by the switch, so they can be included again.
      final shown = apps.map((a) => a.packageName).toSet();
      final missing = excludedApps.where((p) => !shown.contains(p)).toList();
      final extra =
          missing.isEmpty
              ? <AppInfo>[]
              : await widget.appsLoader(
                excludeNonLaunchableApps: false,
                packageNames: missing,
              );
      if (!mounted || token != _loadToken) return;
      _excludedApps = excludedApps;
      _excludedChannels = excludedChannels;
      _lowPriority = {...provider.lowPriorityApps};
      final retention = await provider.getHistoryRetentionOverrides();
      if (!mounted || token != _loadToken) return;
      final unreadable = await provider.retentionSettingsUnreadable();
      if (!mounted || token != _loadToken) return;
      _retention = retention;
      setState(() {
        _retentionUnreadable = unreadable;
        _apps = [...apps, ...extra];
        _sortApps();
        _filterApps();
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _isLoading = false;
      });
    }
  }

  void _sortApps() {
    _apps.sort((a, b) {
      final isAExcluded = _excludedApps.contains(a.packageName);
      final isBExcluded = _excludedApps.contains(b.packageName);
      if (isAExcluded != isBExcluded) {
        return isAExcluded ? -1 : 1;
      }
      return a.name.compareTo(b.name);
    });
  }

  void _filterApps() {
    _filteredApps =
        _apps.where((app) {
          return app.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
              app.packageName.toLowerCase().contains(
                _searchQuery.toLowerCase(),
              );
        }).toList();
  }

  Future<void> _resetRetention() async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final days = provider.historyDays;
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Reset per-app history settings?'),
            content: Text(
              'Your per-app history choices will be cleared and every app will '
              'use the default retention (${days == 0 ? 'Forever' : retentionLabel(days)}). '
              'History of apps you had kept longer than that will be deleted '
              'when cleanup resumes, which happens right away. Saved '
              'notifications are kept.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                key: const Key('retention_reset_confirm'),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Reset'),
              ),
            ],
          ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await provider.resetHistoryRetentionOverrides();
    } catch (_) {
      messenger
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(content: Text('Could not reset the history settings')),
        );
      return;
    }
    if (!mounted) return;
    setState(() {
      _retention = {};
      _retentionUnreadable = false;
    });
  }

  /// Asks how long history of [app] is kept and saves the answer.
  Future<void> _chooseRetention(AppInfo app) async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final current = _retention[app.packageName];
    final globalDays = provider.historyDays;
    // A result of null alone cannot tell "Default" from a dismissed dialog.
    final choice = await showDialog<_RetentionChoice>(
      context: context,
      builder:
          (context) => _RetentionDialog(
            appName: app.name,
            current: current,
            globalDays: globalDays,
          ),
    );
    if (choice == null || !mounted) return;
    final newDays = choice.days;
    if (newDays == current) return;

    final before = current ?? globalDays;
    final after = newDays ?? globalDays;
    if (isShorterRetention(currentDays: before, newDays: after)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: const Text('Keep less history?'),
              content: Text(
                'History of ${app.name} older than ${retentionLabel(after)} '
                'will be deleted at the next cleanup. Saved notifications '
                'are kept.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  key: const Key('retention_confirm'),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Keep less'),
                ),
              ],
            ),
      );
      if (confirmed != true || !mounted) return;
    }
    try {
      await provider.setHistoryRetention(app.packageName, newDays);
    } catch (_) {
      messenger
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(content: Text('Could not save the history setting')),
        );
      return;
    }
    if (!mounted) return;
    setState(() {
      _retention = {..._retention};
      if (newDays == null) {
        _retention.remove(app.packageName);
      } else {
        _retention[app.packageName] = newDays;
      }
    });
  }

  /// Channels of [packageName]: the ones seen in captured notifications, plus
  /// excluded ones that were never seen (listed by id).
  List<NotificationChannelInfo> _channelsOf(
    String packageName,
    List<NotificationChannelInfo> known,
  ) {
    final result = [
      for (final c in known)
        if (c.packageName == packageName) c,
    ];
    final seen = result.map((c) => c.storageKey).toSet();
    final prefix = '$packageName|';
    for (final key in _excludedChannels) {
      if (!key.startsWith(prefix) || key.length == prefix.length) continue;
      if (seen.contains(key)) continue;
      final id = key.substring(prefix.length);
      result.add(
        NotificationChannelInfo(
          packageName: packageName,
          appName: '',
          channelId: id,
          channelName: id,
          notificationCount: 0,
        ),
      );
    }
    result.sort(
      (a, b) =>
          a.channelName.toLowerCase().compareTo(b.channelName.toLowerCase()),
    );
    return result;
  }

  int _excludedChannelCount(String packageName) {
    final prefix = '$packageName|';
    return _excludedChannels
        .where((k) => k.startsWith(prefix) && k.length > prefix.length)
        .length;
  }

  /// Switches one channel at once and puts it back if saving fails.
  Future<void> _setChannelEnabled(
    NotificationChannelInfo channel,
    bool enabled,
    VoidCallback refreshSheet,
  ) async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final key = channel.storageKey;
    void apply(bool on) {
      _excludedChannels = {..._excludedChannels};
      on ? _excludedChannels.remove(key) : _excludedChannels.add(key);
    }

    setState(() => apply(enabled));
    refreshSheet();
    try {
      await provider.setChannelEnabled(
        packageName: channel.packageName,
        channelId: channel.channelId,
        enabled: enabled,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => apply(!enabled));
      refreshSheet();
    }
  }

  Future<void> _showChannels(AppInfo app) async {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final known = provider.getKnownNotificationChannels();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheet) {
            final channels = _channelsOf(app.packageName, known);
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.7,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      title: Text(
                        '${app.name} channels',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      subtitle: const Text(
                        'Turn a channel off to stop saving only that channel.',
                      ),
                    ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final channel in channels)
                            SwitchListTile(
                              key: Key('channel_${channel.storageKey}'),
                              title: Text(channel.channelName),
                              subtitle: Text(
                                channel.notificationCount == 0
                                    ? 'No saved notifications'
                                    : '${channel.notificationCount} notification${channel.notificationCount == 1 ? '' : 's'}',
                              ),
                              value:
                                  !_excludedChannels.contains(
                                    channel.storageKey,
                                  ),
                              onChanged:
                                  (on) => _setChannelEnabled(
                                    channel,
                                    on,
                                    () => setSheet(() {}),
                                  ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<Uint8List?> _getAppIcon(String packageName) async {
    // Try cache first
    final cached = await _iconCacheService.getIcon(packageName);
    if (cached != null) return cached;
    try {
      final icon = await widget.iconLoader(packageName);
      if (icon != null) {
        await _iconCacheService.cacheIcon(packageName, base64Encode(icon));
      }
      return icon;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final knownChannels =
        Provider.of<NotificationProvider>(
          context,
          listen: false,
        ).getKnownNotificationChannels();
    return Scaffold(
      appBar: AppBar(title: const Text('Manage Apps')),
      body: Column(
        children: [
          if (_retentionUnreadable)
            Container(
              key: const Key('retention_unreadable_banner'),
              width: double.infinity,
              color: Theme.of(context).colorScheme.errorContainer,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.m,
                vertical: AppSpace.s,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Per-app history settings could not be read. '
                      'Cleanup is paused until they are reset.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('retention_reset'),
                    onPressed: _resetRetention,
                    child: const Text('Reset'),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.m,
              AppSpace.s,
              AppSpace.m,
              AppSpace.s,
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (query) {
                      if (_debounce?.isActive ?? false) _debounce!.cancel();
                      _debounce = Timer(const Duration(milliseconds: 250), () {
                        setState(() {
                          _searchQuery = query;
                          _filterApps();
                        });
                      });
                    },
                    decoration: const InputDecoration(
                      hintText: 'Search apps...',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpace.s),
                Column(
                  children: [
                    Switch(
                      value: _showBackground,
                      onChanged: (value) async {
                        setState(() {
                          _showBackground = value;
                        });
                        await _loadApps();
                      },
                    ),
                    Text(
                      'Show background components',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child:
                _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _filteredApps.isEmpty
                    ? Center(
                      child: Text(
                        'No apps found.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    )
                    : ListView.separated(
                      separatorBuilder: (_, _) => const Divider(),
                      itemCount: _filteredApps.length,
                      itemBuilder: (context, index) {
                        final app = _filteredApps[index];
                        final isSelected =
                            !_excludedApps.contains(app.packageName);
                        return ListTile(
                          leading: FutureBuilder<Uint8List?>(
                            future: _iconFutures.putIfAbsent(
                              app.packageName,
                              () => _getAppIcon(app.packageName),
                            ),
                            builder: (context, snapshot) {
                              if (snapshot.connectionState ==
                                      ConnectionState.done &&
                                  snapshot.data != null) {
                                return ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.memory(
                                    snapshot.data!,
                                    width: 40,
                                    height: 40,
                                  ),
                                );
                              } else {
                                return const SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: Icon(Icons.apps),
                                );
                              }
                            },
                          ),
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  app.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                              ),
                              if (isSelected &&
                                  _excludedChannelCount(app.packageName) >
                                      0) ...[
                                const SizedBox(width: AppSpace.s),
                                _ChannelsOffTag(
                                  key: Key('channels_off_${app.packageName}'),
                                  count: _excludedChannelCount(app.packageName),
                                ),
                              ],
                            ],
                          ),
                          onTap: () => _chooseRetention(app),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(app.packageName),
                              if (_retention[app.packageName] != null)
                                Text(
                                  key: Key('retention_${app.packageName}'),
                                  'Keep history: ${retentionLabel(_retention[app.packageName]!)}',
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_channelsOf(
                                app.packageName,
                                knownChannels,
                              ).isNotEmpty)
                                IconButton(
                                  key: Key('channels_${app.packageName}'),
                                  tooltip: 'Notification channels',
                                  icon: const Icon(Icons.tune),
                                  onPressed: () => _showChannels(app),
                                ),
                              IconButton(
                                key: Key('low_priority_${app.packageName}'),
                                tooltip:
                                    _lowPriority.contains(app.packageName)
                                        ? 'Low priority in quiet hours (on)'
                                        : 'Low priority in quiet hours (off)',
                                icon: Icon(
                                  _lowPriority.contains(app.packageName)
                                      ? Icons.bedtime
                                      : Icons.bedtime_outlined,
                                ),
                                onPressed: () async {
                                  final provider =
                                      Provider.of<NotificationProvider>(
                                        context,
                                        listen: false,
                                      );
                                  final on =
                                      !_lowPriority.contains(app.packageName);
                                  setState(() {
                                    if (on) {
                                      _lowPriority.add(app.packageName);
                                    } else {
                                      _lowPriority.remove(app.packageName);
                                    }
                                  });
                                  await provider.setLowPriority(
                                    app.packageName,
                                    on,
                                  );
                                },
                              ),
                              Checkbox(
                                value: isSelected,
                                onChanged: (checked) async {
                                  final provider =
                                      Provider.of<NotificationProvider>(
                                        context,
                                        listen: false,
                                      );
                                  final messenger = ScaffoldMessenger.of(
                                    context,
                                  );
                                  setState(() {
                                    if (checked == true) {
                                      _excludedApps.remove(app.packageName);
                                    } else {
                                      _excludedApps.add(app.packageName);
                                    }
                                  });
                                  if (checked == true) {
                                    await provider.includeApp(app.packageName);
                                  } else {
                                    final removed = await provider.excludeApp(
                                      app.packageName,
                                    );
                                    if (!mounted) return;
                                    messenger
                                      ..clearSnackBars()
                                      ..showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            '${app.name} excluded — ${removed.length} notification${removed.length == 1 ? '' : 's'} removed',
                                          ),
                                          action: SnackBarAction(
                                            label: 'UNDO',
                                            onPressed: () async {
                                              await provider.includeApp(
                                                app.packageName,
                                              );
                                              await provider
                                                  .restoreNotifications(
                                                    removed,
                                                  );
                                              if (mounted) {
                                                setState(() {
                                                  _excludedApps.remove(
                                                    app.packageName,
                                                  );
                                                  _sortApps();
                                                  _filterApps();
                                                });
                                              }
                                            },
                                          ),
                                          duration: const Duration(seconds: 5),
                                        ),
                                      );
                                  }
                                  if (!mounted) return;
                                  // Re-sort in place: no spinner, scroll kept.
                                  setState(() {
                                    _sortApps();
                                    _filterApps();
                                  });
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    ),
          ),
        ],
      ),
    );
  }
}

/// Marks an app where only some channels are off.
class _ChannelsOffTag extends StatelessWidget {
  const _ChannelsOffTag({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          count == 1 ? '1 channel off' : '$count channels off',
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: scheme.onSecondaryContainer),
        ),
      ),
    );
  }
}

/// What the user picked in [_RetentionDialog]. [days] null means "Default".
class _RetentionChoice {
  const _RetentionChoice(this.days);
  final int? days;
}

class _RetentionDialog extends StatelessWidget {
  const _RetentionDialog({
    required this.appName,
    required this.current,
    required this.globalDays,
  });

  final String appName;
  final int? current;
  final int globalDays;

  @override
  Widget build(BuildContext context) {
    Widget option(int? days, String label, {String? subtitle}) {
      return ListTile(
        key: Key('retention_option_${days ?? 'default'}'),
        title: Text(label),
        subtitle: subtitle == null ? null : Text(subtitle),
        trailing: days == current ? const Icon(Icons.check) : null,
        onTap: () => Navigator.of(context).pop(_RetentionChoice(days)),
      );
    }

    return SimpleDialog(
      title: Text('Keep history of $appName'),
      children: [
        option(
          null,
          'Default',
          subtitle: 'Same as all apps: ${retentionLabel(globalDays)}',
        ),
        for (final days in appRetentionChoices)
          option(days, days == 0 ? 'Forever' : retentionLabel(days)),
      ],
    );
  }
}

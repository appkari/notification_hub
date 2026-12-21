import 'dart:convert' show utf8;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Consumer, Provider;
import 'package:notification_listener_service/notification_listener_service.dart'
    show NotificationListenerService;
import 'package:installed_apps/installed_apps.dart' show InstalledApps;
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/notification_provider.dart' show NotificationProvider;
import '../services/ai_rule_client.dart' show kAiRulesRequirePremium;
import '../services/backup_service.dart'
    show BackupContents, BackupFormatException, BackupService;
import '../services/export_service.dart' show ExportFormat, ExportService;
import '../services/notification_service.dart' show NotificationService;
import '../providers/theme_provider.dart';
import '../models/notification_model.dart' show NotificationChannelInfo;
import '../services/app_version_service.dart';
import '../utils/excluded_apps.dart' show pruneUninstalledApps;
import '../theme/app_theme.dart';
import '../widgets/quiet_hours_settings_section.dart'
    show QuietHoursSettingsSection;
import '../widgets/privacy/privacy_settings_section.dart'
    show PrivacySettingsSection;

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  SettingsScreenState createState() => SettingsScreenState();
}

class SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  // Unknown until the first read, so the switch does not flash "off".
  bool? _hasAccess;
  bool _removeSystemTrayNotification = true; // Default to no removal
  static const _removeSystemTrayKey = 'removeSystemTrayNotification';
  bool _keepaliveEnabled = true;

  // Cached so a provider rebuild does not restart the reads; refreshed
  // explicitly after the user changes the underlying data.
  int _historyDays = 7;
  // Null until the first read completes.
  Set<String>? _excludedApps;
  Set<String> _excludedChannels = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshHistoryDays();
    _refreshExcludedApps();
    _refreshExcludedChannels();
    _refreshAccess();
    _loadSetting();
    _showLockTipIfFirstLaunch();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The user changes this in system settings, so look again on return.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshAccess();
  }

  Future<void> _refreshAccess() async {
    final granted =
        await Provider.of<NotificationProvider>(
          context,
          listen: false,
        ).hasNotificationAccess();
    if (mounted && granted != _hasAccess) setState(() => _hasAccess = granted);
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _removeSystemTrayNotification =
          prefs.getBool(_removeSystemTrayKey) ?? true; // Default to false
      _keepaliveEnabled =
          prefs.getBool(NotificationService.keepaliveKey) ?? true;
    });
  }

  Future<void> _saveSetting(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_removeSystemTrayKey, value);
    // We will inform the native side later
  }

  Future<void> _saveHistoryDays(int days) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('historyDays', days);
  }

  Future<int> _loadHistoryDays() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('historyDays') ?? 7;
  }

  NotificationProvider get _provider =>
      Provider.of<NotificationProvider>(context, listen: false);

  Future<void> _refreshHistoryDays() async {
    final days = await _loadHistoryDays();
    if (mounted) setState(() => _historyDays = days);
  }

  /// Reads the excluded apps and removes the ones no longer installed.
  Future<void> _refreshExcludedApps() async {
    final provider = _provider;
    final excluded = await provider.getExcludedApps();
    Set<String> apps;
    try {
      apps = await pruneUninstalledApps(
        excluded,
        InstalledApps.isAppInstalled,
        provider.includeApp,
      );
    } catch (_) {
      // A failed install check must not hide the list.
      apps = excluded;
    }
    if (mounted) setState(() => _excludedApps = apps);
  }

  Future<void> _refreshExcludedChannels() async {
    final keys = await _provider.getExcludedChannelKeys();
    if (mounted) setState(() => _excludedChannels = keys);
  }

  /// Updates the switch at once and puts it back if saving fails.
  Future<void> _setChannelEnabled(
    NotificationChannelInfo channel,
    bool enabled,
  ) async {
    final key = channel.storageKey;
    final provider = _provider;
    setState(() {
      _excludedChannels = {..._excludedChannels};
      enabled ? _excludedChannels.remove(key) : _excludedChannels.add(key);
    });
    try {
      await provider.setChannelEnabled(
        packageName: channel.packageName,
        channelId: channel.channelId,
        enabled: enabled,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _excludedChannels = {..._excludedChannels};
        enabled ? _excludedChannels.add(key) : _excludedChannels.remove(key);
      });
    }
  }

  Future<void> _changeHistoryDays(int days) async {
    final previous = _historyDays;
    setState(() => _historyDays = days);
    try {
      await _saveHistoryDays(days);
      await _provider.loadHistory();
    } catch (_) {
      if (!mounted) return;
      setState(() => _historyDays = previous);
      await _saveHistoryDays(previous);
    }
  }

  Future<void> _showLockTipIfFirstLaunch() async {
    final prefs = await SharedPreferences.getInstance();
    final shown = prefs.getBool('shownLockTipDialog') ?? false;
    if (!shown && mounted) {
      await Future.delayed(const Duration(milliseconds: 400));
      if (!mounted) return;
      showDialog(
        context: context,
        builder:
            (context) => AlertDialog(
              title: const Text('Tip: Lock Notification Hub in Recents'),
              content: const Text(
                'For best reliability, lock Notification Hub in your recent apps list.\n'
                'On some devices (Xiaomi, Oppo, Vivo, etc.), swipe down on the app in recents and tap the lock icon.\n'
                'This prevents the system from killing the app in the background.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('OK'),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _showOemScreenshots(context);
                  },
                  child: const Text('Show Examples'),
                ),
              ],
            ),
      );
      await prefs.setBool('shownLockTipDialog', true);
    }
  }

  void _showOemScreenshots(BuildContext context) {
    showDialog(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('How to Lock in Recents'),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Xiaomi/MIUI:'),
                  const SizedBox(height: 8),
                  Image.asset('assets/images/lock_xiaomi.png', height: 120),
                  const Text(
                    'Swipe down on the app in recents, tap the lock icon.',
                  ),
                  const Text('Oppo/Vivo/Realme:'),
                  const SizedBox(height: 8),
                  Image.asset('assets/images/lock_oppo.png', height: 120),
                  const Text(
                    'Long-press the app in recents, tap the lock or padlock icon.',
                  ),
                  const Text('Samsung/Pixel:'),
                  const SizedBox(height: 8),
                  Image.asset('assets/images/lock_samsung.png', height: 120),
                  const Text(
                    'No lock needed, but keep battery optimization disabled.',
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Consumer<NotificationProvider>(
        builder: (context, provider, child) {
          return ListView(
            children: [
              _sectionHeading(context, 'Appearance'),
              Consumer<ThemeProvider>(
                builder: (context, themeProvider, _) {
                  return ListTile(
                    title: const Text('Theme'),
                    subtitle: Text(_themeModeLabel(themeProvider.themeMode)),
                    trailing: DropdownButton<ThemeMode>(
                      value: themeProvider.themeMode,
                      items: const [
                        DropdownMenuItem(
                          value: ThemeMode.system,
                          child: Text('System'),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.light,
                          child: Text('Light'),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.dark,
                          child: Text('Dark'),
                        ),
                      ],
                      onChanged: (mode) {
                        if (mode != null) {
                          themeProvider.setThemeMode(mode);
                        }
                      },
                    ),
                  );
                },
              ),

              _sectionHeading(context, 'Capture'),
              SwitchListTile(
                title: const Text('Notification access'),
                subtitle: Text(
                  (_hasAccess ?? false)
                      ? 'On - Notification Hub can read notifications. Switch '
                          'off in system settings to stop.'
                      : 'Off - switch on, then allow Notification Hub in the '
                          'system list.',
                ),
                value: _hasAccess ?? false,
                // Android grants and removes this only in its own settings
                // screen, so either direction opens it and the switch follows
                // the real state when the user comes back.
                onChanged: (_) => provider.openNotificationSettings(),
              ),
              Consumer<NotificationProvider>(
                builder: (context, provider, _) {
                  return SwitchListTile(
                    title: const Text(
                      'Remove from app if source app removes notification',
                    ),
                    subtitle: const Text(
                      'If enabled, notifications will be removed from this app if the original app removes them.',
                    ),
                    value:
                        provider.notificationService.removeIfSourceAppRemoves,
                    onChanged: (value) {
                      provider.setRemoveIfSourceAppRemoves(value);
                    },
                  );
                },
              ),

              Consumer<NotificationProvider>(
                builder: (context, provider, _) {
                  return SwitchListTile(
                    title: const Text('Collapse repeated notifications'),
                    subtitle: const Text(
                      'Show the same message posted again within a minute '
                      'as one notification.',
                    ),
                    value: provider.collapseRepeats,
                    onChanged: provider.setCollapseRepeats,
                  );
                },
              ),
              Consumer<NotificationProvider>(
                builder: (context, provider, _) {
                  return SwitchListTile(
                    title: const Text(
                      'Show latest items on home screen widget',
                    ),
                    subtitle: const Text(
                      'The widget shows only the count by default. If on, it '
                      'also lists the app and title of the latest items, which '
                      'anyone can read on your home or lock screen, including '
                      'OTPs and bank messages.',
                    ),
                    value: provider.widgetShowItems,
                    onChanged: provider.setWidgetShowItems,
                  );
                },
              ),

              ListTile(
                title: const Text('Notification Listener Service'),
                subtitle: Text(provider.isListening ? 'Enabled' : 'Disabled'),
                trailing: Switch(
                  value: provider.isListening,
                  onChanged: (value) async {
                    if (value) {
                      // Check permission before enabling
                      final hasPermission =
                          await NotificationListenerService.isPermissionGranted();
                      if (!hasPermission) {
                        // Show dialog explaining permission requirement
                        if (context.mounted) {
                          await showDialog(
                            context: context,
                            builder:
                                (ctx) => AlertDialog(
                                  title: const Text('Permission Required'),
                                  content: const Text(
                                    'Notification access permission is required to capture notifications. '
                                    'Please enable it in the settings above.',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.of(ctx).pop(),
                                      child: const Text('OK'),
                                    ),
                                  ],
                                ),
                          );
                        }
                        return;
                      }
                      await provider.startListening();
                    } else {
                      await provider.stopListening();
                    }
                  },
                ),
              ),

              SwitchListTile(
                title: const Text('Remove Notifications from Shade'),
                subtitle: const Text(
                  'Saved notifications leave the shade once they are stored, also when the app is closed (open the app once after an update or a rule change so it can tell what to keep). A hide rule with a word in a script the app cannot compare safely (for example Armenian or Cherokee) turns this off while the app is closed. Ones a rule hides, ones from excluded apps, and ongoing ones stay. Turn off to keep every notification in the shade.',
                ),
                value: _removeSystemTrayNotification,
                onChanged: (value) async {
                  setState(() {
                    _removeSystemTrayNotification = value;
                  });
                  await _saveSetting(value);
                  await NotificationService().updateRemoveSystemTraySetting(
                    value,
                  );
                },
              ),

              SwitchListTile(
                title: const Text('Keep App Running in Background'),
                subtitle: const Text(
                  'Shows a persistent notification with your saved count and app icons, and runs a foreground service so Android is less likely to stop the app. It also lets the app tell you when a new app is installed. Uses a little more battery. Off by default; capture works without it, but some phones stop the app more often.',
                ),
                value: _keepaliveEnabled,
                onChanged: (value) async {
                  setState(() {
                    _keepaliveEnabled = value;
                  });
                  await NotificationService().updateKeepaliveSetting(value);
                  if (!mounted) return;
                  // Show what was really applied (the call is undone on failure).
                  setState(() {
                    _keepaliveEnabled = NotificationService().keepaliveEnabled;
                  });
                },
              ),

              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('Tip: Lock Notification Hub in Recents'),
                subtitle: const Text(
                  'For best reliability, lock Notification Hub in your recent apps list.\n'
                  'On some devices (Xiaomi, Oppo, Vivo, etc.), swipe down on the app in recents and tap the lock icon.\n'
                  'This prevents the system from killing the app in the background.',
                ),
              ),
              Builder(
                builder: (context) {
                  final currentDays = _historyDays;
                  return ListTile(
                    // Wrap in ListTile for consistent padding/style
                    title: const Text('Keep History For'),
                    subtitle: const Text(
                      'Apps can use their own setting in Manage Apps',
                    ),
                    trailing: DropdownButton<int>(
                      value: currentDays,
                      items: const [
                        DropdownMenuItem(value: 1, child: Text('1 Day')),
                        DropdownMenuItem(value: 3, child: Text('3 Days')),
                        DropdownMenuItem(value: 7, child: Text('7 Days')),
                        DropdownMenuItem(value: 14, child: Text('14 Days')),
                        DropdownMenuItem(value: 30, child: Text('30 Days')),
                        DropdownMenuItem(value: 0, child: Text('Forever')),
                      ],
                      onChanged: (int? newValue) {
                        if (newValue != null) _changeHistoryDays(newValue);
                      },
                    ),
                  );
                },
              ),

              const QuietHoursSettingsSection(),

              const PrivacySettingsSection(),

              _sectionHeading(context, 'Help'),
              ListTile(
                leading: const Icon(Icons.notifications_active),
                title: const Text('Send Test Notification'),
                subtitle: const Text(
                  'Send a test notification to verify the app is working',
                ),
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('Sending test notification...'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                  try {
                    await provider.sendTestNotification(
                      title: 'Test Notification',
                      body:
                          'This is a test notification sent from Notification Hub',
                    );
                    if (context.mounted) {
                      messenger.showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Test notification posted. It should appear in your list in a moment.',
                          ),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text('Failed: ${e.toString()}'),
                          duration: const Duration(seconds: 3),
                        ),
                      );
                    }
                  }
                },
              ),

              _sectionHeading(context, 'Insights'),
              ListTile(
                leading: const Icon(Icons.bar_chart),
                title: const Text('Dashboard'),
                subtitle: const Text('See when notifications arrive'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pushNamed(context, '/dashboard'),
              ),

              ListTile(
                leading: const Icon(Icons.bookmark_border),
                title: const Text('Saved Notifications'),
                subtitle: const Text('Bookmarked items kept through cleanup'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pushNamed(context, '/saved'),
              ),
              ListTile(
                leading: const Icon(Icons.ios_share),
                title: const Text('Export history'),
                subtitle: const Text('Share active and history as JSON or CSV'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _chooseExportFormat,
              ),
              ListTile(
                leading: const Icon(Icons.backup_outlined),
                title: const Text('Back up everything'),
                subtitle: const Text(
                  'Notifications, rules and per-app history settings in one file',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _confirmBackup,
              ),
              ListTile(
                leading: const Icon(Icons.restore),
                title: const Text('Import / restore'),
                subtitle: const Text('Add a backup or an exported JSON file'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _importBackup,
              ),

              _sectionHeading(context, 'Apps and channels'),
              ListTile(
                title: const Text('Manage Apps'),
                subtitle: const Text('Select which apps to track'),
                trailing: const Icon(Icons.chevron_right),
                onTap:
                    () => Navigator.pushNamed(
                      context,
                      '/apps',
                    ).then((_) => _refreshExcludedApps()),
              ),
              ListTile(
                title: const Text('Rules'),
                subtitle: const Text('Hide, snooze or mark notifications'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pushNamed(context, '/rules'),
              ),
              ListTile(
                title: const Text('Blocked log'),
                subtitle: const Text('See what your rules hid'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pushNamed(context, '/blocked'),
              ),
              // Hidden while the premium gate is off, so no purchase is offered
              // for a feature that is free.
              if (kAiRulesRequirePremium)
                ListTile(
                  title: const Text('Premium'),
                  subtitle: const Text('Subscription and AI rules'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pushNamed(context, '/subscription'),
                ),
              Builder(
                builder: (context) {
                  final excludedApps = _excludedApps;
                  if (excludedApps == null) return const SizedBox.shrink();

                  if (excludedApps.isEmpty) {
                    return ListTile(
                      title: const Text('Excluded Apps'),
                      subtitle: const Text('No apps are currently excluded'),
                    );
                  }

                  return ExpansionTile(
                    title: const Text('Excluded Apps'),
                    subtitle: Text('${excludedApps.length} excluded apps'),
                    children:
                        excludedApps.map((packageName) {
                          final appName = _getAppNameFromPackage(packageName);

                          return Dismissible(
                            key: ValueKey(packageName),
                            direction: DismissDirection.endToStart,
                            background: Container(
                              color:
                                  Theme.of(context).colorScheme.errorContainer,
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpace.l,
                              ),
                              child: Icon(
                                Icons.delete_outline,
                                color:
                                    Theme.of(
                                      context,
                                    ).colorScheme.onErrorContainer,
                              ),
                            ),
                            onDismissed: (direction) async {
                              // Remove synchronously: a dismissed row must
                              // leave the tree in the same frame.
                              setState(() {
                                _excludedApps = {...?_excludedApps}
                                  ..remove(packageName);
                              });
                              try {
                                await provider.includeApp(packageName);
                              } catch (_) {
                                if (mounted) {
                                  setState(() {
                                    _excludedApps = {
                                      ...?_excludedApps,
                                      packageName,
                                    };
                                  });
                                }
                                return;
                              }
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    '$appName will be tracked again',
                                  ),
                                ),
                              );
                            },
                            child: ListTile(
                              title: Text(appName),
                              subtitle: Text(packageName),
                              trailing: TextButton(
                                onPressed: () async {
                                  await provider.includeApp(packageName);
                                  _refreshExcludedApps();
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        '$appName will be tracked again',
                                      ),
                                    ),
                                  );
                                },
                                child: const Text('Remove'),
                              ),
                            ),
                          );
                        }).toList(),
                  );
                },
              ),

              Builder(
                builder: (context) {
                  final excludedChannels = _excludedChannels;
                  final channels = provider.getKnownNotificationChannels();

                  if (channels.isEmpty) {
                    return const ListTile(
                      title: Text('Notification Channels'),
                      subtitle: Text(
                        'Channels will appear here after notifications are captured.',
                      ),
                    );
                  }

                  final groupedChannels =
                      <String, List<NotificationChannelInfo>>{};
                  for (final channel in channels) {
                    groupedChannels
                        .putIfAbsent(channel.packageName, () => [])
                        .add(channel);
                  }

                  final appEntries =
                      groupedChannels.entries.toList()..sort(
                        (a, b) => a.value.first.appName.toLowerCase().compareTo(
                          b.value.first.appName.toLowerCase(),
                        ),
                      );

                  return ExpansionTile(
                    title: const Text('Notification Channels'),
                    subtitle: Text(
                      '${channels.length} tracked channel${channels.length == 1 ? '' : 's'}',
                    ),
                    children:
                        appEntries.map((entry) {
                          final appChannels =
                              entry.value..sort(
                                (a, b) => a.channelName.toLowerCase().compareTo(
                                  b.channelName.toLowerCase(),
                                ),
                              );

                          return ExpansionTile(
                            title: Text(appChannels.first.appName),
                            subtitle: Text(
                              '${appChannels.length} channel${appChannels.length == 1 ? '' : 's'}',
                            ),
                            children:
                                appChannels.map((channel) {
                                  final isEnabled =
                                      !excludedChannels.contains(
                                        channel.storageKey,
                                      );

                                  return ListTile(
                                    title: Text(channel.channelName),
                                    subtitle: Text(
                                      '${channel.notificationCount} notification${channel.notificationCount == 1 ? '' : 's'}',
                                    ),
                                    onTap: () async {
                                      final messenger = ScaffoldMessenger.of(
                                        context,
                                      );
                                      final success = await provider
                                          .openChannelNotificationSettings(
                                            packageName: channel.packageName,
                                            channelId: channel.channelId,
                                          );
                                      if (!mounted || success) return;
                                      messenger.showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Could not open settings for ${channel.channelName}',
                                          ),
                                          duration: const Duration(seconds: 2),
                                        ),
                                      );
                                    },
                                    onLongPress: () async {
                                      final messenger = ScaffoldMessenger.of(
                                        context,
                                      );
                                      await showModalBottomSheet<void>(
                                        context: context,
                                        builder: (sheetContext) {
                                          return SafeArea(
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                ListTile(
                                                  leading: const Icon(
                                                    Icons.block_outlined,
                                                  ),
                                                  title: const Text(
                                                    'Exclude channel',
                                                  ),
                                                  subtitle: Text(
                                                    channel.channelName,
                                                  ),
                                                  onTap: () async {
                                                    Navigator.pop(sheetContext);
                                                    await _setChannelEnabled(
                                                      channel,
                                                      false,
                                                    );
                                                    if (!mounted) return;
                                                    messenger.showSnackBar(
                                                      SnackBar(
                                                        content: Text(
                                                          '${channel.channelName} will be ignored',
                                                        ),
                                                      ),
                                                    );
                                                  },
                                                ),
                                                ListTile(
                                                  leading: const Icon(
                                                    Icons
                                                        .notifications_outlined,
                                                  ),
                                                  title: const Text(
                                                    'Notification settings',
                                                  ),
                                                  subtitle: Text(
                                                    channel.channelName,
                                                  ),
                                                  onTap: () async {
                                                    Navigator.pop(sheetContext);
                                                    final success = await provider
                                                        .openChannelNotificationSettings(
                                                          packageName:
                                                              channel
                                                                  .packageName,
                                                          channelId:
                                                              channel.channelId,
                                                        );
                                                    if (!mounted || success) {
                                                      return;
                                                    }
                                                    messenger.showSnackBar(
                                                      SnackBar(
                                                        content: Text(
                                                          'Could not open settings for ${channel.channelName}',
                                                        ),
                                                        duration:
                                                            const Duration(
                                                              seconds: 2,
                                                            ),
                                                      ),
                                                    );
                                                  },
                                                ),
                                              ],
                                            ),
                                          );
                                        },
                                      );
                                    },
                                    trailing: Switch(
                                      value: isEnabled,
                                      onChanged:
                                          (value) => _setChannelEnabled(
                                            channel,
                                            value,
                                          ),
                                    ),
                                  );
                                }).toList(),
                          );
                        }).toList(),
                  );
                },
              ),

              ListTile(
                title: const Text('About'),
                subtitle: const Text(
                  'Notification Hub captures and organizes your notifications',
                ),
                onTap: () async {
                  final version = await AppVersionService.instance.read();
                  if (!context.mounted) return;
                  showAboutDialog(
                    context: context,
                    applicationName: 'Notification Hub',
                    applicationVersion: version?.display,
                    children: const [
                      SizedBox(height: AppSpace.l),
                      Text(
                        'This app captures notifications from your device and, once saved, removes them from the notification shade '
                        '(you can turn that off in Settings). Notifications will appear in this app, grouped by individual apps.',
                      ),
                    ],
                  );
                },
              ),
              ListTile(
                title: const Text('Privacy Policy'),
                subtitle: const Text('How we handle your data'),
                onTap: () {
                  showDialog(
                    context: context,
                    builder:
                        (context) => AlertDialog(
                          title: const Text('Privacy Policy'),
                          content: const SingleChildScrollView(
                            child: Text(
                              'Notification Hub captures your notifications to display them within the app. '
                              'They are kept on your device and cleared after the period you choose. '
                              'Nothing leaves your device unless you export or back up, share a notification, '
                              'or use the AI rule helper, which sends the sentence you type, your app names and your Play subscription token to our server and on to OpenAI, '
                              'never notification text. Android cloud backup is turned off for this app.'
                              '\n\nWe do not collect analytics or telemetry data.',
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _chooseExportFormat() async {
    final format = await showModalBottomSheet<ExportFormat>(
      context: context,
      builder:
          (sheetContext) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(
                  title: Text('Export history'),
                  subtitle: Text(
                    'Active and history notifications. The file contains '
                    'notification text, so share it with care.',
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.data_object),
                  title: const Text('JSON'),
                  onTap: () => Navigator.pop(sheetContext, ExportFormat.json),
                ),
                ListTile(
                  leading: const Icon(Icons.table_chart_outlined),
                  title: const Text('CSV'),
                  onTap: () => Navigator.pop(sheetContext, ExportFormat.csv),
                ),
              ],
            ),
          ),
    );
    if (format == null || !mounted) return;
    await _exportHistory(format);
  }

  /// True while an export is being built, so a second tap cannot start another.
  bool _exporting = false;

  Future<void> _exportHistory(ExportFormat format) async {
    if (_exporting) return;
    _exporting = true;
    final messenger = ScaffoldMessenger.of(context);
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    try {
      await provider.loadHistory();
      if (!mounted) return;
      if (provider.historyLoadError != null) {
        // loadHistory never throws; sharing now would silently drop history.
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Export cancelled: history could not be loaded'),
          ),
        );
        return;
      }
      final items = provider.exportableNotifications;
      if (items.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Nothing to export')),
        );
        return;
      }
      await ExportService.export(items, format);
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    } finally {
      _exporting = false;
    }
  }

  bool _backingUp = false;

  Future<void> _confirmBackup() async {
    if (_backingUp) return;
    final go = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Back up everything'),
            content: const Text(
              'The backup file contains your notifications as plain text, '
              'including one-time passwords and bank messages, your rules and '
              'your per-app history settings. '
              'Anyone who gets the file can read it. Share it only with '
              'yourself or an app you trust. Icons and other settings are '
              'not included.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Share backup'),
              ),
            ],
          ),
    );
    if (go != true || !mounted) return;
    _backingUp = true;
    final messenger = ScaffoldMessenger.of(context);
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    try {
      await provider.loadHistory();
      if (!mounted) return;
      if (provider.historyLoadError != null) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Backup cancelled: history could not be loaded'),
          ),
        );
        return;
      }
      final text = BackupService.build(
        notifications: provider.exportableNotifications,
        activeKeys: provider.activeMessageKeys,
        rules: provider.rules,
        retention: await provider.getHistoryRetentionOverrides(),
      );
      await ExportService.instance.shareFile(
        utf8.encode(text),
        fileName: BackupService.fileName(DateTime.now()),
        mimeType: 'application/json',
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Backup failed: $e')));
    } finally {
      _backingUp = false;
    }
  }

  bool _importing = false;

  Future<void> _importBackup() async {
    if (_importing) return;
    _importing = true;
    final messenger = ScaffoldMessenger.of(context);
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    try {
      final picked = await BackupService.importer.pickFile();
      if (picked == null || !mounted) return;
      final BackupContents contents;
      try {
        contents = BackupService.parse(picked.bytes);
      } on BackupFormatException catch (e) {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
        return;
      }
      if (contents.notifications.isEmpty &&
          contents.rules.isEmpty &&
          contents.retention.isEmpty) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              contents.skippedNotifications + contents.skippedRules > 0
                  ? 'Nothing valid to import: '
                      '${contents.skippedNotifications + contents.skippedRules}'
                      ' invalid entries'
                  : 'The file has nothing to import',
            ),
          ),
        );
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder:
            (dialogContext) => AlertDialog(
              title: const Text('Import / restore'),
              content: Text(
                'This will add up to ${contents.notifications.length} '
                'notification${contents.notifications.length == 1 ? '' : 's'} '
                'to your history and ${contents.rules.length} '
                'rule${contents.rules.length == 1 ? '' : 's'}. Items already '
                'on this phone are skipped and no existing notification is '
                'deleted or overwritten. Imported rules are switched on '
                'right away and can hide or remove matching notifications, '
                'so review them under Rules afterwards. Imported '
                'notifications can contain one-time passwords and bank '
                'messages.'
                '${contents.retention.isEmpty ? '' : ' It also adds up to ${contents.retention.length} per-app history setting${contents.retention.length == 1 ? '' : 's'} for apps that have none on this phone. Settings that keep history for less time than your default, and your own settings, are not changed.'}',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Import'),
                ),
              ],
            ),
      );
      if (ok != true) return;
      // Finish even when the screen is gone: the result still goes to the
      // messenger taken before the awaits.
      final result = await provider.importBackup(contents);
      messenger.showSnackBar(SnackBar(content: Text(result.summary)));
    } on BackupFormatException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Import failed: $e')));
    } finally {
      _importing = false;
    }
  }

  Widget _sectionHeading(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppSpace.m,
      AppSpace.l,
      AppSpace.m,
      AppSpace.xs,
    ),
    child: Text(title, style: Theme.of(context).textTheme.titleLarge),
  );

  // Helper method to get readable app name from package name
  String _getAppNameFromPackage(String packageName) {
    // Simple implementation similar to the one in NotificationService
    final parts = packageName.split('.');
    if (parts.isEmpty) return 'Unknown';
    return parts.last[0].toUpperCase() + parts.last.substring(1);
  }

  String _themeModeLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'Light';
      case ThemeMode.dark:
        return 'Dark';
      case ThemeMode.system:
        return 'System';
    }
  }
}

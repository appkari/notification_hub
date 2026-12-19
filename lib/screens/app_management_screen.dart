import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Provider;
import '../providers/notification_provider.dart' show NotificationProvider;
import 'package:installed_apps/installed_apps.dart'
    show InstalledApps; // Changed import
import 'package:installed_apps/app_info.dart' show AppInfo;
import 'dart:async' show Timer;
import 'dart:typed_data' show Uint8List;
import '../services/icon_cache_service.dart' show IconCacheService;
import '../theme/app_theme.dart';
import 'dart:convert' show base64Encode;

class AppManagementScreen extends StatefulWidget {
  const AppManagementScreen({super.key});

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
  bool _showSystemApps = false;
  Set<String> _excludedApps = {};

  @override
  void initState() {
    super.initState();
    _loadApps();
  }

  Future<void> _loadApps() async {
    if (!mounted) return;

    setState(() {
      _isLoading = true;
    });

    try {
      // Load all installed apps (without icons for speed)
      // Same arguments as installed_apps 1.x took positionally: the first
      // (excludeSystemApps) was false and the second (withIcon) was the switch.
      final apps = await InstalledApps.getInstalledApps(
        excludeSystemApps: false,
        excludeNonLaunchableApps: false,
        withIcon: _showSystemApps,
        detectPlatformType: false,
      );
      if (!mounted) return;

      final provider = Provider.of<NotificationProvider>(
        context,
        listen: false,
      );
      final excludedApps = await provider.getExcludedApps();
      if (!mounted) return;
      _excludedApps = excludedApps;
      setState(() {
        _apps = apps;
        _apps.sort((a, b) {
          final isAExcluded = excludedApps.contains(a.packageName);
          final isBExcluded = excludedApps.contains(b.packageName);
          if (isAExcluded != isBExcluded) {
            return isAExcluded ? -1 : 1;
          }
          return a.name.compareTo(b.name);
        });
        _filterApps();
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
    }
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
      final appInfo = await InstalledApps.getAppInfo(packageName);
      final icon = appInfo?.icon;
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
    return Scaffold(
      appBar: AppBar(title: const Text('Manage Apps')),
      body: Column(
        children: [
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
                      value: _showSystemApps,
                      onChanged: (value) async {
                        setState(() {
                          _showSystemApps = value;
                        });
                        await _loadApps();
                      },
                    ),
                    Text(
                      'Show system apps',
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
                            future: _getAppIcon(app.packageName),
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
                          title: Text(
                            app.name,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          subtitle: Text(app.packageName),
                          trailing: Checkbox(
                            value: isSelected,
                            onChanged: (checked) async {
                              final provider =
                                  Provider.of<NotificationProvider>(
                                    context,
                                    listen: false,
                                  );
                              final messenger = ScaffoldMessenger.of(context);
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
                                          await provider.restoreNotifications(
                                            removed,
                                          );
                                          if (mounted) {
                                            setState(() {
                                              _excludedApps.remove(
                                                app.packageName,
                                              );
                                            });
                                          }
                                        },
                                      ),
                                      duration: const Duration(seconds: 5),
                                    ),
                                  );
                              }
                              // Refresh the list to reflect changes
                              await _loadApps();
                            },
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

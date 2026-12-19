import 'package:flutter/foundation.dart' show debugPrint;
import 'package:installed_apps/installed_apps.dart' show InstalledApps;
import 'package:shared_preferences/shared_preferences.dart';

class NewAppInfo {
  final String packageName;
  final String name;
  const NewAppInfo(this.packageName, this.name);
}

/// Apps in [installed] whose package is not in [known]. Our own package is
/// never reported.
List<NewAppInfo> newAppsSince(List<NewAppInfo> installed, Set<String> known) {
  return installed
      .where(
        (a) =>
            !known.contains(a.packageName) &&
            !a.packageName.startsWith('in.appkari.notihub'),
      )
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

Future<List<NewAppInfo>> _installedLaunchableApps() async {
  final apps = await InstalledApps.getInstalledApps(
    excludeSystemApps: true,
    excludeNonLaunchableApps: true,
    withIcon: false,
    detectPlatformType: false,
  );
  return [
    for (final a in apps)
      if (a.packageName.isNotEmpty)
        NewAppInfo(a.packageName, a.name.isEmpty ? a.packageName : a.name),
  ];
}

/// Finds apps installed since the last time the user was shown the list.
///
/// The first run only records what is installed, so nobody is asked about
/// every app they already have. New apps stay "new" until [markKnown] is
/// called, so closing the app mid-way asks again next time.
class NewAppsService {
  NewAppsService({Future<List<NewAppInfo>> Function()? loadInstalled})
    : _loadInstalled = loadInstalled ?? _installedLaunchableApps;

  static const knownKey = 'known_installed_packages_v1';
  final Future<List<NewAppInfo>> Function() _loadInstalled;

  Future<List<NewAppInfo>> checkForNewApps() async {
    try {
      final installed = await _loadInstalled();
      // An empty list means the lookup failed. Do nothing rather than record it.
      if (installed.isEmpty) return [];
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(knownKey);
      if (saved == null) {
        await prefs.setStringList(
          knownKey,
          installed.map((a) => a.packageName).toList(),
        );
        return [];
      }
      return newAppsSince(installed, saved.toSet());
    } catch (e) {
      debugPrint('NewAppsService: check failed: $e');
      return [];
    }
  }

  Future<void> markKnown(Iterable<NewAppInfo> apps) async {
    final prefs = await SharedPreferences.getInstance();
    final known =
        (prefs.getStringList(knownKey) ?? const <String>[]).toSet()
          ..addAll(apps.map((a) => a.packageName));
    await prefs.setStringList(knownKey, known.toList());
  }
}

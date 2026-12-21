import 'package:flutter_test/flutter_test.dart';
import 'package:installed_apps/app_info.dart' show AppInfo;
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/screens/app_management_screen.dart';
import 'package:notihub/screens/dashboard_screen.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppInfo _app(
  String name,
  String pkg, {
  bool system = false,
  bool launchable = true,
}) => AppInfo.create({
  'name': name,
  'package_name': pkg,
  'is_system_app': system,
  'is_launchable_app': launchable,
});

class _Provider extends NotificationProvider {
  _Provider({
    List<AppNotification>? notifications,
    Set<String>? excluded,
    Set<String>? excludedChannels,
    this.channels = const [],
    this.failChannelSave = false,
    this.saveDelay = Duration.zero,
  }) : _notifs = notifications ?? [],
       _excluded = excluded ?? {},
       _excludedChannels = excludedChannels ?? {},
       super(autoInitialize: false, store: _Store());

  final List<AppNotification> _notifs;
  final Set<String> _excluded;
  final Set<String> _excludedChannels;
  final List<NotificationChannelInfo> channels;
  final bool failChannelSave;
  final Duration saveDelay;
  final List<String> channelCalls = [];

  @override
  Future<Set<String>> getExcludedChannelKeys() async => {..._excludedChannels};

  @override
  List<NotificationChannelInfo> getKnownNotificationChannels() => channels;

  @override
  Future<void> setChannelEnabled({
    required String packageName,
    required String channelId,
    required bool enabled,
  }) async {
    if (saveDelay > Duration.zero) await Future<void>.delayed(saveDelay);
    if (failChannelSave) throw StateError('disk full');
    channelCalls.add('$packageName|$channelId=$enabled');
    final key = '$packageName|$channelId';
    enabled ? _excludedChannels.remove(key) : _excludedChannels.add(key);
  }

  @override
  Future<Set<String>> getExcludedApps() async => {..._excluded};

  @override
  Future<List<AppNotification>> excludeApp(String packageName) async {
    _excluded.add(packageName);
    return [];
  }

  @override
  Future<void> includeApp(String packageName) async =>
      _excluded.remove(packageName);

  @override
  bool get isInitialized => true;

  @override
  String? get initError => null;

  @override
  List<AppNotification> get notifications => List.unmodifiable(_notifs);
}

class _Store implements NotificationStore {
  @override
  Future<void> setSaved(String packageName, String id, bool saved) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => Future.value();
}

Widget _host(NotificationProvider provider, Widget child) =>
    ChangeNotifierProvider<NotificationProvider>.value(
      value: provider,
      child: MaterialApp(home: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('AppManagementScreen', () {
    final all = [
      _app('Alpha', 'com.alpha'),
      _app('Camera', 'com.sys.camera', system: true),
      _app('SyncService', 'com.sys.sync', system: true, launchable: false),
      _app('Zed', 'com.zed'),
    ];

    Future<List<AppInfo>> loader({
      required bool excludeNonLaunchableApps,
      List<String>? packageNames,
    }) async =>
        all
            .where((a) => !excludeNonLaunchableApps || a.isLaunchableApp)
            .where(
              (a) =>
                  packageNames == null || packageNames.contains(a.packageName),
            )
            .toList();

    testWidgets('preinstalled launchable app visible, background hidden', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          _Provider(),
          AppManagementScreen(
            appsLoader: loader,
            iconLoader: (_) async => null,
            installedCheck: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Camera'), findsOneWidget);
      expect(find.text('SyncService'), findsNothing);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('SyncService'), findsOneWidget);
    });

    testWidgets('excluded background app stays visible with switch off', (
      tester,
    ) async {
      final provider = _Provider(excluded: {'com.sys.sync'});
      await tester.pumpWidget(
        _host(
          provider,
          AppManagementScreen(
            appsLoader: loader,
            iconLoader: (_) async => null,
            installedCheck: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('SyncService'), findsOneWidget);
    });

    testWidgets('an excluded app that is no longer installed is dropped', (
      tester,
    ) async {
      final provider = _Provider(excluded: {'com.gone', 'com.zed'});
      await tester.pumpWidget(
        _host(
          provider,
          AppManagementScreen(
            appsLoader: loader,
            iconLoader: (_) async => null,
            installedCheck: (p) async => p != 'com.gone',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await provider.getExcludedApps(), {'com.zed'});
    });

    testWidgets('a failed install check keeps the exclusion', (tester) async {
      final provider = _Provider(excluded: {'com.zed'});
      await tester.pumpWidget(
        _host(
          provider,
          AppManagementScreen(
            appsLoader: loader,
            iconLoader: (_) async => null,
            installedCheck: (_) async => null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await provider.getExcludedApps(), {'com.zed'});
    });

    testWidgets('icon loaded once per package and toggle keeps list', (
      tester,
    ) async {
      final iconCalls = <String>[];
      await tester.pumpWidget(
        _host(
          _Provider(),
          AppManagementScreen(
            appsLoader: loader,
            iconLoader: (p) async {
              iconCalls.add(p);
              return null;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final before = iconCalls.length;

      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
      expect(iconCalls.length, before);
    });
  });

  group('AppManagementScreen channels', () {
    final apps = [_app('Alpha', 'com.alpha'), _app('Zed', 'com.zed')];

    Future<List<AppInfo>> loader({
      required bool excludeNonLaunchableApps,
      List<String>? packageNames,
    }) async => apps;

    const downloads = NotificationChannelInfo(
      packageName: 'com.alpha',
      appName: 'Alpha',
      channelId: 'dl',
      channelName: 'Downloads',
      notificationCount: 3,
    );
    const news = NotificationChannelInfo(
      packageName: 'com.alpha',
      appName: 'Alpha',
      channelId: 'news',
      channelName: 'News',
      notificationCount: 1,
    );

    Future<_Provider> pump(
      WidgetTester tester, {
      Set<String>? excluded,
      Set<String>? excludedChannels,
      bool failChannelSave = false,
    }) async {
      final provider = _Provider(
        excluded: excluded,
        excludedChannels: excludedChannels,
        channels: [downloads, news],
        failChannelSave: failChannelSave,
      );
      await tester.pumpWidget(
        _host(
          provider,
          AppManagementScreen(
            appsLoader: loader,
            iconLoader: (_) async => null,
            installedCheck: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return provider;
    }

    testWidgets('no tag when no channel is off', (tester) async {
      await pump(tester);
      expect(find.byKey(const Key('channels_off_com.alpha')), findsNothing);
    });

    testWidgets('a tag counts the channels that are off', (tester) async {
      await pump(tester, excludedChannels: {'com.alpha|dl', 'com.alpha|news'});
      expect(find.text('2 channels off'), findsOneWidget);
      expect(find.byKey(const Key('channels_off_com.zed')), findsNothing);
    });

    testWidgets('an excluded app shows no channel tag', (tester) async {
      await pump(
        tester,
        excluded: {'com.alpha'},
        excludedChannels: {'com.alpha|dl'},
      );
      expect(find.byKey(const Key('channels_off_com.alpha')), findsNothing);
    });

    testWidgets('only apps with channels get the channels button', (
      tester,
    ) async {
      await pump(tester);
      expect(find.byKey(const Key('channels_com.alpha')), findsOneWidget);
      expect(find.byKey(const Key('channels_com.zed')), findsNothing);
    });

    testWidgets('a channel never seen but excluded is still listed', (
      tester,
    ) async {
      await pump(tester, excludedChannels: {'com.zed|ghost'});
      expect(find.text('1 channel off'), findsOneWidget);
      await tester.tap(find.byKey(const Key('channels_com.zed')));
      await tester.pumpAndSettle();
      expect(find.text('ghost'), findsOneWidget);
      expect(find.text('No saved notifications'), findsOneWidget);
    });

    testWidgets('switching a channel off adds the tag, on removes it', (
      tester,
    ) async {
      final p = await pump(tester);
      await tester.tap(find.byKey(const Key('channels_com.alpha')));
      await tester.pumpAndSettle();
      expect(find.text('3 notifications'), findsOneWidget);

      await tester.tap(find.byKey(const Key('channel_com.alpha|dl')));
      await tester.pumpAndSettle();
      expect(p.channelCalls, ['com.alpha|dl=false']);
      expect(find.text('1 channel off'), findsOneWidget);

      await tester.tap(find.byKey(const Key('channel_com.alpha|dl')));
      await tester.pumpAndSettle();
      expect(p.channelCalls.last, 'com.alpha|dl=true');
      expect(find.text('1 channel off'), findsNothing);
    });

    testWidgets('a failed save puts the switch back', (tester) async {
      await pump(tester, failChannelSave: true);
      await tester.tap(find.byKey(const Key('channels_com.alpha')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('channel_com.alpha|dl')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('channels_off_com.alpha')), findsNothing);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('channel_com.alpha|dl')),
            )
            .value,
        isTrue,
      );
    });
  });

  group('AppManagementScreen channel reachability', () {
    final all = [
      _app('Alpha', 'com.alpha'),
      _app('Camera', 'com.sys.camera', system: true, launchable: false),
    ];

    Future<List<AppInfo>> loader({
      required bool excludeNonLaunchableApps,
      List<String>? packageNames,
    }) async =>
        all
            .where((a) => !excludeNonLaunchableApps || a.isLaunchableApp)
            .where(
              (a) =>
                  packageNames == null || packageNames.contains(a.packageName),
            )
            .toList();

    Future<_Provider> pump(
      WidgetTester tester,
      Set<String> excludedChannels,
    ) async {
      final provider = _Provider(excludedChannels: excludedChannels);
      await tester.pumpWidget(
        _host(
          provider,
          AppManagementScreen(
            appsLoader: loader,
            iconLoader: (_) async => null,
            installedCheck: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return provider;
    }

    testWidgets('a hidden system app with a channel off stays visible', (
      tester,
    ) async {
      await pump(tester, {'com.sys.camera|flash'});
      expect(find.text('Camera'), findsOneWidget);
      expect(find.text('1 channel off'), findsOneWidget);
    });

    testWidgets('a hidden system app without exclusions stays hidden', (
      tester,
    ) async {
      await pump(tester, {});
      expect(find.text('Camera'), findsNothing);
    });

    testWidgets('no Removed apps entry when every app is installed', (
      tester,
    ) async {
      await pump(tester, {'com.alpha|x'});
      expect(find.byKey(const Key('removed_apps_entry')), findsNothing);
    });

    testWidgets('channels of an uninstalled app can be listed and removed', (
      tester,
    ) async {
      final p = await pump(tester, {'com.gone|a', 'com.gone|b', 'com.alpha|x'});
      expect(find.byKey(const Key('removed_apps_entry')), findsOneWidget);
      expect(
        find.text('1 app not installed with channels off'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('removed_apps_entry')));
      await tester.pumpAndSettle();
      expect(find.text('com.gone'), findsOneWidget);
      expect(find.byKey(const Key('removed_com.gone|a')), findsOneWidget);
      expect(find.byKey(const Key('removed_com.alpha|x')), findsNothing);

      await tester.tap(find.byKey(const Key('remove_com.gone|a')));
      await tester.pumpAndSettle();
      expect(p.channelCalls, ['com.gone|a=true']);
      expect(find.byKey(const Key('removed_com.gone|a')), findsNothing);
      expect(find.byKey(const Key('removed_com.gone|b')), findsOneWidget);

      await tester.tap(find.byKey(const Key('remove_com.gone|b')));
      await tester.pumpAndSettle();
      expect(p.channelCalls.last, 'com.gone|b=true');
      // Nothing left: the sheet says so.
      expect(find.byKey(const Key('removed_apps_empty')), findsOneWidget);
      Navigator.of(tester.element(find.byType(Scaffold).first)).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('removed_apps_entry')), findsNothing);
    });

    testWidgets('closing the sheet before a failed save does not throw', (
      tester,
    ) async {
      final provider = _Provider(
        excludedChannels: {'com.gone|a'},
        failChannelSave: true,
        saveDelay: const Duration(milliseconds: 500),
      );
      await tester.pumpWidget(
        _host(
          provider,
          AppManagementScreen(
            appsLoader: loader,
            iconLoader: (_) async => null,
            installedCheck: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('removed_apps_entry')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('remove_com.gone|a')));
      await tester.pump();
      // Close the sheet while the save is still pending.
      Navigator.of(tester.element(find.text('Removed apps').last)).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('remove_com.gone|a')), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text('1 app not installed with channels off'),
        findsOneWidget,
      );
    });
  });

  group('DashboardScreen', () {
    testWidgets('hourly chart does not overflow at textScaler 2.0', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final provider = _Provider(
        notifications: [
          for (var h = 0; h < 24; h++)
            AppNotification(
              id: '$h',
              packageName: 'com.a',
              appName: 'A',
              title: 't',
              body: 'b',
              timestamp: DateTime(now.year, now.month, now.day, h),
            ),
        ],
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: MaterialApp(
            builder:
                (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: const TextScaler.linear(2.0)),
                  child: child!,
                ),
            home: const DashboardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // The hourly chart lives on the Timeline tab.
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}

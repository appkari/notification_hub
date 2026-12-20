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
  _Provider({List<AppNotification>? notifications, Set<String>? excluded})
    : _notifs = notifications ?? [],
      _excluded = excluded ?? {},
      super(autoInitialize: false, store: _Store());

  final List<AppNotification> _notifs;
  final Set<String> _excluded;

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
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('SyncService'), findsOneWidget);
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

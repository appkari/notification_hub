import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/theme_provider.dart';
import 'package:notihub/screens/app_management_screen.dart';
import 'package:notihub/screens/settings_screen.dart';
import 'package:notihub/utils/quiet_hours.dart';
import 'package:notihub/widgets/home/digest_card.dart';
import 'package:notihub/widgets/home/notification_list_view.dart';
import 'package:notihub/widgets/quiet_hours_settings_section.dart';
import 'package:installed_apps/app_info.dart' show AppInfo;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore;
import 'notification_provider_test.dart' show FakeNotificationProvider;

class _Svc extends FakeService {
  @override
  Future<TraySnapshot> getTraySnapshot() async =>
      const TraySnapshot(items: [], connected: true);

  @override
  Future<List<SnoozedNotification>> loadSnoozed() async => [];
}

class _P extends NotificationProvider {
  _P(DateTime Function() clock)
    : super(
        notificationService: _Svc(),
        iconCacheService: FakeIcons(),
        store: MemStore(),
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
        clock: clock,
      );

  @override
  bool get isInitialized => true;
}

AppNotification _n(String id, String pkg, String title, DateTime at) =>
    AppNotification(
      id: id,
      packageName: pkg,
      appName: pkg == 'com.promo' ? 'Promo' : 'Chat',
      title: title,
      body: 'body $id',
      timestamp: at,
    );

Widget _host(NotificationProvider p, Widget child) => MultiProvider(
  providers: [
    ChangeNotifierProvider<NotificationProvider>.value(value: p),
    ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
  ],
  child: MaterialApp(home: Scaffold(body: child)),
);

void main() {
  final night = DateTime(2026, 1, 5, 23);
  const overnight = QuietHoursConfig(
    enabled: true,
    startMinute: 22 * 60,
    endMinute: 7 * 60,
  );

  setUp(
    () => SharedPreferences.setMockInitialValues({'shownLockTipDialog': true}),
  );

  Future<_P> armed() async {
    final p = _P(() => night);
    await p.setQuietHours(overnight);
    await p.setLowPriority('com.promo', true);
    await p.debugIngest(_n('1', 'com.promo', 'Flash sale', night));
    await p.debugIngest(_n('2', 'com.promo', 'Coupon', night));
    await p.debugIngest(_n('3', 'com.chat', 'Lunch?', night));
    return p;
  }

  // The provider's hold timer is real; the widget tree must be gone and the
  // provider disposed before the test ends.
  Future<void> finish(WidgetTester tester, NotificationProvider p) async {
    await tester.pumpWidget(const SizedBox());
    p.dispose();
  }

  group('digest card on the inbox', () {
    testWidgets('one card on top, held items not in the inbox', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final p = await armed();
      await tester.pumpWidget(_host(p, const NotificationListView()));
      await tester.pumpAndSettle();

      expect(find.byType(DigestCard), findsOneWidget);
      expect(find.text('2 held during quiet hours'), findsOneWidget);
      expect(find.textContaining('Promo 2'), findsOneWidget);
      expect(find.textContaining('07:00'), findsOneWidget);
      // Collapsed: the held titles are not listed, the chat one is.
      expect(find.text('Flash sale'), findsNothing);
      expect(find.text('Lunch?'), findsOneWidget);
      await finish(tester, p);
    });

    testWidgets('tapping expands it and Move to inbox releases', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final p = await armed();
      await tester.pumpWidget(_host(p, const NotificationListView()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('digest_header')));
      await tester.pumpAndSettle();
      expect(find.text('Flash sale'), findsOneWidget);
      expect(find.text('Coupon'), findsOneWidget);

      await tester.tap(find.byKey(const Key('digest_release')));
      await tester.pumpAndSettle();
      expect(find.byType(DigestCard), findsNothing);
      expect(find.text('Flash sale'), findsOneWidget);
      expect(p.heldNotifications, isEmpty);
      expect(p.notifications, hasLength(3));
      await finish(tester, p);
    });

    testWidgets('search finds held items', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final p = await armed();
      await tester.pumpWidget(_host(p, const NotificationListView()));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'coupon');
      await tester.pumpAndSettle();
      expect(find.byType(DigestCard), findsOneWidget);
      expect(find.text('Coupon'), findsOneWidget);
      expect(find.text('Flash sale'), findsNothing);
      expect(find.text('No matches'), findsNothing);

      await tester.enterText(find.byType(TextField), 'zzzz');
      await tester.pumpAndSettle();
      expect(find.byType(DigestCard), findsNothing);
      expect(find.text('No matches'), findsOneWidget);
      await finish(tester, p);
    });

    testWidgets('no card when the feature is off', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final p = _P(() => night);
      await p.setLowPriority('com.promo', true);
      await p.debugIngest(_n('1', 'com.promo', 'Flash sale', night));
      await tester.pumpWidget(_host(p, const NotificationListView()));
      await tester.pumpAndSettle();
      expect(find.byType(DigestCard), findsNothing);
      expect(find.text('Flash sale'), findsOneWidget);
      await finish(tester, p);
    });
  });

  group('settings', () {
    testWidgets('off by default: only the switch shows', (tester) async {
      final p = _P(() => night);
      await tester.pumpWidget(_host(p, const QuietHoursSettingsSection()));
      expect(find.text('Quiet hours and digest'), findsOneWidget);
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('quiet_switch')))
            .value,
        isFalse,
      );
      expect(find.byKey(const Key('quiet_start')), findsNothing);
      await finish(tester, p);
    });

    testWidgets('switch turns it on and shows times and days', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final p = _P(() => night);
      await tester.pumpWidget(_host(p, const QuietHoursSettingsSection()));
      await tester.tap(find.byKey(const Key('quiet_switch')));
      await tester.pumpAndSettle();
      expect(p.quietHours.enabled, isTrue);
      expect(find.text('22:00'), findsOneWidget);
      expect(find.text('07:00'), findsOneWidget);
      expect(find.byKey(const Key('quiet_day_0')), findsOneWidget);

      // Untick Saturday; the last day cannot be unticked.
      await tester.tap(find.byKey(const Key('quiet_day_5')));
      await tester.pumpAndSettle();
      expect(p.quietHours.runsOn(DateTime.saturday), isFalse);
      expect(p.quietHours.runsOn(DateTime.monday), isTrue);
      await finish(tester, p);
    });

    testWidgets('same start and end explains that nothing is held', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final p = _P(() => night);
      await p.setQuietHours(overnight.copyWith(endMinute: 22 * 60));
      await tester.pumpWidget(_host(p, const QuietHoursSettingsSection()));
      expect(find.byKey(const Key('quiet_same_time')), findsOneWidget);
      await finish(tester, p);
    });

    testWidgets('unreadable settings are reported', (tester) async {
      final p = _P(() => night);
      SharedPreferences.setMockInitialValues({
        QuietHoursConfig.enabledKey: true,
        QuietHoursConfig.startKey: 99999,
      });
      await p.testInitialize();
      await tester.pumpWidget(_host(p, const QuietHoursSettingsSection()));
      await tester.pump();
      expect(find.byKey(const Key('quiet_unreadable')), findsOneWidget);
      await finish(tester, p);
    });

    testWidgets('the Settings screen has the section', (tester) async {
      tester.view.physicalSize = const Size(800, 8000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final p = FakeNotificationProvider(isListening: true);
      addTearDown(p.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<NotificationProvider>.value(value: p),
            ChangeNotifierProvider<ThemeProvider>(
              create: (_) => ThemeProvider(),
            ),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Quiet hours and digest'), findsOneWidget);
    });
  });

  group('per-app low priority toggle', () {
    testWidgets('moon button marks and unmarks an app', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('installed_apps'),
        (call) async => true,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('installed_apps'),
          null,
        ),
      );
      final p = FakeNotificationProvider(isListening: true);
      addTearDown(p.dispose);
      Future<List<AppInfo>> loader({
        required bool excludeNonLaunchableApps,
        List<String>? packageNames,
      }) async =>
          packageNames != null
              ? []
              : [
                AppInfo.create({
                  'name': 'Promo',
                  'package_name': 'com.promo',
                  'is_system_app': false,
                  'is_launchable_app': true,
                }),
              ];
      await tester.pumpWidget(
        _host(
          p,
          AppManagementScreen(
            appsLoader: loader,
            iconLoader: (_) async => null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const Key('low_priority_com.promo'));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(p.isLowPriority('com.promo'), isTrue);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(p.isLowPriority('com.promo'), isFalse);
    });
  });
}

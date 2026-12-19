import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/theme_provider.dart';
import 'package:notihub/screens/home_screen.dart';
import 'package:notihub/screens/settings_screen.dart';
import 'package:notihub/services/new_apps_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_provider_test.dart' show FakeNotificationProvider;

Widget app(FakeNotificationProvider p, Widget home) => MultiProvider(
  providers: [
    ChangeNotifierProvider<NotificationProvider>.value(value: p),
    ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
  ],
  child: MaterialApp(home: home),
);

HomeScreen homeScreen() =>
    HomeScreen(newAppsService: NewAppsService(loadInstalled: () async => []));

void main() {
  // The first-launch lock tip dialog would cover the Settings screen.
  setUp(
    () => SharedPreferences.setMockInitialValues({'shownLockTipDialog': true}),
  );

  group('access bottom sheet on open', () {
    testWidgets('shows when access is missing and Allow opens settings', (
      tester,
    ) async {
      final p = FakeNotificationProvider(isListening: false, hasAccess: false);
      addTearDown(p.dispose);
      await tester.pumpWidget(app(p, homeScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Allow notification access'), findsOneWidget);

      await tester.tap(find.text('Allow access'));
      await tester.pumpAndSettle();
      expect(p.openSettingsCalls, 1);
      expect(find.text('Allow notification access'), findsNothing);
    });

    testWidgets('Not now closes it without opening settings', (tester) async {
      final p = FakeNotificationProvider(isListening: false, hasAccess: false);
      addTearDown(p.dispose);
      await tester.pumpWidget(app(p, homeScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(p.openSettingsCalls, 0);
      expect(find.text('Allow notification access'), findsNothing);
    });

    testWidgets('does not show when access is already granted', (tester) async {
      final p = FakeNotificationProvider(isListening: true);
      addTearDown(p.dispose);
      await tester.pumpWidget(app(p, homeScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Allow notification access'), findsNothing);
    });
  });

  group('Settings notification access switch', () {
    Finder accessSwitch() =>
        find.widgetWithText(SwitchListTile, 'Notification access');

    testWidgets('is off without access and opens system settings', (
      tester,
    ) async {
      final p = FakeNotificationProvider(isListening: false, hasAccess: false);
      addTearDown(p.dispose);
      await tester.pumpWidget(app(p, const SettingsScreen()));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(accessSwitch()).value, isFalse);

      await tester.tap(accessSwitch());
      await tester.pumpAndSettle();
      expect(p.openSettingsCalls, 1);
    });

    testWidgets('is on with access, and toggling off opens system settings', (
      tester,
    ) async {
      final p = FakeNotificationProvider(isListening: true);
      addTearDown(p.dispose);
      await tester.pumpWidget(app(p, const SettingsScreen()));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(accessSwitch()).value, isTrue);

      await tester.tap(accessSwitch());
      await tester.pumpAndSettle();
      expect(p.openSettingsCalls, 1);
    });
  });

  testWidgets('switch follows the real state when the app resumes', (
    tester,
  ) async {
    final p = FakeNotificationProvider(isListening: false, hasAccess: false);
    addTearDown(p.dispose);
    await tester.pumpWidget(app(p, const SettingsScreen()));
    await tester.pumpAndSettle();
    Finder sw() => find.widgetWithText(SwitchListTile, 'Notification access');
    expect(tester.widget<SwitchListTile>(sw()).value, isFalse);

    p.hasAccess = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(sw()).value, isTrue);
  });
}

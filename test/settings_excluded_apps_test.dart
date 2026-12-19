import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/theme_provider.dart';
import 'package:notihub/screens/settings_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_provider_test.dart' show FakeNotificationProvider;

class _ExcludedProvider extends FakeNotificationProvider {
  _ExcludedProvider(this.excluded) : super(isListening: true);

  final Set<String> excluded;
  final List<String> included = [];

  @override
  Future<Set<String>> getExcludedApps() async => {...excluded};

  @override
  Future<void> includeApp(String packageName) async {
    excluded.remove(packageName);
    included.add(packageName);
  }
}

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({'shownLockTipDialog': true}),
  );

  testWidgets('swiping an excluded app removes the row without error', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    // Every excluded app counts as installed.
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
    final p = _ExcludedProvider({'com.example.target', 'com.example.other'});
    addTearDown(p.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<NotificationProvider>.value(value: p),
          ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Excluded Apps'));
    await tester.pumpAndSettle();
    expect(find.text('com.example.target'), findsOneWidget);

    await tester.drag(find.text('com.example.target'), const Offset(-600, 0));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('com.example.target'), findsNothing);
    expect(find.text('com.example.other'), findsOneWidget);
    expect(p.included, ['com.example.target']);
  });
}

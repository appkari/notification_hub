// Renders sample screens to PNG for the Play Store listing. Not part of the
// normal suite (skipped unless STORE_SCREENSHOTS=1); run with:
//   STORE_SCREENSHOTS=1 flutter test test/store_screenshots
// Output goes to build/store_screenshots/. All data below is made up.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'dart:typed_data' show ByteData;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/subscription_provider.dart';
import 'package:notihub/providers/theme_provider.dart';
import 'package:notihub/screens/home_screen.dart';
import 'package:notihub/screens/rules_screen.dart';
import 'package:notihub/services/rule_engine.dart' show StoredRule;
import 'package:notihub/theme/app_theme.dart';
import 'package:notihub/utils/quiet_hours.dart';
import 'package:notihub/widgets/quiet_hours_settings_section.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../notification_provider_test.dart' show FakeNotificationProvider;

final _now = DateTime(2026, 12, 21, 9, 41);

AppNotification _n(
  String id,
  String pkg,
  String app,
  String title,
  String body,
  int minutesAgo,
) => AppNotification(
  id: id,
  packageName: pkg,
  appName: app,
  title: title,
  body: body,
  timestamp: _now.subtract(Duration(minutes: minutesAgo)),
);

class _Demo extends FakeNotificationProvider {
  _Demo({super.notifications, List<StoredRule>? rules, QuietHoursConfig? quiet})
    : _rules = rules ?? const [],
      _quiet = quiet ?? const QuietHoursConfig(),
      super(isListening: true);

  final List<StoredRule> _rules;
  final QuietHoursConfig _quiet;

  @override
  List<StoredRule> get rules => _rules;

  @override
  QuietHoursConfig get quietHours => _quiet;
}

StoredRule _rule(String id, Map<String, dynamic> json) =>
    StoredRule(id: id, rule: Rule.tryParse(json)!);

Future<void> _loadFont() async {
  Future<ByteData> bytes(String path) async =>
      ByteData.sublistView(File(path).readAsBytesSync());
  await (FontLoader('DM Sans')
    ..addFont(bytes('assets/fonts/DMSans.ttf'))).load();
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    await (FontLoader('MaterialIcons')..addFont(
      bytes(
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ),
    )).load();
  }
}

Widget _app(NotificationProvider p, Widget home, {bool dark = false}) =>
    MultiProvider(
      providers: [
        ChangeNotifierProvider<NotificationProvider>.value(value: p),
        ChangeNotifierProvider<SubscriptionProvider>(
          create: (_) => SubscriptionProvider(),
        ),
        ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? AppTheme.dark : AppTheme.light,
        home: home,
      ),
    );

Future<void> _shoot(WidgetTester tester, String name) async {
  final boundary = tester.firstRenderObject<RenderRepaintBoundary>(
    find.byType(RepaintBoundary).first,
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final f = File('build/store_screenshots/$name.png')
      ..createSync(recursive: true);
    f.writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

final _enabled = Platform.environment['STORE_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadFont();
  });
  setUp(
    () => SharedPreferences.setMockInitialValues({'shownLockTipDialog': true}),
  );

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2160);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  testWidgets('01 inbox', (tester) async {
    phone(tester);
    final p = _Demo(
      notifications: [
        _n(
          '1',
          'com.chat',
          'Chat',
          'Priya',
          'Lunch at 1? The new place near the office',
          2,
        ),
        _n(
          '2',
          'com.chat',
          'Chat',
          'Weekend crew',
          'Who is booking the cabin?',
          9,
        ),
        _n(
          '3',
          'com.bank',
          'Bank',
          'Your code',
          'Your one-time code is 482913. Do not share it.',
          14,
        ),
        _n('4', 'com.mail', 'Mail', 'Invoice 1042', 'Payment due Friday', 35),
        _n(
          '5',
          'com.ride',
          'Rides',
          'Driver arriving',
          'Arjun is 2 min away',
          41,
        ),
        _n(
          '6',
          'com.news',
          'News',
          'Morning briefing',
          'Five stories you may have missed',
          95,
        ),
      ],
    );
    await tester.pumpWidget(_app(p, const HomeScreen()));
    await tester.pumpAndSettle();
    await _shoot(tester, '01_inbox');
  }, skip: !_enabled);

  testWidgets('02 rules', (tester) async {
    phone(tester);
    final p = _Demo(
      rules: [
        _rule('a', {
          'name': 'Quiet promos',
          'action': 'ignore',
          'appNames': ['shop'],
          'anyWords': ['sale', 'off'],
        }),
        _rule('b', {
          'name': 'Group chat later',
          'action': 'snooze',
          'snoozeMinutes': 120,
          'appNames': ['chat'],
          'anyWords': ['weekend'],
        }),
        _rule('c', {
          'name': 'Bank is important',
          'action': 'important',
          'appNames': ['bank'],
        }),
      ],
    );
    await tester.pumpWidget(_app(p, const RulesScreen(requirePremium: false)));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).first,
      'hide delivery promos after 10pm',
    );
    await tester.pumpAndSettle();
    await _shoot(tester, '02_rules');
  }, skip: !_enabled);

  testWidgets('03 quiet hours', (tester) async {
    phone(tester);
    final p = _Demo(
      quiet: const QuietHoursConfig(
        enabled: true,
        startMinute: 22 * 60,
        endMinute: 7 * 60,
      ),
    );
    await tester.pumpWidget(
      _app(
        p,
        const Scaffold(
          body: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: QuietHoursSettingsSection(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _shoot(tester, '03_quiet_hours');
  }, skip: !_enabled);

  testWidgets('04 inbox dark', (tester) async {
    phone(tester);
    final p = _Demo(
      notifications: [
        _n('1', 'com.chat', 'Chat', 'Priya', 'Lunch at 1?', 2),
        _n(
          '3',
          'com.bank',
          'Bank',
          'Your code',
          'Your one-time code is 482913.',
          14,
        ),
        _n('4', 'com.mail', 'Mail', 'Invoice 1042', 'Payment due Friday', 35),
      ],
    );
    await tester.pumpWidget(_app(p, const HomeScreen(), dark: true));
    await tester.pumpAndSettle();
    await _shoot(tester, '04_inbox_dark');
  }, skip: !_enabled);
}

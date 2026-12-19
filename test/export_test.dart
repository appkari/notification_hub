import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/theme_provider.dart';
import 'package:notihub/screens/settings_screen.dart';
import 'package:notihub/services/export_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert' show jsonDecode, utf8;

import 'notification_provider_test.dart' show FakeNotificationProvider;

AppNotification _n(
  String id, {
  String pkg = 'com.a',
  String title = 't',
  String body = 'b',
  bool saved = false,
  int ms = 0,
  String? channelId,
  String? channelName,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: 'App $pkg',
  title: title,
  body: body,
  timestamp: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
  channelId: channelId,
  channelName: channelName,
  saved: saved,
  iconData: 'SECRETICON',
);

class _FakeExport implements ExportDelegate {
  final files = <(String, String, String)>[];
  Object? error;

  @override
  Future<void> shareFile(
    List<int> bytes, {
    required String fileName,
    required String mimeType,
  }) async {
    if (error != null) throw error!;
    files.add((fileName, mimeType, utf8.decode(bytes)));
  }
}

class _ExportProvider extends FakeNotificationProvider {
  _ExportProvider(this.items) : super(isListening: true);
  final List<AppNotification> items;
  int loads = 0;
  String? historyError;

  @override
  String? get historyLoadError => historyError;

  @override
  List<AppNotification> get exportableNotifications => items;

  @override
  Future<void> loadHistory() async => loads++;
}

void main() {
  group('toJson', () {
    test('empty list', () => expect(ExportService.toJson([]), '[]'));

    test('fields, saved flag, no icon, unicode', () {
      final out = ExportService.toJson([
        _n(
          '1',
          title: 'Héllo 日本 \u{1F600}',
          body: 'line1\nline2 "q"',
          saved: true,
          ms: 1000,
          channelId: 'c',
          channelName: 'Chan',
        ),
      ]);
      expect(out, isNot(contains('SECRETICON')));
      expect(out, contains('\n  {'));
      final m = (jsonDecode(out) as List).single as Map<String, dynamic>;
      expect(m['package'], 'com.a');
      expect(m['id'], '1');
      expect(m['title'], 'Héllo 日本 \u{1F600}');
      expect(m['body'], 'line1\nline2 "q"');
      expect(m['timestamp'], '1970-01-01T00:00:01.000Z');
      expect(m['channelId'], 'c');
      expect(m['channelName'], 'Chan');
      expect(m['saved'], true);
      expect(m.containsKey('iconData'), isFalse);
    });
  });

  group('toCsv', () {
    test('empty list is header only', () {
      expect(
        ExportService.toCsv([]),
        'package,appName,id,title,body,timestamp,channelId,channelName,saved\r\n',
      );
    });

    test('quotes commas, doubles quotes, keeps newlines inside quotes', () {
      final out = ExportService.toCsv([
        _n('1', title: 'a,b', body: 'say "hi"\nbye'),
      ]);
      expect(out, contains(',"a,b",'));
      expect(out, contains('"say ""hi""\nbye"'));
      expect(out.endsWith('\r\n'), isTrue);
      expect(out.split('\r\n').length, 3);
    });

    test('unicode survives and saved flag is written', () {
      final out = ExportService.toCsv([
        _n('1', title: 'Héllo 日本', saved: true),
        _n('2'),
      ]);
      expect(out, contains('Héllo 日本'));
      expect(out, contains(',true\r\n'));
      expect(out, contains(',false\r\n'));
      expect(out, isNot(contains('SECRETICON')));
    });

    test('guards against formula injection', () {
      for (final s in ['=SUM(A1)', '+1', '-1', '@x', '\tx']) {
        final out = ExportService.toCsv([_n('1', title: s)]);
        expect(out, contains(",'$s,"), reason: s);
      }
      // Combined with quoting.
      final out = ExportService.toCsv([_n('1', title: '=a,b')]);
      expect(out, contains(',"\'=a,b",'));
      // Safe text is untouched.
      expect(ExportService.toCsv([_n('1', title: 'a=b')]), contains(',a=b,'));
    });
  });

  test('fileName', () {
    final now = DateTime(2026, 3, 4, 5, 6, 7);
    expect(
      ExportService.fileName(ExportFormat.json, now),
      'notification_hub_export_20260304_050607.json',
    );
    expect(
      ExportService.fileName(ExportFormat.csv, now),
      'notification_hub_export_20260304_050607.csv',
    );
  });

  test('merge dedups by package + id and sorts newest first', () {
    final merged = ExportService.merge(
      [_n('1', ms: 5), _n('1', pkg: 'com.b', ms: 1)],
      [_n('1', ms: 9), _n('2', ms: 7)],
    );
    expect(merged.map((n) => '${n.packageName}:${n.id}'), [
      'com.a:2',
      'com.a:1',
      'com.b:1',
    ]);
    expect(merged[1].timestamp.millisecondsSinceEpoch, 5);
  });

  group('settings export action', () {
    late _FakeExport fake;
    late ExportDelegate previous;

    setUp(() {
      SharedPreferences.setMockInitialValues({'shownLockTipDialog': true});
      fake = _FakeExport();
      previous = ExportService.instance;
      ExportService.instance = fake;
    });
    tearDown(() => ExportService.instance = previous);

    Future<_ExportProvider> pump(
      WidgetTester tester,
      List<AppNotification> items, {
      String? historyError,
    }) async {
      tester.view.physicalSize = const Size(800, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final p = _ExportProvider(items)..historyError = historyError;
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
      await tester.pump();
      return p;
    }

    testWidgets('shares a JSON file', (tester) async {
      final p = await pump(tester, [_n('1', title: 'hello')]);
      await tester.tap(find.text('Export history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('JSON'));
      await tester.pumpAndSettle();
      expect(p.loads, 1);
      expect(fake.files, hasLength(1));
      expect(fake.files.single.$1, endsWith('.json'));
      expect(fake.files.single.$2, 'application/json');
      expect(fake.files.single.$3, contains('hello'));
    });

    testWidgets('shares a CSV file', (tester) async {
      await pump(tester, [_n('1')]);
      await tester.tap(find.text('Export history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CSV'));
      await tester.pumpAndSettle();
      expect(fake.files.single.$2, 'text/csv');
      expect(fake.files.single.$3, startsWith('package,appName'));
    });

    testWidgets('empty shows a snackbar and shares nothing', (tester) async {
      await pump(tester, []);
      await tester.tap(find.text('Export history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CSV'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing to export'), findsOneWidget);
      expect(fake.files, isEmpty);
    });

    testWidgets('a failed history load cancels instead of exporting part', (
      tester,
    ) async {
      await pump(tester, [_n('1')], historyError: 'Could not load history: x');
      await tester.tap(find.text('Export history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('JSON'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('history could not be loaded'),
        findsOneWidget,
      );
      expect(fake.files, isEmpty);
    });

    testWidgets('share error shows a snackbar', (tester) async {
      fake.error = StateError('boom');
      await pump(tester, [_n('1')]);
      await tester.tap(find.text('Export history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('JSON'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Export failed'), findsOneWidget);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/services/new_apps_service.dart';
import 'package:notihub/widgets/new_apps_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

const a = NewAppInfo('com.a', 'Alpha');
const b = NewAppInfo('com.b', 'beta');
const own = NewAppInfo('in.appkari.notihub.development', 'Hub');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('newAppsSince skips known apps and our own, sorted by name', () {
    final r = newAppsSince([b, a, own], {'com.zzz'});
    expect(r.map((e) => e.packageName), ['com.a', 'com.b']);
    expect(newAppsSince([a, b], {'com.a', 'com.b'}), isEmpty);
  });

  test('first run only records installed apps', () async {
    final s = NewAppsService(loadInstalled: () async => [a, b]);
    expect(await s.checkForNewApps(), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(NewAppsService.knownKey), ['com.a', 'com.b']);
  });

  test('later runs report new apps until they are marked known', () async {
    SharedPreferences.setMockInitialValues({
      NewAppsService.knownKey: ['com.a'],
    });
    final s = NewAppsService(loadInstalled: () async => [a, b]);
    expect((await s.checkForNewApps()).map((e) => e.packageName), ['com.b']);
    expect(await s.checkForNewApps(), hasLength(1));
    await s.markKnown([b]);
    expect(await s.checkForNewApps(), isEmpty);
  });

  test('a failed lookup records nothing', () async {
    final empty = NewAppsService(loadInstalled: () async => []);
    expect(await empty.checkForNewApps(), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(NewAppsService.knownKey), isNull);
    final broken = NewAppsService(loadInstalled: () async => throw 'boom');
    expect(await broken.checkForNewApps(), isEmpty);
  });

  Future<Set<String>?> open(
    WidgetTester tester,
    Future<void> Function() act,
  ) async {
    Set<String>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder:
              (context) => TextButton(
                onPressed: () async {
                  result = await showNewAppsDialog(context, [a, b]);
                },
                child: const Text('go'),
              ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await act();
    return result;
  }

  testWidgets('dialog tracks everything by default', (tester) async {
    final r = await open(tester, () async {
      expect(find.text('Alpha'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
    });
    expect(r, isEmpty);
  });

  testWidgets('switching an app off excludes it', (tester) async {
    final r = await open(tester, () async {
      await tester.tap(find.text('beta'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
    });
    expect(r, {'com.b'});
  });
}

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart' show NativeDatabase;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:installed_apps/app_info.dart' show AppInfo;
import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/screens/app_management_screen.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/utils/history_retention.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show Harness, MemStore, sqliteSkip;

final _now = DateTime.now();
DateTime _daysAgo(int d) => _now.subtract(Duration(days: d));

db.NotificationHistoryCompanion _hist(
  String pkg,
  String id,
  int daysAgo, {
  bool saved = false,
}) => db.NotificationHistoryCompanion.insert(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: 't',
  body: 'b',
  timestamp: _daysAgo(daysAgo),
  archivedAt: Value(_daysAgo(daysAgo)),
  saved: Value(saved),
);

Future<void> _seed(
  Future<void> Function(db.NotificationHistoryCompanion) insert,
) async {
  // Banking and promo rows at 0, 5, 40 and 120 days old.
  for (final pkg in ['com.bank', 'com.promo', 'com.other']) {
    for (final age in [0, 5, 40, 120]) {
      await insert(_hist(pkg, 'a$age', age));
    }
  }
}

Future<void> _setPrefs({
  int? days,
  Map<String, int>? overrides,
  String? rawOverrides,
}) async {
  SharedPreferences.setMockInitialValues({
    if (days != null) 'historyDays': days,
    if (rawOverrides != null) historyRetentionOverridesKey: rawOverrides,
    if (overrides != null)
      historyRetentionOverridesKey: encodeRetentionOverrides(overrides),
  });
}

Set<String> _ids(Iterable<db.NotificationHistoryData> rows, String pkg) =>
    rows.where((r) => r.packageName == pkg).map((r) => r.id).toSet();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NotificationProvider.loadRetryDelay = Duration.zero;
  });

  group('retention helpers', () {
    test('parse: missing is empty, valid map is read', () {
      expect(parseRetentionOverrides(null), isEmpty);
      expect(parseRetentionOverrides(''), isEmpty);
      expect(parseRetentionOverrides('{"a":90,"b":0}'), {'a': 90, 'b': 0});
    });

    test('parse: top level garbage is unreadable (null), not empty', () {
      for (final bad in [
        'not json',
        '[1]',
        '"x"',
        'null',
        '7',
        '{broken',
        ' ',
      ]) {
        expect(parseRetentionOverrides(bad), isNull, reason: bad);
      }
    });

    test('parse: bad entries are read one by one', () {
      // Bad values mean 0 (keep forever), never "default"; blank keys go.
      expect(
        parseRetentionOverrides(
          '{"neg":-1,"str":"7","nul":null,"bool":true,"frac":7.5,'
          '"whole":7.0,"exp":1e2,"":7,"  ":3,"ok":30,"zero":0}',
        ),
        {
          'neg': 0,
          'str': 0,
          'nul': 0,
          'bool': 0,
          'frac': 0,
          'whole': 7,
          'exp': 100,
          'ok': 30,
          'zero': 0,
        },
      );
    });

    test('parse: absurdly large days mean forever', () {
      expect(parseRetentionOverrides('{"a":99999999999,"b":1e30,"c":100000}'), {
        'a': 0,
        'b': 0,
        'c': 100000,
      });
    });

    test('labels and shorter-than', () {
      expect(retentionLabel(0), 'Forever');
      expect(retentionLabel(1), '1 day');
      expect(retentionLabel(90), '90 days');
      expect(isShorterRetention(currentDays: 90, newDays: 7), isTrue);
      expect(isShorterRetention(currentDays: 7, newDays: 90), isFalse);
      expect(isShorterRetention(currentDays: 0, newDays: 90), isTrue);
      expect(isShorterRetention(currentDays: 90, newDays: 0), isFalse);
      expect(isShorterRetention(currentDays: 0, newDays: 0), isFalse);
      expect(isShorterRetention(currentDays: 7, newDays: 7), isFalse);
    });
  });

  group('database pruning (real SQLite)', () {
    Future<db.AppDatabase> open() async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      await _seed(d.insertHistory);
      return d;
    }

    test('per package cutoff deletes only that app', () async {
      final d = await open();
      await d.deleteHistoryOlderThanForPackage('com.promo', _daysAgo(1));
      final rows = await d.getAllHistory();
      expect(_ids(rows, 'com.promo'), {'a0'});
      expect(_ids(rows, 'com.bank'), hasLength(4));
      expect(_ids(rows, 'com.other'), hasLength(4));
    }, skip: sqliteSkip);

    test('override pass, then default pass for the other apps', () async {
      final d = await open();
      await d.pruneHistory(
        defaultCutoff: _daysAgo(7),
        overrideCutoffs: {'com.bank': _daysAgo(90), 'com.promo': _daysAgo(1)},
      );
      final rows = await d.getAllHistory();
      expect(_ids(rows, 'com.bank'), {'a0', 'a5', 'a40'});
      expect(_ids(rows, 'com.promo'), {'a0'});
      expect(_ids(rows, 'com.other'), {'a0', 'a5'});
    }, skip: sqliteSkip);

    test('null override cutoff (forever) is exempt from the default', () async {
      final d = await open();
      await d.pruneHistory(
        defaultCutoff: _daysAgo(7),
        overrideCutoffs: {'com.bank': null},
      );
      final rows = await d.getAllHistory();
      expect(_ids(rows, 'com.bank'), hasLength(4));
      expect(_ids(rows, 'com.other'), {'a0', 'a5'});
    }, skip: sqliteSkip);

    test('no default cutoff keeps other apps, overrides still prune', () async {
      final d = await open();
      await d.pruneHistory(overrideCutoffs: {'com.promo': _daysAgo(1)});
      final rows = await d.getAllHistory();
      expect(_ids(rows, 'com.promo'), {'a0'});
      expect(_ids(rows, 'com.bank'), hasLength(4));
      expect(rows, hasLength(9));
    }, skip: sqliteSkip);

    test('no overrides behaves like the global prune', () async {
      final d = await open();
      await d.pruneHistory(defaultCutoff: _daysAgo(7));
      expect((await d.getAllHistory()).map((r) => r.id).toSet(), {'a0', 'a5'});
      expect(await d.getAllHistory(), hasLength(6));
    }, skip: sqliteSkip);

    test('saved rows survive every pass', () async {
      final d = await open();
      await d.insertHistory(_hist('com.promo', 'keep1', 300, saved: true));
      await d.insertHistory(_hist('com.other', 'keep2', 300, saved: true));
      await d.pruneHistory(
        defaultCutoff: _daysAgo(1),
        overrideCutoffs: {'com.promo': _daysAgo(1)},
      );
      final rows = await d.getAllHistory();
      expect(_ids(rows, 'com.promo'), {'a0', 'keep1'});
      expect(_ids(rows, 'com.other'), {'a0', 'keep2'});
    }, skip: sqliteSkip);

    test('legacy row without archivedAt uses the posting time', () async {
      final d = await open();
      await d.insertHistory(
        db.NotificationHistoryCompanion.insert(
          id: 'legacy',
          packageName: 'com.bank',
          appName: 'x',
          title: 't',
          body: 'b',
          timestamp: _daysAgo(200),
        ),
      );
      await d.pruneHistory(overrideCutoffs: {'com.bank': _daysAgo(90)});
      expect(
        _ids(await d.getAllHistory(), 'com.bank').contains('legacy'),
        isFalse,
      );
    }, skip: sqliteSkip);
  });

  group('provider', () {
    Future<Harness> harness({int? days, Map<String, int>? overrides}) async {
      await _setPrefs(days: days, overrides: overrides);
      final h = Harness();
      addTearDown(h.provider.dispose);
      await _seed(h.store.insertHistory);
      return h;
    }

    Set<String> left(MemStore s, String pkg) => {
      for (final e in s.history.values)
        if (e.packageName.value == pkg) e.id.value,
    };

    test('override lookup: empty by default, persisted after set', () async {
      final h = await harness();
      expect(await h.provider.getHistoryRetentionOverrides(), isEmpty);
      await h.provider.setHistoryRetention('com.bank', 90);
      await h.provider.setHistoryRetention('com.promo', 1);
      await h.provider.setHistoryRetention('com.free', 0);
      expect(await h.provider.getHistoryRetentionOverrides(), {
        'com.bank': 90,
        'com.promo': 1,
        'com.free': 0,
      });
      // A second provider reads the same stored value.
      final h2 = Harness();
      addTearDown(h2.provider.dispose);
      expect(await h2.provider.getHistoryRetentionOverrides(), {
        'com.bank': 90,
        'com.promo': 1,
        'com.free': 0,
      });
    });

    test('banking 90 days, promos 1 day, others global 7 days', () async {
      final h = await harness(
        days: 7,
        overrides: {'com.bank': 90, 'com.promo': 1},
      );
      await h.provider.loadHistory();
      expect(left(h.store, 'com.bank'), {'a0', 'a5', 'a40'});
      expect(left(h.store, 'com.promo'), {'a0'});
      expect(left(h.store, 'com.other'), {'a0', 'a5'});
      expect(h.provider.notificationHistory.map((n) => n.packageName).toSet(), {
        'com.bank',
        'com.promo',
        'com.other',
      });
    });

    test('0 override keeps an app forever while global prunes', () async {
      final h = await harness(days: 1, overrides: {'com.bank': 0});
      await h.provider.loadHistory();
      expect(left(h.store, 'com.bank'), hasLength(4));
      expect(left(h.store, 'com.other'), {'a0'});
    });

    test(
      'global forever with a shorter override prunes only that app',
      () async {
        final h = await harness(days: 0, overrides: {'com.promo': 7});
        await h.provider.loadHistory();
        expect(left(h.store, 'com.promo'), {'a0', 'a5'});
        expect(left(h.store, 'com.bank'), hasLength(4));
        expect(h.store.lastDefaultCutoff, isNull);
      },
    );

    test('global forever and no override: no prune call at all', () async {
      final h = await harness(days: 0);
      await h.provider.loadHistory();
      expect(h.store.log, isNot(contains('prune')));
      expect(h.store.history, hasLength(12));
    });

    test('saved rows are kept by the provider pass', () async {
      final h = await harness(days: 1, overrides: {'com.promo': 1});
      await h.store.insertHistory(
        _hist('com.promo', 'saved', 300, saved: true),
      );
      await h.provider.loadHistory();
      expect(left(h.store, 'com.promo'), {'a0', 'saved'});
    });

    test('removing an override returns the app to the default', () async {
      final h = await harness(days: 7, overrides: {'com.bank': 90});
      await h.provider.setHistoryRetention('com.bank', null);
      expect(await h.provider.getHistoryRetentionOverrides(), isEmpty);
      await h.provider.loadHistory();
      expect(left(h.store, 'com.bank'), {'a0', 'a5'});
    });

    test('setting a shorter value deletes nothing until cleanup', () async {
      final h = await harness(days: 0, overrides: {'com.bank': 90});
      await h.provider.setHistoryRetention('com.bank', 1);
      expect(h.store.history, hasLength(12));
      expect(h.store.log, isNot(contains('prune')));
      await h.provider.loadHistory();
      expect(left(h.store, 'com.bank'), {'a0'});
    });

    test('lengthening an override stops later pruning of that app', () async {
      final h = await harness(days: 7, overrides: {'com.bank': 1});
      await h.provider.setHistoryRetention('com.bank', 0);
      await h.provider.loadHistory();
      expect(left(h.store, 'com.bank'), hasLength(4));
    });

    test(
      'unreadable stored overrides: no pruning, value not overwritten',
      () async {
        SharedPreferences.setMockInitialValues({
          'historyDays': 1,
          historyRetentionOverridesKey: '{broken',
        });
        final h = Harness();
        addTearDown(h.provider.dispose);
        await _seed(h.store.insertHistory);
        await h.provider.loadHistory();
        expect(h.store.history, hasLength(12));
        expect(h.store.log, isNot(contains('prune')));
        await expectLater(
          h.provider.setHistoryRetention('com.bank', 7),
          throwsStateError,
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(historyRetentionOverridesKey), '{broken');
      },
    );

    test('blank package names are rejected and nothing is written', () async {
      final h = await harness(overrides: {'com.bank': 90});
      for (final bad in ['', ' ', '\t\n']) {
        expect(
          () => h.provider.setHistoryRetention(bad, 7),
          throwsArgumentError,
          reason: '"$bad"',
        );
      }
      expect(await h.provider.getHistoryRetentionOverrides(), {'com.bank': 90});
    });

    test(
      'a bad stored entry keeps that app forever, others still prune',
      () async {
        await _setPrefs(
          days: 1,
          rawOverrides: '{"com.bank":"oops","com.promo":-5,"":3}',
        );
        final h = Harness();
        addTearDown(h.provider.dispose);
        await _seed(h.store.insertHistory);
        expect(await h.provider.retentionSettingsUnreadable(), isFalse);
        await h.provider.loadHistory();
        expect(left(h.store, 'com.bank'), hasLength(4));
        expect(left(h.store, 'com.promo'), hasLength(4));
        expect(left(h.store, 'com.other'), {'a0'});
        // A write keeps the tolerant reading of the other entries.
        await h.provider.setHistoryRetention('com.other', 30);
        expect(await h.provider.getHistoryRetentionOverrides(), {
          'com.bank': 0,
          'com.promo': 0,
          'com.other': 30,
        });
      },
    );

    test(
      'unreadable: reported, never overwritten, reset resumes cleanup',
      () async {
        SharedPreferences.setMockInitialValues({
          'historyDays': 1,
          historyRetentionOverridesKey: '{broken',
        });
        final h = Harness();
        addTearDown(h.provider.dispose);
        await _seed(h.store.insertHistory);
        expect(await h.provider.retentionSettingsUnreadable(), isTrue);
        await h.provider.loadHistory();
        expect(h.store.history, hasLength(12));
        // Writes, even removals, are refused and leave the value as it was.
        await expectLater(
          h.provider.setHistoryRetention('com.bank', 7),
          throwsStateError,
        );
        await expectLater(
          h.provider.setHistoryRetention('com.bank', null),
          throwsStateError,
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(historyRetentionOverridesKey), '{broken');
        expect(await h.provider.retentionSettingsUnreadable(), isTrue);

        await h.provider.resetHistoryRetentionOverrides();
        expect(prefs.containsKey(historyRetentionOverridesKey), isFalse);
        expect(await h.provider.retentionSettingsUnreadable(), isFalse);
        expect(await h.provider.getHistoryRetentionOverrides(), isEmpty);
        // Cleanup ran with the default (1 day).
        expect(h.store.log, contains('prune'));
        expect(left(h.store, 'com.bank'), {'a0'});
        expect(left(h.store, 'com.other'), {'a0'});
        // And choices can be saved again.
        await h.provider.setHistoryRetention('com.bank', 0);
        expect(await h.provider.getHistoryRetentionOverrides(), {
          'com.bank': 0,
        });
      },
    );

    test('reset clears the cached overrides of a readable value too', () async {
      final h = await harness(days: 1, overrides: {'com.bank': 0});
      await h.provider.loadHistory();
      expect(left(h.store, 'com.bank'), hasLength(4));
      await h.provider.resetHistoryRetentionOverrides();
      expect(left(h.store, 'com.bank'), {'a0'});
    });

    test('negative days are rejected', () async {
      final h = await harness();
      expect(
        () => h.provider.setHistoryRetention('com.bank', -1),
        throwsArgumentError,
      );
    });

    test('quick successive changes keep every app', () async {
      final h = await harness();
      await Future.wait([
        h.provider.setHistoryRetention('com.a', 1),
        h.provider.setHistoryRetention('com.b', 7),
        h.provider.setHistoryRetention('com.c', 30),
      ]);
      expect(await h.provider.getHistoryRetentionOverrides(), {
        'com.a': 1,
        'com.b': 7,
        'com.c': 30,
      });
    });

    test('end to end on real SQLite, saved rows kept', () async {
      await _setPrefs(days: 7, overrides: {'com.bank': 90, 'com.promo': 1});
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      await _seed(d.insertHistory);
      await d.insertHistory(_hist('com.promo', 'saved', 300, saved: true));
      final h = Harness();
      addTearDown(h.provider.dispose);
      final provider = NotificationProvider(
        notificationService: h.service,
        iconCacheService: h.icons,
        store: DriftNotificationStore(d),
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
      );
      addTearDown(provider.dispose);
      await provider.loadHistory();
      final rows = await d.getAllHistory();
      expect(_ids(rows, 'com.bank'), {'a0', 'a5', 'a40'});
      expect(_ids(rows, 'com.promo'), {'a0', 'saved'});
      expect(_ids(rows, 'com.other'), {'a0', 'a5'});
    }, skip: sqliteSkip);
  });

  group('AppManagementScreen keep history', () {
    final apps = [
      AppInfo.create({
        'name': 'Bank',
        'package_name': 'com.bank',
        'is_system_app': false,
        'is_launchable_app': true,
      }),
      AppInfo.create({
        'name': 'Promo',
        'package_name': 'com.promo',
        'is_system_app': false,
        'is_launchable_app': true,
      }),
    ];

    Future<List<AppInfo>> loader({
      required bool excludeNonLaunchableApps,
      List<String>? packageNames,
    }) async => apps;

    Future<NotificationProvider> pump(
      WidgetTester tester, {
      int? days,
      Map<String, int>? overrides,
      String? rawOverrides,
      Harness? harness,
    }) async {
      await _setPrefs(
        days: days,
        overrides: overrides,
        rawOverrides: rawOverrides,
      );
      final h = harness ?? Harness();
      final provider = h.provider;
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: MaterialApp(
            home: AppManagementScreen(
              appsLoader: loader,
              iconLoader: (_) async => null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return provider;
    }

    testWidgets('shows the override in the list only when set', (tester) async {
      await pump(tester, overrides: {'com.bank': 90});
      expect(find.text('Keep history: 90 days'), findsOneWidget);
      expect(find.byKey(const Key('retention_com.bank')), findsOneWidget);
      expect(find.byKey(const Key('retention_com.promo')), findsNothing);
    });

    testWidgets('choosing a longer period saves it with no confirmation', (
      tester,
    ) async {
      final provider = await pump(tester, days: 7);
      await tester.tap(find.text('Bank'));
      await tester.pumpAndSettle();
      expect(find.text('Same as all apps: 7 days'), findsOneWidget);
      await tester.tap(find.byKey(const Key('retention_option_90')));
      await tester.pumpAndSettle();
      expect(find.text('Keep less history?'), findsNothing);
      expect(find.text('Keep history: 90 days'), findsOneWidget);
      expect(await provider.getHistoryRetentionOverrides(), {'com.bank': 90});
    });

    testWidgets('shortening asks first; cancel changes nothing', (
      tester,
    ) async {
      final provider = await pump(tester, days: 7, overrides: {'com.bank': 90});
      await tester.tap(find.text('Bank'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('retention_option_1')));
      await tester.pumpAndSettle();
      expect(find.text('Keep less history?'), findsOneWidget);
      expect(find.textContaining('older than 1 day'), findsOneWidget);
      expect(find.textContaining('next cleanup'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await provider.getHistoryRetentionOverrides(), {'com.bank': 90});
      expect(find.text('Keep history: 90 days'), findsOneWidget);
    });

    testWidgets('confirming shortening saves it, still deletes nothing', (
      tester,
    ) async {
      final h = Harness();
      await _setPrefs(days: 7, overrides: {'com.bank': 90});
      await tester.runAsync(() => _seed(h.store.insertHistory));
      addTearDown(h.provider.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: h.provider,
          child: MaterialApp(
            home: AppManagementScreen(
              appsLoader: loader,
              iconLoader: (_) async => null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bank'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('retention_option_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('retention_confirm')));
      await tester.pumpAndSettle();
      expect(await h.provider.getHistoryRetentionOverrides(), {'com.bank': 1});
      expect(find.text('Keep history: 1 day'), findsOneWidget);
      expect(h.store.history, hasLength(12));
    });

    testWidgets('Default removes the override; going to Default shorter asks', (
      tester,
    ) async {
      final provider = await pump(tester, days: 7, overrides: {'com.bank': 90});
      await tester.tap(find.text('Bank'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('retention_option_default')));
      await tester.pumpAndSettle();
      // 90 -> default 7 days is shorter.
      expect(find.textContaining('older than 7 days'), findsOneWidget);
      await tester.tap(find.byKey(const Key('retention_confirm')));
      await tester.pumpAndSettle();
      expect(await provider.getHistoryRetentionOverrides(), isEmpty);
      expect(find.textContaining('Keep history:'), findsNothing);
    });

    testWidgets('Forever is stored as 0 and needs no confirmation', (
      tester,
    ) async {
      final provider = await pump(tester, days: 7);
      await tester.tap(find.text('Promo'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('retention_option_0')));
      await tester.pumpAndSettle();
      expect(find.text('Keep history: Forever'), findsOneWidget);
      expect(await provider.getHistoryRetentionOverrides(), {'com.promo': 0});
    });

    testWidgets('no banner when the settings are readable', (tester) async {
      await pump(tester, overrides: {'com.bank': 90});
      expect(
        find.byKey(const Key('retention_unreadable_banner')),
        findsNothing,
      );
    });

    testWidgets('unreadable: banner, cancel keeps it, reset clears it', (
      tester,
    ) async {
      final h = Harness();
      await tester.runAsync(() => _seed(h.store.insertHistory));
      final provider = await pump(
        tester,
        days: 1,
        rawOverrides: '{broken',
        harness: h,
      );
      expect(
        find.text(
          'Per-app history settings could not be read. '
          'Cleanup is paused until they are reset.',
        ),
        findsOneWidget,
      );
      expect(h.store.history, hasLength(12));
      // The app has loaded history once at start, which reads the setting.
      await tester.runAsync(provider.loadHistory);
      expect(h.store.history, hasLength(12));

      await tester.tap(find.byKey(const Key('retention_reset')));
      await tester.pumpAndSettle();
      expect(find.text('Reset per-app history settings?'), findsOneWidget);
      expect(find.textContaining('will be cleared'), findsOneWidget);
      expect(find.textContaining('default retention (1 day)'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('retention_unreadable_banner')),
        findsOneWidget,
      );
      expect(h.store.history, hasLength(12));

      await tester.tap(find.byKey(const Key('retention_reset')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('retention_reset_confirm')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('retention_unreadable_banner')),
        findsNothing,
      );
      expect(await provider.retentionSettingsUnreadable(), isFalse);
      // Cleanup resumed with the default.
      expect(h.store.history.length, lessThan(12));
    });

    testWidgets('dismissing the dialog changes nothing', (tester) async {
      final provider = await pump(tester, days: 7);
      await tester.tap(find.text('Bank'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(await provider.getHistoryRetentionOverrides(), isEmpty);
    });
  });
}

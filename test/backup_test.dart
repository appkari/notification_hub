import 'dart:convert' show jsonDecode, jsonEncode, utf8;
import 'dart:typed_data' show Uint8List;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/theme_provider.dart';
import 'package:notihub/screens/settings_screen.dart';
import 'package:notihub/services/backup_service.dart';
import 'package:notihub/services/export_service.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/services/rule_engine.dart';
import 'package:notihub/services/rule_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notihub/utils/history_retention.dart'
    show encodeRetentionOverrides, historyRetentionOverridesKey;

import 'data_layer_test.dart'
    show FakeIcons, FakeService, Harness, MemStore, sqliteSkip;
import 'notification_provider_test.dart' show FakeNotificationProvider;

AppNotification _n(
  String id, {
  String pkg = 'com.a',
  String title = 't',
  String body = 'b',
  bool saved = false,
  int ms = 1000000,
  String? icon,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: 'App $pkg',
  title: title,
  body: body,
  timestamp: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
  saved: saved,
  iconData: icon,
);

StoredRule _r(String id, String word, {bool enabled = true}) => StoredRule(
  id: id,
  rule:
      Rule.tryParse({
        'name': word,
        'action': 'ignore',
        'anyWords': [word],
      })!,
  enabled: enabled,
);

Uint8List _bytes(Object? json) =>
    Uint8List.fromList(utf8.encode(jsonEncode(json)));

Map<String, Object?> _item(Map<String, Object?> over) => {
  'package': 'com.a',
  'appName': 'A',
  'id': '1',
  'title': 't',
  'body': 'b',
  'timestamp': '2026-01-01T00:00:00.000Z',
  'saved': false,
  ...over,
};

/// The timestamp [_n] uses by default, as a backup file spells it.
final _sameTime =
    DateTime.fromMillisecondsSinceEpoch(1000000, isUtc: true).toIso8601String();

Map<String, Object?> _file(List<Object?> items, {List<Object?>? rules}) => {
  'app': 'notification_hub',
  'format': 1,
  'notifications': items,
  if (rules != null) 'rules': rules,
};

/// Records what the stored retention settings held when rows were inserted and
/// which cutoffs each cleanup used.
class _SpyStore extends MemStore {
  final prefsAtInsert = <String?>[];
  final pruneOverrides = <Map<String, DateTime?>>[];

  @override
  Future<void> insertHistory(db.NotificationHistoryCompanion entry) async {
    final prefs = await SharedPreferences.getInstance();
    prefsAtInsert.add(prefs.getString(historyRetentionOverridesKey));
    await super.insertHistory(entry);
  }

  @override
  Future<void> pruneHistory({
    DateTime? defaultCutoff,
    Map<String, DateTime?> overrideCutoffs = const {},
  }) {
    pruneOverrides.add(Map.of(overrideCutoffs));
    return super.pruneHistory(
      defaultCutoff: defaultCutoff,
      overrideCutoffs: overrideCutoffs,
    );
  }
}

class _Importer implements ImportDelegate {
  PickedBackupFile? file;
  Object? error;
  int calls = 0;
  @override
  Future<PickedBackupFile?> pickFile() async {
    calls++;
    if (error != null) throw error!;
    return file;
  }
}

class _Share implements ExportDelegate {
  final files = <(String, String, String)>[];
  @override
  Future<void> shareFile(
    List<int> bytes, {
    required String fileName,
    required String mimeType,
  }) async => files.add((fileName, mimeType, utf8.decode(bytes)));
}

class _SettingsProvider extends FakeNotificationProvider {
  _SettingsProvider() : super(isListening: true);
  final imported = <BackupContents>[];
  Object? importError;
  List<StoredRule> ruleList = [_r('a', 'promo')];

  @override
  List<StoredRule> get rules => ruleList;
  @override
  List<AppNotification> get exportableNotifications => [_n('1', title: 'otp')];
  @override
  Future<void> loadHistory() async {}

  @override
  Future<BackupImportResult> importBackup(BackupContents contents) async {
    if (importError != null) throw importError!;
    imported.add(contents);
    return BackupImportResult(
      imported: contents.notifications.length,
      skipped: 0,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NotificationProvider.loadRetryDelay = Duration.zero;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  BackupContents parseNoKey() =>
      BackupService.parse(_bytes(_file([_item({})])));

  group('BackupService.parse', () {
    test('round trip of build keeps notifications and rules', () {
      final text = BackupService.build(
        notifications: [
          _n('1', title: 'Héllo 日本', saved: true, icon: 'SECRETICON'),
          _n('2', pkg: 'com.b', ms: 5),
        ],
        rules: [_r('x', 'promo', enabled: false)],
        now: DateTime.utc(2026, 5, 1),
      );
      expect(text, isNot(contains('SECRETICON')));
      final m = jsonDecode(text) as Map<String, dynamic>;
      expect(m['app'], 'notification_hub');
      expect(m['format'], 1);
      final c = BackupService.parse(Uint8List.fromList(utf8.encode(text)));
      expect(c.notifications, hasLength(2));
      expect(c.notifications.first.title, 'Héllo 日本');
      expect(c.notifications.first.saved, isTrue);
      expect(c.notifications.first.iconData, isNull);
      expect(c.notifications.last.timestamp.millisecondsSinceEpoch, 5);
      expect(c.rules.single.enabled, isFalse);
      expect(c.skippedNotifications + c.skippedRules, 0);
    });

    group('retention', () {
      BackupContents parseMap(Map<String, Object?> extra) =>
          BackupService.parse(
            _bytes({
              ..._file([_item({})]),
              ...extra,
            }),
          );

      test('round trip with per-app settings', () {
        final text = BackupService.build(
          notifications: [_n('1')],
          rules: const [],
          retention: {'com.bank': 0, 'com.promo': 1},
        );
        final m = jsonDecode(text) as Map<String, dynamic>;
        expect(m['format'], 1);
        expect(m['retention'], {'com.bank': 0, 'com.promo': 1});
        final c = BackupService.parse(Uint8List.fromList(utf8.encode(text)));
        expect(c.retention, {'com.bank': 0, 'com.promo': 1});
        expect(c.notifications, hasLength(1));
      });

      test('no settings: the key is left out; old files and lists work', () {
        final text = BackupService.build(notifications: [_n('1')], rules: []);
        expect(jsonDecode(text), isNot(contains('retention')));
        expect(
          BackupService.parse(Uint8List.fromList(utf8.encode(text))).retention,
          isEmpty,
        );
        expect(parseNoKey().retention, isEmpty);
        expect(BackupService.parse(_bytes([_item({})])).retention, isEmpty);
      });

      test('malformed values and keys are cleaned one by one', () {
        final c = parseMap({
          'retention': {
            'com.ok': 30,
            'com.neg': -3,
            'com.str': '7',
            'com.null': null,
            'com.bool': false,
            'com.frac': 7.5,
            'com.whole': 7.0,
            '': 5,
            '   ': 5,
            'x' * 256: 5,
          },
        });
        expect(c.retention, {
          'com.ok': 30,
          'com.neg': 0,
          'com.str': 0,
          'com.null': 0,
          'com.bool': 0,
          'com.frac': 0,
          'com.whole': 7,
        });
        expect(c.notifications, hasLength(1));
      });

      test('a retention value that is not an object is ignored', () {
        for (final bad in [
          [1, 2],
          'com.a',
          7,
          null,
        ]) {
          final c = parseMap({'retention': bad});
          expect(c.retention, isEmpty, reason: '$bad');
          expect(c.notifications, hasLength(1));
        }
      });

      test('at most ${BackupService.maxRetentionInFile} entries are kept', () {
        final c = parseMap({
          'retention': {for (var i = 0; i < 1500; i++) 'com.app$i': 7},
        });
        expect(c.retention, hasLength(1000));
        expect(c.retention.containsKey('com.app0'), isTrue);
        expect(c.retention.containsKey('com.app999'), isTrue);
        expect(c.retention.containsKey('com.app1000'), isFalse);
      });
    });

    test('accepts the Export history JSON as is', () {
      final text = ExportService.toJson([
        _n('1', saved: true, ms: 1000),
        _n('2', pkg: 'com.b'),
      ]);
      final c = BackupService.parse(Uint8List.fromList(utf8.encode(text)));
      expect(c.notifications, hasLength(2));
      expect(c.notifications.first.saved, isTrue);
      expect(c.notifications.first.timestamp.isUtc, isTrue);
      expect(c.rules, isEmpty);
    });

    test('BOM and integer ids are accepted', () {
      final text =
          '\uFEFF${jsonEncode(_file([
            _item({'id': 42}),
          ]))}';
      final c = BackupService.parse(Uint8List.fromList(utf8.encode(text)));
      expect(c.notifications.single.id, '42');
    });

    test('icons in the file are ignored', () {
      final c = BackupService.parse(
        _bytes(
          _file([
            _item({'iconData': 'AAAA' * 1000}),
          ]),
        ),
      );
      expect(c.notifications.single.iconData, isNull);
    });

    test('hostile input is rejected with a message, never a crash', () {
      final bad = <Uint8List>[
        Uint8List(0),
        Uint8List.fromList([0xff, 0xfe, 0x00, 0x80]),
        Uint8List.fromList(utf8.encode('not json')),
        Uint8List.fromList(utf8.encode('{"app":')),
        _bytes('a string'),
        _bytes(42),
        _bytes(null),
        _bytes({'app': 'other', 'format': 1}),
        _bytes({'format': 1, 'notifications': []}),
        _bytes({'app': 'notification_hub'}),
        _bytes({'app': 'notification_hub', 'format': '1'}),
        _bytes({'app': 'notification_hub', 'format': 0}),
        _bytes({'app': 'notification_hub', 'format': 1.5}),
        _bytes({'app': 'notification_hub', 'format': 1, 'notifications': {}}),
        _bytes({'app': 'notification_hub', 'format': 1, 'rules': 'x'}),
        Uint8List.fromList(utf8.encode('[' * 200000)),
      ];
      for (final b in bad) {
        expect(
          () => BackupService.parse(b),
          throwsA(isA<BackupFormatException>()),
          reason: '${b.length} bytes',
        );
      }
    });

    test('a newer format is refused with an update message', () {
      expect(
        () => BackupService.parse(_bytes({..._file([]), 'format': 2})),
        throwsA(
          isA<BackupFormatException>().having(
            (e) => e.message,
            'message',
            contains('newer version'),
          ),
        ),
      );
    });

    test('too large file and too many items are refused', () {
      expect(
        () => BackupService.parse(Uint8List(BackupService.maxFileBytes + 1)),
        throwsA(isA<BackupFormatException>()),
      );
      expect(
        () => BackupService.parse(
          _bytes(_file(List.filled(BackupService.maxNotifications + 1, null))),
        ),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('readCapped stops at the cap', () async {
      Stream<List<int>> chunks(int n) async* {
        for (var i = 0; i < n; i++) {
          yield Uint8List(1024 * 1024);
        }
      }

      expect(
        (await BackupService.readCapped(chunks(2))).length,
        2 * 1024 * 1024,
      );
      await expectLater(
        BackupService.readCapped(chunks(26)),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('malformed items are skipped and counted, valid ones kept', () {
      final now = DateTime.utc(2026, 6, 1);
      final c = BackupService.parse(
        _bytes(
          _file([
            _item({'id': 'ok'}),
            'string',
            null,
            42,
            [1],
            _item({'package': null}),
            _item({'package': ''}),
            _item({'package': 5}),
            _item({'id': null}),
            _item({'id': ''}),
            _item({'id': 1.5}),
            _item({'id': List.filled(1, 'x')}),
            _item({'title': 5}),
            _item({
              'body': {'a': 1},
            }),
            _item({'title': 'x' * (BackupService.maxTitleLength + 1)}),
            _item({'body': 'x' * (BackupService.maxBodyLength + 1)}),
            _item({'package': 'x' * 300}),
            _item({'timestamp': null}),
            _item({'timestamp': 12345}),
            _item({'timestamp': 'yesterday'}),
            _item({'timestamp': '1960-01-01T00:00:00Z'}),
            _item({'timestamp': '2099-01-01T00:00:00Z'}),
            _item({'saved': 'yes'}),
            _item({'saved': 1}),
            _item({'channelId': 5}),
            _item({'channelName': []}),
          ]),
        ),
        now: now,
      );
      expect(c.notifications.map((n) => n.id), ['ok']);
      expect(c.skippedNotifications, 25);
    });

    test('missing optional fields get defaults', () {
      final c = BackupService.parse(
        _bytes(
          _file([
            {
              'package': 'com.z',
              'id': '9',
              'timestamp': '2026-01-01T00:00:00Z',
            },
          ]),
        ),
      );
      final n = c.notifications.single;
      expect(n.title, '');
      expect(n.appName, 'com.z');
      expect(n.saved, isFalse);
      expect(n.channelId, isNull);
    });

    test('repeats inside the file are counted, first one wins', () {
      final c = BackupService.parse(
        _bytes(
          _file([
            _item({'title': 'first'}),
            _item({'title': 'first', 'saved': true}),
            _item({'package': 'com.b'}),
          ]),
        ),
      );
      expect(c.notifications.map((n) => n.title), ['first', 't']);
      expect(c.duplicatesInFile, 1);
    });

    test('same app and id with other content inside the file is kept', () {
      final c = BackupService.parse(
        _bytes(
          _file([
            _item({'title': 'first'}),
            _item({'title': 'second'}),
          ]),
        ),
      );
      expect(c.notifications.map((n) => n.title), ['first', 'second']);
      expect(c.duplicatesInFile, 0);
    });

    test('invalid rules are skipped and counted', () {
      final good = _r('g', 'promo').toJson();
      final c = BackupService.parse(
        _bytes(
          _file(
            [],
            rules: [
              good,
              'x',
              {'id': 'a'},
              {
                'id': 'b',
                'rule': {'name': 'n', 'action': 'ignore'},
              },
              {
                'id': 'c',
                'rule': {
                  'name': 'n',
                  'action': 'explode',
                  'anyWords': ['a'],
                },
              },
              {
                'id': 'd',
                'rule': {
                  'name': 'n',
                  'action': 'snooze',
                  'snoozeMinutes': 999999,
                  'anyWords': ['a'],
                },
              },
              {'id': 5, 'rule': good['rule']},
            ],
          ),
        ),
      );
      expect(c.rules, hasLength(1));
      expect(c.skippedRules, 6);
    });
  });

  group('summary text', () {
    test('plain', () {
      expect(
        const BackupImportResult(imported: 3).summary,
        'Imported 3, skipped 0',
      );
    });
    test('with skips, rules and bookmarks', () {
      expect(
        const BackupImportResult(
          imported: 2,
          alreadyPresent: 1,
          skipped: 2,
          rulesImported: 1,
          bookmarksRestored: 1,
        ).summary,
        'Imported 2 and 1 rule, skipped 3 (1 already here, 2 invalid). '
        '1 bookmark restored',
      );
    });
  });

  group('summary text, per-app settings', () {
    test('restored count', () {
      expect(
        const BackupImportResult(imported: 1, retentionApplied: 1).summary,
        'Imported 1, skipped 0. 1 per-app history setting restored',
      );
      expect(
        const BackupImportResult(imported: 1, retentionApplied: 3).summary,
        'Imported 1, skipped 0. 3 per-app history settings restored',
      );
    });
    test('unreadable local settings are reported', () {
      expect(
        const BackupImportResult(
          imported: 1,
          retentionUnreadable: true,
        ).summary,
        'Imported 1, skipped 0. Per-app history settings were not restored: '
        'the ones on this phone could not be read',
      );
    });
  });

  group('provider import of per-app settings', () {
    Future<(NotificationProvider, _SpyStore)> spyProvider() async {
      final store = _SpyStore();
      final p = NotificationProvider(
        notificationService: FakeService(),
        iconCacheService: FakeIcons(),
        store: store,
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
      );
      addTearDown(p.dispose);
      return (p, store);
    }

    Future<Map<String, int>> stored() async =>
        jsonDecode(
          (await SharedPreferences.getInstance()).getString(
                historyRetentionOverridesKey,
              ) ??
              '{}',
        ).cast<String, int>();

    test('round trip: a new phone gets the same settings', () async {
      final a = Harness();
      addTearDown(a.provider.dispose);
      await a.provider.setHistoryRetention('com.bank', 0);
      await a.provider.setHistoryRetention('com.promo', 30);
      final text = BackupService.build(
        notifications: [_n('1', pkg: 'com.bank')],
        rules: const [],
        retention: await a.provider.getHistoryRetentionOverrides(),
      );
      SharedPreferences.setMockInitialValues({});
      final b = Harness();
      addTearDown(b.provider.dispose);
      final r = await b.provider.importBackup(
        BackupService.parse(Uint8List.fromList(utf8.encode(text))),
      );
      expect(r.retentionApplied, 2);
      expect(r.retentionUnreadable, isFalse);
      expect(r.summary, contains('2 per-app history settings restored'));
      expect(await b.provider.getHistoryRetentionOverrides(), {
        'com.bank': 0,
        'com.promo': 30,
      });
    });

    test('a file without settings leaves the stored ones alone', () async {
      SharedPreferences.setMockInitialValues({
        historyRetentionOverridesKey: encodeRetentionOverrides({'com.a': 30}),
      });
      final h = Harness();
      addTearDown(h.provider.dispose);
      final r = await h.provider.importBackup(parseNoKey());
      expect(r.retentionApplied, 0);
      expect(r.summary, isNot(contains('per-app')));
      expect(await stored(), {'com.a': 30});
    });

    test('the local choice wins; only new apps are added', () async {
      SharedPreferences.setMockInitialValues({
        historyRetentionOverridesKey: encodeRetentionOverrides({
          'com.bank': 7,
          'com.zero': 0,
        }),
      });
      final h = Harness();
      addTearDown(h.provider.dispose);
      final r = await h.provider.importBackup(
        BackupService.parse(
          _bytes({
            ..._file([_item({})]),
            'retention': {'com.bank': 0, 'com.zero': 90, 'com.new': 30},
          }),
        ),
      );
      expect(r.retentionApplied, 1);
      expect(await stored(), {'com.bank': 7, 'com.zero': 0, 'com.new': 30});
      expect(await h.provider.getHistoryRetentionOverrides(), {
        'com.bank': 7,
        'com.zero': 0,
        'com.new': 30,
      });
    });

    test('a setting shorter than the default is ignored', () async {
      SharedPreferences.setMockInitialValues({'historyDays': 30});
      final h = Harness();
      addTearDown(h.provider.dispose);
      final r = await h.provider.importBackup(
        BackupService.parse(
          _bytes({
            ..._file([_item({})]),
            'retention': {
              'com.short': 7,
              'com.same': 30,
              'com.longer': 90,
              'com.forever': 0,
            },
          }),
        ),
      );
      expect(r.retentionApplied, 3);
      expect(await stored(), {
        'com.same': 30,
        'com.longer': 90,
        'com.forever': 0,
      });
    });

    test('when the default is forever only forever is applied', () async {
      SharedPreferences.setMockInitialValues({'historyDays': 0});
      final h = Harness();
      addTearDown(h.provider.dispose);
      final r = await h.provider.importBackup(
        BackupService.parse(
          _bytes({
            ..._file([_item({})]),
            'retention': {'com.a': 365, 'com.b': 0},
          }),
        ),
      );
      expect(r.retentionApplied, 1);
      expect(await stored(), {'com.b': 0});
    });

    test('unreadable local settings are not overwritten', () async {
      SharedPreferences.setMockInitialValues({
        historyRetentionOverridesKey: '{broken',
      });
      final h = Harness();
      addTearDown(h.provider.dispose);
      final r = await h.provider.importBackup(
        BackupService.parse(
          _bytes({
            ..._file([_item({})]),
            'retention': {'com.bank': 0},
          }),
        ),
      );
      expect(r.retentionApplied, 0);
      expect(r.retentionUnreadable, isTrue);
      expect(r.summary, contains('could not be read'));
      expect(r.imported, 1);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(historyRetentionOverridesKey), '{broken');
    });

    test('settings are stored before rows are inserted and cleaned', () async {
      SharedPreferences.setMockInitialValues({'historyDays': 7});
      final (p, store) = await spyProvider();
      final r = await p.importBackup(
        BackupService.parse(
          _bytes({
            ..._file([
              // Months old: the default retention would remove it.
              _item({'package': 'com.bank', 'id': '1'}),
              _item({'package': 'com.other', 'id': '2'}),
            ]),
            'retention': {'com.bank': 0},
          }),
        ),
      );
      expect(r.imported, 2);
      expect(store.prefsAtInsert, hasLength(2));
      for (final seen in store.prefsAtInsert) {
        expect(seen, contains('com.bank'));
      }
      // The cleanup that follows the import already knows the app is forever.
      expect(store.pruneOverrides, isNotEmpty);
      for (final o in store.pruneOverrides) {
        expect(o.containsKey('com.bank'), isTrue);
        expect(o['com.bank'], isNull);
      }
      expect(
        store.history.values.map((e) => e.packageName.value),
        contains('com.bank'),
      );
    });

    test(
      'settings only in the file still count as something to import',
      () async {
        final h = Harness();
        addTearDown(h.provider.dispose);
        final r = await h.provider.importBackup(
          BackupService.parse(
            _bytes({
              ..._file([]),
              'retention': {'com.bank': 0},
            }),
          ),
        );
        expect(r.imported, 0);
        expect(r.retentionApplied, 1);
      },
    );
  });

  group('provider import', () {
    Future<(NotificationProvider, db.AppDatabase)> realProvider() async {
      final d = db.AppDatabase(executor: NativeDatabase.memory());
      addTearDown(d.close);
      final p = NotificationProvider(
        notificationService: FakeService(),
        iconCacheService: FakeIcons(),
        store: DriftNotificationStore(d),
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
      );
      addTearDown(p.dispose);
      return (p, d);
    }

    test(
      'two messages with one id round trip and import stays idempotent',
      () async {
        final (a, _) = await realProvider();
        await a.debugIngest(_n('7', title: 'first', ms: 1000000));
        await a.removeNotification('7', packageName: 'com.a');
        await a.debugIngest(_n('7', title: 'second', ms: 2000000, saved: true));
        await a.removeNotification('7', packageName: 'com.a');
        await a.debugIngest(_n('7', title: 'third', ms: 3000000));
        await a.loadNotifications();
        await a.loadHistory();
        expect(a.exportableNotifications.map((n) => n.title), [
          'third',
          'second',
          'first',
        ]);
        final text = BackupService.build(
          notifications: a.exportableNotifications,
          rules: a.rules,
        );

        SharedPreferences.setMockInitialValues({});
        final (b, bd) = await realProvider();
        final file = BackupService.parse(Uint8List.fromList(utf8.encode(text)));
        final first = await b.importBackup(file);
        expect(first.imported, 3, reason: first.summary);
        final hist = await bd.getAllHistory();
        expect(hist.map((h) => h.id), everyElement('7'));
        expect(
          hist.map((h) => h.title),
          unorderedEquals(['first', 'second', 'third']),
        );
        expect(hist.where((h) => h.saved).map((h) => h.title), ['second']);

        final again = await b.importBackup(file);
        expect(again.imported, 0, reason: again.summary);
        expect(again.alreadyPresent, 3);
        expect(await bd.getAllHistory(), hasLength(3));
      },
      skip: sqliteSkip,
    );

    test('a bookmark in the file lands on the matching message only', () async {
      final (p, d) = await realProvider();
      await d.insertHistory(
        db.NotificationHistoryCompanion.insert(
          id: '7',
          packageName: 'com.a',
          appName: 'a',
          title: 'one',
          body: 'b',
          timestamp: DateTime.fromMillisecondsSinceEpoch(1000000, isUtc: true),
          archivedAt: Value(DateTime.now()),
        ),
      );
      await d.insertHistory(
        db.NotificationHistoryCompanion.insert(
          id: '7',
          packageName: 'com.a',
          appName: 'a',
          title: 'two',
          body: 'b',
          timestamp: DateTime.fromMillisecondsSinceEpoch(2000000, isUtc: true),
          archivedAt: Value(DateTime.now()),
        ),
      );
      final r = await p.importBackup(
        BackupService.parse(
          _bytes(
            _file([
              _item({
                'id': '7',
                'title': 'two',
                'timestamp':
                    DateTime.fromMillisecondsSinceEpoch(
                      2000000,
                      isUtc: true,
                    ).toIso8601String(),
                'saved': true,
              }),
            ]),
          ),
        ),
      );
      expect(r.bookmarksRestored, 1, reason: r.summary);
      final saved = {for (final h in await d.getAllHistory()) h.title: h.saved};
      expect(saved, {'one': false, 'two': true});
    }, skip: sqliteSkip);

    test(
      'a file from an older version with derived ids is not added again',
      () async {
        final (p, d) = await realProvider();
        // Older versions stored a second message under the same id as `7~r<ms>`.
        await d.insertHistory(
          db.NotificationHistoryCompanion.insert(
            id: '7~r2000000',
            packageName: 'com.a',
            appName: 'a',
            title: 'two',
            body: 'b',
            timestamp: DateTime.fromMillisecondsSinceEpoch(
              2000000,
              isUtc: true,
            ),
            archivedAt: Value(DateTime.now()),
          ),
        );
        final r = await p.importBackup(
          BackupService.parse(
            _bytes(
              _file([
                _item({
                  'id': '7',
                  'title': 'two',
                  'timestamp':
                      DateTime.fromMillisecondsSinceEpoch(
                        2000000,
                        isUtc: true,
                      ).toIso8601String(),
                }),
              ]),
            ),
          ),
        );
        expect(r.imported, 0, reason: r.summary);
        expect(r.alreadyPresent, 1);
        expect(await d.getAllHistory(), hasLength(1));
      },
      skip: sqliteSkip,
    );

    test('export then import into an empty database round trips', () async {
      final (a, _) = await realProvider();
      await a.debugIngest(_n('1', title: 'active one', icon: 'ICON'));
      await a.debugIngest(_n('2', title: 'to history', saved: true));
      await a.removeNotification('2', packageName: 'com.a');
      await a.addRule(_r('x', 'promo').rule);
      await a.loadNotifications();
      await a.loadHistory();
      final text = BackupService.build(
        notifications: a.exportableNotifications,
        rules: a.rules,
      );

      // A fresh phone: nothing in SharedPreferences either.
      SharedPreferences.setMockInitialValues({});
      final (b, bd) = await realProvider();
      final result = await b.importBackup(
        BackupService.parse(Uint8List.fromList(utf8.encode(text))),
      );
      expect(result.imported, 2);
      expect(result.rulesImported, 1);
      expect(result.summary, 'Imported 2 and 1 rule, skipped 0');
      final hist = await bd.getAllHistory();
      expect(hist.map((h) => h.id), unorderedEquals(['1', '2']));
      expect(hist.every((h) => h.iconData == null), isTrue);
      expect(hist.every((h) => h.archivedAt != null), isTrue);
      expect(hist.firstWhere((h) => h.id == '2').saved, isTrue);
      expect(hist.firstWhere((h) => h.id == '1').saved, isFalse);
      expect(await bd.getAllNotifications(), isEmpty);
      expect(b.notificationHistory, hasLength(2));
      expect(b.rules.single.rule.anyWords, ['promo']);
      // Rules are on disk too, not only in memory.
      expect(await RuleStore().load(), hasLength(1));
    }, skip: sqliteSkip);

    test(
      'importing the same file twice adds nothing the second time',
      () async {
        final (p, d) = await realProvider();
        final c = BackupService.parse(
          _bytes(
            _file(
              [
                _item({'id': '1'}),
                _item({'id': '2', 'saved': true}),
              ],
              rules: [_r('r', 'promo').toJson()],
            ),
          ),
        );
        final first = await p.importBackup(c);
        final second = await p.importBackup(c);
        expect(first.imported, 2);
        expect(second.imported, 0);
        expect(second.alreadyPresent, 2);
        expect(second.rulesImported, 0);
        expect(second.rulesAlreadyPresent, 1);
        expect(second.summary, 'Imported 0, skipped 3 (3 already here)');
        expect(await d.getAllHistory(), hasLength(2));
        expect(p.rules, hasLength(1));
      },
      skip: sqliteSkip,
    );

    test(
      'existing active and history rows are not replaced; bookmark is kept',
      () async {
        final (p, d) = await realProvider();
        await p.debugIngest(_n('1', title: 'LOCAL active'));
        await p.debugIngest(_n('2', title: 'LOCAL history'));
        await p.removeNotification('2', packageName: 'com.a');
        final c = BackupService.parse(
          _bytes(
            _file([
              _item({
                'id': '1',
                'title': 'LOCAL active',
                'timestamp': _sameTime,
                'saved': true,
              }),
              _item({
                'id': '2',
                'title': 'LOCAL history',
                'timestamp': _sameTime,
                'saved': true,
              }),
              _item({'id': '1', 'package': 'com.other', 'title': 'other app'}),
            ]),
          ),
        );
        final r = await p.importBackup(c);
        expect(r.imported, 1);
        expect(r.alreadyPresent, 2);
        expect(r.bookmarksRestored, 2);
        final active = await d.getAllNotifications();
        expect(active.single.title, 'LOCAL active');
        expect(active.single.saved, isTrue);
        final hist = await d.getAllHistory();
        expect(
          hist.map((h) => '${h.packageName}|${h.id}|${h.title}'),
          unorderedEquals(['com.a|2|LOCAL history', 'com.other|1|other app']),
        );
        expect(hist.firstWhere((h) => h.id == '2').saved, isTrue);
      },
      skip: sqliteSkip,
    );

    test('the database never replaces a stored row on import', () async {
      final (_, d) = await realProvider();
      await d.insertNotification(
        db.NotificationsCompanion.insert(
          id: '1',
          packageName: 'com.a',
          appName: 'a',
          title: 'LOCAL active',
          body: '',
          timestamp: DateTime(2026),
        ),
      );
      await d.insertHistory(
        db.NotificationHistoryCompanion.insert(
          id: '2',
          packageName: 'com.a',
          appName: 'a',
          title: 'LOCAL history',
          body: '',
          timestamp: DateTime(2026),
        ),
      );
      db.NotificationHistoryCompanion e(String id, String title) =>
          db.NotificationHistoryCompanion.insert(
            id: id,
            packageName: 'com.a',
            appName: 'a',
            title: title,
            body: '',
            timestamp: DateTime(2026),
          );
      final added = await d.importHistory([
        e('1', 'LOCAL active'),
        e('2', 'LOCAL history'),
        e('3', 'FILE'),
        e('3', 'FILE'),
        e('3', 'FILE other'),
      ]);
      // The same message is never added twice; another message under the same
      // id is added next to it.
      expect(added, 2);
      final hist = [for (final h in await d.getAllHistory()) (h.id, h.title)]
        ..sort((a, b) => '${a.$1}${a.$2}'.compareTo('${b.$1}${b.$2}'));
      expect(hist, [
        ('2', 'LOCAL history'),
        ('3', 'FILE'),
        ('3', 'FILE other'),
      ]);
      expect((await d.getAllNotifications()).single.title, 'LOCAL active');
      expect(await d.importHistory([e('3', 'FILE'), e('3', 'FILE other')]), 0);
    }, skip: sqliteSkip);

    test('a failed database read imports nothing', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.store.readFailures = 1;
      await expectLater(
        h.provider.importBackup(
          BackupService.parse(_bytes(_file([_item({})]))),
        ),
        throwsStateError,
      );
      expect(h.store.history, isEmpty);
      expect(h.store.active, isEmpty);
    });

    test('simple stores work through the insert fallback', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      final r = await h.provider.importBackup(
        BackupService.parse(
          _bytes(
            _file([
              _item({'saved': true}),
            ]),
          ),
        ),
      );
      expect(r.imported, 1);
      expect(h.store.history['com.a|1']!.saved.value, isTrue);
      expect(h.store.history['com.a|1']!.iconData.value, isNull);
    });

    test('rules: same rule is skipped, ids are fresh, limit is kept', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.addRule(_r('x', 'promo').rule);
      final existingId = h.provider.rules.single.id;
      final r = await h.provider.importBackup(
        BackupService.parse(
          _bytes(
            _file(
              [],
              rules: [
                // Same content as the local rule, other id: duplicate.
                _r('zzz', 'promo').toJson(),
                // New content that reuses the local id: gets a new id.
                _r(existingId, 'sale', enabled: false).toJson(),
                'junk',
              ],
            ),
          ),
        ),
      );
      expect(r.rulesImported, 1);
      expect(r.rulesAlreadyPresent, 1);
      expect(r.rulesSkipped, 1);
      expect(h.provider.rules, hasLength(2));
      expect(h.provider.rules.map((x) => x.id).toSet(), hasLength(2));
      expect(h.provider.rules.where((x) => !x.enabled), hasLength(1));

      // Fill up to the limit, then import more.
      for (var i = h.provider.rules.length; i < RuleStore.maxRules; i++) {
        await h.provider.addRule(_r('x', 'w$i').rule);
      }
      final over = await h.provider.importBackup(
        BackupService.parse(
          _bytes(_file([], rules: [_r('n', 'brand-new').toJson()])),
        ),
      );
      expect(over.rulesImported, 0);
      expect(over.rulesSkipped, 1);
      expect(h.provider.rules, hasLength(RuleStore.maxRules));
    });

    test('import is queued behind a running capture', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      h.store.historyInsertDelay = const Duration(milliseconds: 30);
      await h.provider.debugIngest(_n('1'));
      final removal = h.provider.removeNotification('1', packageName: 'com.a');
      final imp = h.provider.importBackup(
        BackupService.parse(
          _bytes(
            _file([
              _item({'id': '1', 'timestamp': _sameTime}),
            ]),
          ),
        ),
      );
      await removal;
      final r = await imp;
      // The removal moved com.a|1 to history first, so the import saw it.
      expect(r.imported, 0);
      expect(r.alreadyPresent, 1);
    });
  });

  group('settings flow', () {
    late _Importer importer;
    late _Share share;
    late ImportDelegate prevImporter;
    late ExportDelegate prevShare;

    setUp(() {
      SharedPreferences.setMockInitialValues({'shownLockTipDialog': true});
      importer = _Importer();
      share = _Share();
      prevImporter = BackupService.importer;
      prevShare = ExportService.instance;
      BackupService.importer = importer;
      ExportService.instance = share;
    });
    tearDown(() {
      BackupService.importer = prevImporter;
      ExportService.instance = prevShare;
    });

    Future<_SettingsProvider> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final p = _SettingsProvider();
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

    testWidgets('pick, confirm, import, summary', (tester) async {
      final p = await pump(tester);
      importer.file = PickedBackupFile(
        'b.json',
        _bytes(
          _file([
            _item({'id': '1'}),
            _item({'id': '2'}),
            'bad',
          ]),
        ),
      );
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      expect(find.textContaining('add up to 2 notifications'), findsOneWidget);
      expect(find.textContaining('one-time passwords'), findsOneWidget);
      expect(p.imported, isEmpty);
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(p.imported.single.notifications, hasLength(2));
      expect(p.imported.single.skippedNotifications, 1);
      expect(find.text('Imported 2, skipped 0'), findsOneWidget);
    });

    testWidgets('the import dialog counts per-app settings when present', (
      tester,
    ) async {
      await pump(tester);
      importer.file = PickedBackupFile(
        'b.json',
        _bytes({
          ..._file([_item({})]),
          'retention': {'com.a': 0, 'com.b': 30},
        }),
      );
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('adds up to 2 per-app history settings'),
        findsOneWidget,
      );
      expect(
        find.textContaining('keep history for less time than your default'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      importer.file = PickedBackupFile('b.json', _bytes(_file([_item({})])));
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      expect(find.textContaining('It also adds'), findsNothing);
    });

    testWidgets('a file with only per-app settings can be imported', (
      tester,
    ) async {
      final p = await pump(tester);
      importer.file = PickedBackupFile(
        'b.json',
        _bytes({
          ..._file([]),
          'retention': {'com.a': 0},
        }),
      );
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('adds up to 1 per-app history setting '),
        findsOneWidget,
      );
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(p.imported.single.retention, {'com.a': 0});
    });

    testWidgets('cancel in the picker or the dialog imports nothing', (
      tester,
    ) async {
      final p = await pump(tester);
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      expect(importer.calls, 1);
      expect(find.byType(AlertDialog), findsNothing);

      importer.file = PickedBackupFile('b.json', _bytes(_file([_item({})])));
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(p.imported, isEmpty);
    });

    testWidgets('bad files show a message and import nothing', (tester) async {
      final p = await pump(tester);
      importer.file = PickedBackupFile(
        'x',
        Uint8List.fromList(utf8.encode('hello')),
      );
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      expect(find.text('That file is not a valid backup'), findsOneWidget);

      importer.file = PickedBackupFile(
        'x',
        _bytes({..._file([]), 'format': 9}),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      expect(find.textContaining('newer version'), findsOneWidget);

      importer.file = null;
      importer.error = const BackupFormatException(tooLargeMessage);
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      expect(find.text(tooLargeMessage), findsOneWidget);
      expect(p.imported, isEmpty);
    });

    testWidgets('an all-invalid file says so', (tester) async {
      await pump(tester);
      importer.file = PickedBackupFile('b', _bytes(_file(['x', 1])));
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Nothing valid to import'), findsOneWidget);
    });

    testWidgets('import failure shows a snackbar', (tester) async {
      final p = await pump(tester);
      p.importError = StateError('disk');
      importer.file = PickedBackupFile('b', _bytes(_file([_item({})])));
      await tester.tap(find.text('Import / restore'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Import failed'), findsOneWidget);
    });

    testWidgets('backup warns about OTPs, then shares one JSON file', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.text('Back up everything'));
      await tester.pumpAndSettle();
      expect(find.textContaining('one-time passwords'), findsOneWidget);
      expect(
        find.textContaining('and your per-app history settings'),
        findsOneWidget,
      );
      expect(share.files, isEmpty);
      await tester.tap(find.text('Share backup'));
      await tester.pumpAndSettle();
      final f = share.files.single;
      expect(f.$1, startsWith('notification_hub_backup_'));
      expect(f.$2, 'application/json');
      final m = jsonDecode(f.$3) as Map<String, dynamic>;
      expect(m['format'], 1);
      expect((m['notifications'] as List).single['title'], 'otp');
      expect(m['rules'], hasLength(1));
      expect(m, isNot(contains('retention')));
    });

    testWidgets('the backup file includes per-app settings', (tester) async {
      SharedPreferences.setMockInitialValues({
        'shownLockTipDialog': true,
        historyRetentionOverridesKey: encodeRetentionOverrides({'com.bank': 0}),
      });
      await pump(tester);
      expect(
        find.text(
          'Notifications, rules and per-app history settings in one file',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Back up everything'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share backup'));
      await tester.pumpAndSettle();
      final m = jsonDecode(share.files.single.$3) as Map<String, dynamic>;
      expect(m['retention'], {'com.bank': 0});
    });

    testWidgets('cancelling the backup warning shares nothing', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Back up everything'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(share.files, isEmpty);
    });
  });
}

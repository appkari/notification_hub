import 'dart:typed_data';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/screens/dashboard_screen.dart' show averagePerDay;
import 'package:notihub/services/backup_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore;

class _ToggleService extends FakeService {
  bool on = false;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> sendTestNotification({
    String title = 'Test',
    String body = 'Test',
  }) async {}
  @override
  bool get isListening => on;
  @override
  Future<void> startListening() async {
    calls.add('startListening');
    on = true;
  }

  @override
  Future<void> stopListening() async {
    calls.add('stopListening');
    on = false;
  }
}

class _ExcludeService extends FakeService {
  @override
  Future<void> excludeApp(String packageName) async {}
}

NotificationProvider _mk(
  MemStore store, {
  FakeService? service,
  bool autoInitialize = false,
}) => NotificationProvider(
  notificationService: service ?? FakeService(),
  iconCacheService: FakeIcons(),
  store: store,
  autoInitialize: autoInitialize,
  enableSummaryNotificationUpdates: false,
);

AppNotification _n(
  String id,
  String body, {
  String pkg = 'com.chat',
  String ch = 'c',
  DateTime? t,
  bool q = false,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: 'T$id',
  body: body,
  timestamp: t ?? DateTime.now(),
  channelId: ch,
  fromQueue: q,
);

Map<String, dynamic> _event(
  String tag,
  String body, {
  Object? id = 0,
  bool removed = false,
}) => {
  'packageName': 'com.example.fcmapp',
  'appName': 'App',
  'title': 'Sender $tag',
  'body': body,
  'id': id,
  'tag': tag,
  'key': '0|com.example.fcmapp|0|$tag|10123',
  'timestamp': 1000000,
  'channelId': 'ch',
  'isRemoved': removed,
};

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('notification identity includes the tag', () {
    test('same id with different tags are two rows', () async {
      final store = MemStore();
      final p = _mk(store);
      addTearDown(p.dispose);
      await p.debugIngest(
        AppNotification.fromMap(_event('A', 'first message')),
      );
      await p.debugIngest(
        AppNotification.fromMap(_event('B', 'second message')),
      );
      expect(
        p.notifications.map((n) => n.body),
        unorderedEquals(['first message', 'second message']),
      );
      expect(store.active.length, 2);
    });

    test('same id and same tag twice is one row', () async {
      final store = MemStore();
      final p = _mk(store);
      addTearDown(p.dispose);
      await p.debugIngest(AppNotification.fromMap(_event('A', 'one')));
      await p.debugIngest(AppNotification.fromMap(_event('A', 'one, edited')));
      expect(p.notifications.length, 1);
      expect(store.active.length, 1);
    });

    test('removing one tag leaves the other', () async {
      final store = MemStore();
      final svc = FakeService();
      final p = _mk(store, service: svc, autoInitialize: true);
      addTearDown(p.dispose);
      await _settle();
      svc.controller.add(AppNotification.fromMap(_event('A', 'first')));
      svc.controller.add(AppNotification.fromMap(_event('B', 'second')));
      await _settle();
      expect(store.active.length, 2);
      svc.controller.add(
        AppNotification.fromMap(_event('A', 'first', removed: true)),
      );
      await _settle();
      expect(p.notifications.map((n) => n.body), ['second']);
      expect(store.active.length, 1);
    });

    test('untagged and empty-tag ids are unchanged', () {
      expect(AppNotification.fromMap({'id': 5, 'packageName': 'p'}).id, '5');
      expect(
        AppNotification.fromMap({'id': 5, 'tag': null, 'packageName': 'p'}).id,
        '5',
      );
      expect(
        AppNotification.fromMap({'id': 5, 'tag': '', 'packageName': 'p'}).id,
        '5',
      );
      expect(
        AppNotification.fromMap({'id': 5, 'tag': 'x', 'packageName': 'p'}).id,
        '5|x',
      );
    });

    test('a stored map re-read does not append the tag again', () {
      final n = AppNotification.fromMap(_event('A', 'b'));
      final again = AppNotification.fromMap(n.toMap());
      expect(again.id, n.id);
      expect(again.id, '0|A');
    });

    test('backup round trip of tagged ids keeps both rows', () async {
      final p = _mk(MemStore());
      addTearDown(p.dispose);
      await p.debugIngest(
        AppNotification.fromMap(_event('A', 'first message')),
      );
      await p.debugIngest(
        AppNotification.fromMap(_event('B', 'second message')),
      );
      final json = BackupService.build(
        notifications: p.exportableNotifications,
        rules: const [],
      );
      final contents = BackupService.parse(Uint8List.fromList(json.codeUnits));
      final store2 = MemStore();
      final p2 = _mk(store2);
      addTearDown(p2.dispose);
      final r = await p2.importBackup(contents);
      expect(r.imported, 2);
      expect(
        store2.history.keys,
        unorderedEquals(['com.example.fcmapp|0|A', 'com.example.fcmapp|0|B']),
      );
    });
  });

  group('capture switch', () {
    NotificationProvider launch(_ToggleService svc) => NotificationProvider(
      notificationService: svc,
      iconCacheService: FakeIcons(),
      store: MemStore(),
      enableSummaryNotificationUpdates: false,
    );

    Future<void> resume() async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _settle();
    }

    test('turned off by the user stays off after resume', () async {
      final svc = _ToggleService();
      final p = launch(svc);
      addTearDown(p.dispose);
      await p.testInitialize();
      expect(svc.on, isTrue);
      await p.stopListening();
      await resume();
      expect(svc.on, isFalse, reason: '${svc.calls}');
    });

    test('turned off by the user stays off on the next launch', () async {
      final svc = _ToggleService();
      final p = _mk(MemStore(), service: svc);
      addTearDown(p.dispose);
      await p.stopListening();
      svc.calls.clear();
      await p.testInitialize();
      expect(svc.calls, isNot(contains('startListening')));
    });

    test('turning it back on works and survives resume and launch', () async {
      final svc = _ToggleService();
      final p = launch(svc);
      addTearDown(p.dispose);
      await p.testInitialize();
      await p.stopListening();
      await p.startListening();
      expect(svc.on, isTrue);
      svc.on = false; // e.g. the service was killed
      await resume();
      expect(svc.on, isTrue, reason: 'flag must be cleared when turned on');
    });

    test('granting access ends an earlier pause', () async {
      final svc = _ToggleService();
      final p = launch(svc);
      addTearDown(p.dispose);
      await p.testInitialize();
      await p.stopListening();
      await p.requestPermission();
      svc.on = false;
      await resume();
      expect(svc.on, isTrue, reason: 'flag must be cleared: ${svc.calls}');
    });

    test('sending a test notification ends an earlier pause', () async {
      final svc = _ToggleService();
      final p = launch(svc);
      addTearDown(p.dispose);
      await p.testInitialize();
      await p.stopListening();
      await p.sendTestNotification();
      svc.on = false;
      await resume();
      expect(svc.on, isTrue, reason: 'flag must be cleared: ${svc.calls}');
    });

    test('without the flag, resume still starts listening', () async {
      final svc = _ToggleService();
      final p = launch(svc);
      addTearDown(p.dispose);
      await p.testInitialize();
      svc.on = false;
      await resume();
      expect(svc.on, isTrue);
    });
  });

  group('restore from backup', () {
    BackupContents file(List<AppNotification> ns) => BackupService.parse(
      Uint8List.fromList(
        BackupService.build(notifications: ns, rules: const []).codeUnits,
      ),
    );

    test('same app and id but a different message is kept', () async {
      final store = MemStore();
      final p = _mk(store);
      addTearDown(p.dispose);
      await p.debugIngest(_n('1', 'NEW message on this phone'));
      final r = await p.importBackup(
        file([_n('1', 'OLD different message', t: DateTime(2026, 1, 1))]),
      );
      expect(r.imported, 1, reason: r.summary);
      expect(r.alreadyPresent, 0);
      expect(store.active.length + store.history.length, 2);
    });

    test('a true duplicate is skipped', () async {
      final store = MemStore();
      final p = _mk(store);
      addTearDown(p.dispose);
      final t = DateTime(2026, 1, 1, 10);
      await p.debugIngest(_n('1', 'same', t: t));
      final r = await p.importBackup(file([_n('1', 'same', t: t)]));
      expect(r.imported, 0);
      expect(r.alreadyPresent, 1);
      expect(store.active.length + store.history.length, 1);
    });

    test(
      'a row stored in history and another active are both matched',
      () async {
        final store = MemStore();
        final p = _mk(store);
        addTearDown(p.dispose);
        final old = DateTime(2026, 1, 1, 9);
        await p.debugIngest(_n('1', 'OLD message', t: old));
        await p.removeNotification('1', packageName: 'com.chat'); // to history
        await p.debugIngest(_n('1', 'NEW message on this phone'));
        expect(store.history.length, 1);
        expect(store.active.length, 1);
        final r = await p.importBackup(file([_n('1', 'OLD message', t: old)]));
        expect(r.imported, 0, reason: r.summary);
        expect(r.alreadyPresent, 1);
        expect(store.active.length + store.history.length, 2);
      },
    );

    test('times are compared in whole seconds', () async {
      final store = MemStore();
      final p = _mk(store);
      addTearDown(p.dispose);
      await p.debugIngest(
        _n('1', 'same', t: DateTime(2026, 1, 1, 10, 0, 0, 750)),
      );
      final r = await p.importBackup(
        file([_n('1', 'same', t: DateTime(2026, 1, 1, 10))]),
      );
      expect(r.imported, 0, reason: r.summary);
      expect(r.alreadyPresent, 1);
    });

    test('importing the same file twice never duplicates', () async {
      final store = MemStore();
      final p = _mk(store);
      addTearDown(p.dispose);
      await p.debugIngest(_n('1', 'NEW message on this phone'));
      final f = file([
        _n('1', 'OLD different message', t: DateTime(2026, 1, 1)),
      ]);
      final first = await p.importBackup(f);
      final second = await p.importBackup(f);
      expect(first.imported, 1);
      expect(second.imported, 0);
      expect(second.alreadyPresent, 1);
      expect(store.active.length + store.history.length, 2);
    });
  });

  group('clear operations keep rows that arrive meanwhile', () {
    test('clearChannelNotifications', () async {
      final store =
          MemStore()..historyInsertDelay = const Duration(milliseconds: 40);
      final p = _mk(store);
      addTearDown(p.dispose);
      await p.debugIngest(_n('1', 'first'));
      final clear = p.clearChannelNotifications(
        packageName: 'com.chat',
        channelId: 'c',
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await p.debugIngest(_n('2', 'arrived while clearing'));
      await clear;
      expect(p.notifications.map((n) => n.id), ['2']);
      expect(store.active.keys, ['com.chat|2']);
    });

    // clearAppNotifications and excludeApp already drop their rows from memory
    // before any await; these pin that memory and the database agree.
    test('clearAppNotifications', () async {
      final store =
          MemStore()..historyInsertDelay = const Duration(milliseconds: 40);
      final p = _mk(store);
      addTearDown(p.dispose);
      await p.debugIngest(_n('1', 'first'));
      final clear = p.clearAppNotifications('com.chat');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await p.debugIngest(_n('2', 'arrived while clearing'));
      await clear;
      expect(p.notifications.length, store.active.length);
    });

    test('excludeApp', () async {
      final store =
          MemStore()..historyInsertDelay = const Duration(milliseconds: 40);
      final p = _mk(store, service: _ExcludeService());
      addTearDown(p.dispose);
      await p.debugIngest(_n('1', 'first'));
      final ex = p.excludeApp('com.chat');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await p.debugIngest(_n('2', 'arrived while excluding'));
      await ex;
      expect(p.notifications.length, store.active.length);
    });
  });

  group('time-window rules', () {
    Rule hourRule(int h) =>
        Rule.tryParse({
          'name': 'quiet',
          'action': 'ignore',
          'packages': ['com.chat'],
          'fromHour': h,
          'toHour': (h + 1) % 24,
        })!;

    test('a replayed event is judged at its post time', () async {
      final p = _mk(MemStore());
      addTearDown(p.dispose);
      final postedAt = DateTime.now().subtract(const Duration(hours: 10));
      await p.addRule(hourRule(postedAt.hour));
      await p.debugIngest(_n('1', 'x', t: postedAt, q: true));
      expect(p.notifications, isEmpty);
    });

    test('a live post is judged at now', () async {
      final p = _mk(MemStore());
      addTearDown(p.dispose);
      final postedAt = DateTime.now().subtract(const Duration(hours: 10));
      await p.addRule(hourRule(postedAt.hour));
      await p.debugIngest(_n('1', 'x', t: postedAt));
      expect(p.notifications.length, 1);
    });

    test('a replayed event dated in the future is judged at now', () async {
      final p = _mk(MemStore());
      addTearDown(p.dispose);
      final now = DateTime.now();
      await p.addRule(hourRule(now.hour));
      await p.debugIngest(
        _n('1', 'x', t: now.add(const Duration(hours: 5)), q: true),
      );
      expect(p.notifications, isEmpty);
    });
  });

  group('dashboard average', () {
    test('30 notifications in 90 minutes is 30 per day, not 720', () {
      final now = DateTime(2026, 1, 1, 12);
      expect(
        averagePerDay(30, now.subtract(const Duration(minutes: 90)), now),
        '30.0',
      );
    });

    test('over several days it divides by the days', () {
      final now = DateTime(2026, 1, 10);
      expect(
        averagePerDay(30, now.subtract(const Duration(days: 3)), now),
        '10.0',
      );
    });
  });
}

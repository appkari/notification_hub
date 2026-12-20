import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore, settle;

class _TrayService extends FakeService {
  final removedKeys = <String>[];
  @override
  Future<void> removeNotificationFromSystemTray(String? key) async {
    if (key != null) removedKeys.add(key);
  }
}

class _H {
  _H() {
    provider = NotificationProvider(
      notificationService: service,
      iconCacheService: FakeIcons(),
      store: store,
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
    );
  }
  final service = _TrayService();
  final store = MemStore();
  late final NotificationProvider provider;
  _TrayService get tray => service;
}

final _t0 = DateTime(2026, 1, 1, 12);

AppNotification _n(
  String id, {
  String pkg = 'com.chat',
  String title = 'Alice',
  String body = 'hi',
  String? channel = 'msgs',
  int sec = 0,
  String? key,
  bool fromQueue = false,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: title,
  body: body,
  timestamp: _t0.add(Duration(seconds: sec)),
  channelId: channel,
  key: key,
  fromQueue: fromQueue,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NotificationProvider.loadRetryDelay = Duration.zero;
  });

  Future<_H> harness() async {
    final h = _H();
    addTearDown(h.provider.dispose);
    return h;
  }

  group('collapse', () {
    test('same text, new id, inside the window folds into one row', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1', key: 'k1'));
      await h.provider.debugIngest(_n('2', sec: 30, key: 'k2'));
      expect(h.provider.notifications, hasLength(1));
      final row = h.provider.notifications.single;
      expect(row.id, '2');
      expect(row.timestamp, _t0.add(const Duration(seconds: 30)));
      expect(h.store.active.keys, ['com.chat|2']);
      expect(h.store.history, isEmpty);
      expect(h.provider.notificationHistory, isEmpty);
    });

    test('exactly at the window edge still folds', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1'));
      await h.provider.debugIngest(
        _n('2', sec: NotificationProvider.repeatWindow.inSeconds),
      );
      expect(h.provider.notifications, hasLength(1));
    });

    test('after the window it is a separate row', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1'));
      await h.provider.debugIngest(
        _n('2', sec: NotificationProvider.repeatWindow.inSeconds + 1),
      );
      expect(h.provider.notifications.map((n) => n.id).toSet(), {'1', '2'});
      expect(h.store.active, hasLength(2));
    });

    test('a chain of repeats keeps folding into the newest row', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1'));
      await h.provider.debugIngest(_n('2', sec: 50));
      await h.provider.debugIngest(_n('3', sec: 100));
      expect(h.provider.notifications.map((n) => n.id), ['3']);
      expect(h.store.active.keys, ['com.chat|3']);
    });

    test('same id still updates in place as before', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1'));
      await h.provider.debugIngest(_n('1', sec: 5));
      expect(h.provider.notifications, hasLength(1));
      expect(h.provider.notifications.single.id, '1');
    });

    test('a late older copy is swallowed and keeps the newer row', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('2', sec: 30));
      await h.provider.debugIngest(_n('1', fromQueue: true));
      expect(h.provider.notifications.map((n) => n.id), ['2']);
      expect(
        h.provider.notifications.single.timestamp,
        _t0.add(const Duration(seconds: 30)),
      );
    });

    test('empty title and body are never treated as repeats', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1', title: '', body: ''));
      await h.provider.debugIngest(_n('2', title: '', body: '', sec: 1));
      expect(h.provider.notifications, hasLength(2));
    });
  });

  group('never collapse', () {
    Future<void> expectTwo(
      AppNotification first,
      AppNotification second,
    ) async {
      final h = await harness();
      await h.provider.debugIngest(first);
      await h.provider.debugIngest(second);
      expect(h.provider.notifications, hasLength(2));
      expect(h.store.active, hasLength(2));
    }

    test('different body', () => expectTwo(_n('1'), _n('2', body: 'hello')));
    test('different title', () => expectTwo(_n('1'), _n('2', title: 'Bob')));
    test('different channel', () => expectTwo(_n('1'), _n('2', channel: 'x')));
    test(
      'channel versus no channel',
      () => expectTwo(_n('1'), _n('2', channel: null)),
    );
    test('different package', () => expectTwo(_n('1'), _n('2', pkg: 'com.b')));

    test('a new OTP code is never hidden by an older one', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1', body: 'Your code is 123456'));
      await h.provider.debugIngest(
        _n('2', body: 'Your code is 654321', sec: 2),
      );
      // The same code again is a repeat, a new code is not.
      await h.provider.debugIngest(
        _n('3', body: 'Your code is 654321', sec: 4),
      );
      expect(h.provider.notifications.map((n) => n.body).toList()..sort(), [
        'Your code is 123456',
        'Your code is 654321',
      ]);
      expect(h.provider.notifications, hasLength(2));
    });
  });

  group('setting', () {
    test('defaults on and off disables collapsing', () async {
      final h = await harness();
      expect(h.provider.collapseRepeats, isTrue);
      await h.provider.setCollapseRepeats(false);
      await h.provider.debugIngest(_n('1'));
      await h.provider.debugIngest(_n('2', sec: 1));
      expect(h.provider.notifications, hasLength(2));
    });

    test('is saved and read back on start', () async {
      final h = await harness();
      await h.provider.setCollapseRepeats(false);
      expect(
        (await SharedPreferences.getInstance()).getBool('collapseRepeats'),
        isFalse,
      );
      final h2 = await harness();
      await h2.provider.testInitialize();
      expect(h2.provider.collapseRepeats, isFalse);
    });
  });

  group('saved items', () {
    test(
      'a repeat of a saved row keeps it saved, in memory and stored',
      () async {
        final h = await harness();
        await h.provider.debugIngest(_n('1'));
        await h.provider.toggleSaved('com.chat', '1');
        expect(h.provider.isSaved('com.chat', '1'), isTrue);
        await h.provider.debugIngest(_n('2', sec: 10));
        expect(h.provider.notifications, hasLength(1));
        expect(h.provider.isSaved('com.chat', '2'), isTrue);
        expect(h.provider.isSaved('com.chat', '1'), isFalse);
        expect(h.store.active.keys, ['com.chat|2']);
        expect(h.store.active['com.chat|2']!.saved.value, isTrue);
        expect(h.provider.savedNotifications, hasLength(1));
      },
    );
  });

  group('dismiss', () {
    test('dismissing a folded row clears every tray key it covers', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1', key: 'k1'));
      await h.provider.debugIngest(_n('2', sec: 10, key: 'k2'));
      await h.provider.debugIngest(_n('3', sec: 20, key: 'k3'));
      await h.provider.removeNotification('3', packageName: 'com.chat');
      expect(h.tray.removedKeys, unorderedEquals(['k1', 'k2', 'k3']));
      expect(h.provider.notifications, isEmpty);
      expect(h.store.active, isEmpty);
      // One history entry for the one row the user saw.
      expect(h.store.history.keys, ['com.chat|3']);
    });

    test('dismissMany goes through the same path', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1', key: 'k1'));
      await h.provider.debugIngest(_n('2', sec: 10, key: 'k2'));
      final removed = await h.provider.dismissMany([('com.chat', '2')]);
      expect(removed, hasLength(1));
      expect(h.tray.removedKeys, unorderedEquals(['k1', 'k2']));
    });

    test('the old id no longer addresses the row', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1', key: 'k1'));
      await h.provider.debugIngest(_n('2', sec: 10, key: 'k2'));
      await h.provider.removeNotification('1', packageName: 'com.chat');
      expect(h.provider.notifications, hasLength(1));
    });

    test('a tray key reused for a new message is not cancelled', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1', key: 'k1'));
      await h.provider.debugIngest(_n('2', sec: 10, key: 'k2'));
      // The app reuses id 1 (tray key k1) for an unrelated message.
      await h.provider.debugIngest(
        _n('1', sec: 200, body: 'something else', key: 'k1'),
      );
      await h.provider.removeNotification('2', packageName: 'com.chat');
      expect(h.tray.removedKeys, ['k2']);
      expect(h.provider.notifications.map((n) => n.id), ['1']);
    });

    test('a new post after a dismiss starts a fresh row', () async {
      final h = await harness();
      await h.provider.debugIngest(_n('1', key: 'k1'));
      await h.provider.removeNotification('1', packageName: 'com.chat');
      await h.provider.debugIngest(_n('2', sec: 5, key: 'k2'));
      expect(h.provider.notifications.map((n) => n.id), ['2']);
      await h.provider.removeNotification('2', packageName: 'com.chat');
      // Only the keys of what the user dismissed, not k1 a second time.
      expect(h.tray.removedKeys, ['k1', 'k2']);
    });
  });

  group('through the event queue', () {
    test('posts arriving as events fold in order', () async {
      final h = await harness();
      await h.provider.testInitialize();
      h.service.controller.add(_n('1'));
      h.service.controller.add(_n('2', sec: 3));
      await settle(h.provider);
      expect(h.provider.notifications.map((n) => n.id), ['2']);
    });
  });
}

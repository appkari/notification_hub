import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/blocked_entry.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/screens/blocked_log_screen.dart';
import 'package:notihub/services/blocked_log_store.dart';
import 'package:notihub/services/notification_service.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_provider_test.dart' show FakeNotificationProvider;

final DateTime _now = DateTime.now();

BlockedEntry entry(
  String id, {
  String pkg = 'com.shop',
  BlockedReason reason = BlockedReason.rule,
  DateTime? blockedAt,
  String? ruleId = 'r1',
  String? channelId,
  String body = 'body',
}) => BlockedEntry(
  id: id,
  packageName: pkg,
  appName: 'Shop',
  title: 'title $id',
  body: body,
  notificationTime: _now,
  blockedAt: blockedAt ?? _now,
  reason: reason,
  ruleId: reason == BlockedReason.rule ? ruleId : null,
  ruleName: reason == BlockedReason.rule ? 'No promos' : null,
  channelId: channelId,
  channelName: channelId,
);

AppNotification note(
  String id, {
  String pkg = 'com.shop',
  String body = 'big sale today',
  String? channelId,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: 'Shop',
  title: 'Deal $id',
  body: body,
  timestamp: DateTime.now(),
  channelId: channelId,
  channelName: channelId,
);

class _Store implements NotificationStore {
  final saved = <String>[];

  @override
  Future<void> insertNotification(entry) async {
    saved.add(entry.id.value);
  }

  @override
  Future<void> setSaved(String packageName, String id, bool saved) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) async => null;
}

const _channel = MethodChannel('notification_capture');

void _mockChannel() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async => null);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    BlockedLogStore.debugResetQueue();
    SharedPreferences.setMockInitialValues({});
    _mockChannel();
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );

  group('BlockedLogStore', () {
    test('keeps newest first', () async {
      final store = BlockedLogStore();
      await store.add(
        entry('a', blockedAt: _now.subtract(const Duration(hours: 2))),
        now: _now,
      );
      await store.add(
        entry('b', blockedAt: _now.subtract(const Duration(hours: 1))),
        now: _now,
      );
      await store.add(entry('c'), now: _now);
      final list = await store.load(now: _now);
      expect(list.map((e) => e.id).toList(), ['c', 'b', 'a']);
    });

    test('keeps at most 200 entries and drops the oldest', () async {
      final store = BlockedLogStore();
      for (var i = 0; i < 205; i++) {
        await store.add(
          entry('n$i', blockedAt: _now.add(Duration(seconds: i))),
          now: _now.add(Duration(seconds: i)),
        );
      }
      final list = await store.load(now: _now.add(const Duration(minutes: 1)));
      expect(list, hasLength(BlockedLogStore.maxEntries));
      expect(list.first.id, 'n204');
      expect(list.last.id, 'n5');
    });

    test('prunes entries older than 7 days', () async {
      final store = BlockedLogStore();
      await store.add(
        entry('old', blockedAt: _now.subtract(const Duration(days: 8))),
        now: _now.subtract(const Duration(days: 8)),
      );
      await store.add(
        entry('fresh', blockedAt: _now.subtract(const Duration(days: 6))),
        now: _now.subtract(const Duration(days: 6)),
      );
      final list = await store.load(now: _now);
      expect(list.map((e) => e.id).toList(), ['fresh']);
    });

    test('replaces an older entry for the same item', () async {
      final store = BlockedLogStore();
      await store.add(entry('a', body: 'first'), now: _now);
      await store.add(entry('a', body: 'second'), now: _now);
      final list = await store.load(now: _now);
      expect(list, hasLength(1));
      expect(list.single.body, 'second');
    });

    test('ignores corrupt JSON and bad entries', () async {
      SharedPreferences.setMockInitialValues({'blocked_log_v1': '{not json'});
      expect(await BlockedLogStore().load(now: _now), isEmpty);
      SharedPreferences.setMockInitialValues({'blocked_log_v1': '{"a":1}'});
      expect(await BlockedLogStore().load(now: _now), isEmpty);
      SharedPreferences.setMockInitialValues({
        'blocked_log_v1': jsonEncode([
          'junk',
          {'id': 'x'},
          entry('good').toJson(),
        ]),
      });
      final list = await BlockedLogStore().load(now: _now);
      expect(list.map((e) => e.id).toList(), ['good']);
      // A write after corrupt data starts a clean list.
      SharedPreferences.setMockInitialValues({'blocked_log_v1': 'oops'});
      await BlockedLogStore().add(entry('n'), now: _now);
      expect(await BlockedLogStore().load(now: _now), hasLength(1));
    });

    test('truncates long bodies to 200 characters', () {
      final e = BlockedEntry.fromNotification(
        note('1', body: 'x' * 500),
        reason: BlockedReason.rule,
        blockedAt: _now,
      );
      expect(e.body.length, BlockedEntry.maxBodyLength);
    });

    test('removeWhere and clear', () async {
      final store = BlockedLogStore();
      await store.add(entry('a'), now: _now);
      await store.add(entry('b', pkg: 'com.other'), now: _now);
      expect(
        await store.removeWhere((e) => e.packageName == 'com.other', now: _now),
        1,
      );
      expect((await store.load(now: _now)).single.id, 'a');
      await store.clear();
      expect(await store.load(now: _now), isEmpty);
    });
  });

  group('logging', () {
    NotificationProvider newProvider(_Store store) => NotificationProvider(
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
      store: store,
    );

    test('a notification hidden by an ignore rule is logged', () async {
      final provider = newProvider(_Store());
      addTearDown(provider.dispose);
      await provider.addRule(
        Rule.tryParse({
          'name': 'No promos',
          'action': 'ignore',
          'anyWords': ['sale'],
        })!,
      );
      await provider.debugIngest(note('1'));
      await provider.debugIngest(note('2', body: 'your order shipped'));
      final list = await provider.blockedLog.load();
      expect(list, hasLength(1));
      expect(list.single.reason, BlockedReason.rule);
      expect(list.single.ruleName, 'No promos');
      expect(list.single.ruleId, provider.rules.single.id);
      expect(provider.notifications.map((n) => n.id).toList(), ['2']);
    });

    test('an excluded app and an excluded channel are logged', () async {
      final service = NotificationService();
      await service.excludeApp('com.blocked.app');
      await service.excludeChannel('com.shop', 'promo');
      addTearDown(() async {
        await service.includeApp('com.blocked.app');
        await service.includeChannel('com.shop', 'promo');
      });
      Map<String, dynamic> event(String id, String pkg, String? channel) => {
        'method': 'onNotificationReceived',
        'packageName': pkg,
        'appName': 'App',
        'title': 'title $id',
        'body': 'body',
        'id': id,
        'channelId': channel,
        'channelName': channel,
        'key': 'key-$id',
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'seq': 1,
      };
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            if (call.method != 'drainPendingEvents') return null;
            return {
              'ready': true,
              'events': [
                event('1', 'com.blocked.app', null),
                event('2', 'com.shop', 'promo'),
                event('3', 'com.shop', 'orders'),
              ],
            };
          });
      final received = <AppNotification>[];
      final sub = service.notificationsStream.listen(received.add);
      await service.drainPendingEvents();
      await sub.cancel();

      expect(received.map((n) => n.id).toList(), ['3']);
      final list = await BlockedLogStore().load();
      final byId = {for (final e in list) e.id: e};
      expect(byId.keys.toSet(), {'1', '2'});
      expect(byId['1']!.reason, BlockedReason.excludedApp);
      expect(byId['2']!.reason, BlockedReason.excludedChannel);
      expect(byId['2']!.channelId, 'promo');
      expect(byId['2']!.key, 'key-2');
    });
  });

  group('actions', () {
    test('restore saves the notification and removes the log entry', () async {
      final store = _Store();
      final provider = NotificationProvider(
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
        store: store,
      );
      addTearDown(provider.dispose);
      await provider.addRule(
        Rule.tryParse({
          'name': 'No promos',
          'action': 'ignore',
          'anyWords': ['sale'],
        })!,
      );
      await provider.debugIngest(note('1'));
      final blocked = (await provider.blockedLog.load()).single;

      expect(await provider.restoreBlocked(blocked), isTrue);

      // The rule that hid it does not hide it again.
      expect(provider.notifications.map((n) => n.id).toList(), ['1']);
      expect(store.saved, ['1']);
      expect(await provider.blockedLog.load(), isEmpty);
    });

    test('restore of a still excluded app keeps the entry', () async {
      final service = NotificationService();
      await service.excludeApp('com.blocked.app');
      addTearDown(() => service.includeApp('com.blocked.app'));
      final provider = NotificationProvider(
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
        store: _Store(),
      );
      addTearDown(provider.dispose);
      final e = entry(
        '1',
        pkg: 'com.blocked.app',
        reason: BlockedReason.excludedApp,
      );
      await provider.blockedLog.add(e);

      expect(await provider.restoreBlocked(e), isFalse);
      expect(provider.notifications, isEmpty);
      expect(await provider.blockedLog.load(), hasLength(1));

      await provider.stopBlocking(e);
      await provider.blockedLog.add(e);
      expect(await provider.restoreBlocked(e), isTrue);
      expect(provider.notifications.single.id, '1');
    });

    test('stop blocking a rule deletes it and its entries', () async {
      final provider = NotificationProvider(
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
        store: _Store(),
      );
      addTearDown(provider.dispose);
      await provider.addRule(
        Rule.tryParse({
          'name': 'No promos',
          'action': 'ignore',
          'anyWords': ['sale'],
        })!,
      );
      await provider.debugIngest(note('1'));
      await provider.debugIngest(note('2'));
      await provider.blockedLog.add(entry('3', ruleId: 'other-rule'));
      final first = (await provider.blockedLog.load()).firstWhere(
        (e) => e.ruleId == provider.rules.single.id,
      );

      expect(await provider.stopBlocking(first), 2);

      expect(provider.rules, isEmpty);
      final left = await provider.blockedLog.load();
      expect(left.map((e) => e.id).toList(), ['3']);
    });

    test('stop blocking an app or channel includes it again', () async {
      final service = NotificationService();
      await service.excludeApp('com.blocked.app');
      await service.excludeChannel('com.shop', 'promo');
      addTearDown(() async {
        await service.includeApp('com.blocked.app');
        await service.includeChannel('com.shop', 'promo');
      });
      final provider = NotificationProvider(
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
        store: _Store(),
      );
      addTearDown(provider.dispose);
      final app = entry(
        '1',
        pkg: 'com.blocked.app',
        reason: BlockedReason.excludedApp,
      );
      final channel = entry(
        '2',
        reason: BlockedReason.excludedChannel,
        channelId: 'promo',
      );
      final other = entry(
        '3',
        reason: BlockedReason.excludedChannel,
        channelId: 'orders',
      );
      for (final e in [app, channel, other]) {
        await provider.blockedLog.add(e);
      }

      expect(await provider.stopBlocking(app), 1);
      expect(await service.isAppExcluded('com.blocked.app'), isFalse);
      expect(await provider.stopBlocking(channel), 1);
      expect(await service.isChannelExcluded('com.shop', 'promo'), isFalse);
      final left = await provider.blockedLog.load();
      expect(left.map((e) => e.id).toList(), ['3']);
    });
  });

  group('BlockedLogScreen', () {
    Future<FakeNotificationProvider> pump(
      WidgetTester tester,
      List<BlockedEntry> entries,
    ) async {
      final provider = FakeNotificationProvider(isListening: true);
      addTearDown(provider.dispose);
      for (final e in entries) {
        await tester.runAsync(() => provider.blockedLog.add(e));
      }
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: const MaterialApp(home: BlockedLogScreen()),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      return provider;
    }

    testWidgets('shows the empty state', (tester) async {
      await pump(tester, []);
      expect(find.text('Nothing blocked'), findsOneWidget);
    });

    testWidgets('lists entries with reason chips', (tester) async {
      await pump(tester, [
        entry('1'),
        entry('2', pkg: 'com.x', reason: BlockedReason.excludedApp),
      ]);
      expect(find.text('title 1'), findsOneWidget);
      expect(find.text('Rule: No promos'), findsOneWidget);
      expect(find.text('App excluded'), findsOneWidget);
      expect(find.text('Restore'), findsNWidgets(2));
      expect(find.text('Stop blocking'), findsNWidgets(2));
    });

    testWidgets('restore removes the entry', (tester) async {
      final provider = await pump(tester, [entry('1')]);
      await tester.tap(find.text('Restore'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Nothing blocked'), findsOneWidget);
      final left = await tester.runAsync(() => provider.blockedLog.load());
      expect(left, isEmpty);
    });

    testWidgets('clear log asks first', (tester) async {
      final provider = await pump(tester, [entry('1')]);
      await tester.tap(find.byTooltip('Clear log'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('title 1'), findsOneWidget);

      await tester.tap(find.byTooltip('Clear log'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.widgetWithText(FilledButton, 'Clear log'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Nothing blocked'), findsOneWidget);
      final left = await tester.runAsync(() => provider.blockedLog.load());
      expect(left, isEmpty);
    });
  });
}

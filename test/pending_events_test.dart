import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('notification_capture');
  final now = DateTime(2026, 1, 10, 12);
  final calls = <String>[];
  setUp(calls.clear);

  Map<String, dynamic> event(
    String method,
    String key,
    DateTime at, {
    int seq = 1,
  }) => {
    'method': method,
    'packageName': 'com.example',
    'appName': 'Example',
    'title': 't $key',
    'body': 'b',
    'id': 1,
    'key': key,
    'timestamp': at.millisecondsSinceEpoch,
    'fromQueue': true,
    'seq': seq,
  };

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('replays queued events in order and drops old ones', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'ackPendingEvents') return null;
          return {
            'ready': false,
            'events': [
              event(
                'onNotificationReceived',
                'old',
                now.subtract(const Duration(days: 2)),
                seq: 10,
              ),
              event(
                'onNotificationReceived',
                'a',
                now.subtract(const Duration(hours: 3)),
                seq: 11,
              ),
              event(
                'onNotificationRemoved',
                'a',
                now.subtract(const Duration(hours: 2)),
                seq: 12,
              ),
              event(
                'onNotificationReceived',
                'b',
                now.subtract(const Duration(hours: 1)),
                seq: 13,
              ),
            ],
          };
        });

    final service = NotificationService();
    final received = <AppNotification>[];
    final sub = service.notificationsStream.listen(received.add);
    final drain = await service.drainPendingEvents(now: now);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(received.map((n) => '${n.key}:${n.isRemoved}').toList(), [
      'a:false',
      'a:true',
      'b:false',
    ]);
    expect(calls, ['drainPendingEvents']);
    expect(drain.count, 3);
    expect(drain.upToSeq, 13);
    expect(drain.ready, isFalse);
    await service.ackPendingEvents(13);
    expect(calls.last, 'ackPendingEvents');
    expect(received.first.timestamp, now.subtract(const Duration(hours: 3)));
  });

  test(
    'an old event the listener already removed from the shade is replayed',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            return {
              'ready': true,
              'events': [
                {
                  ...event(
                    'onNotificationReceived',
                    'gone',
                    now.subtract(const Duration(days: 9)),
                    seq: 5,
                  ),
                  'removedNatively': true,
                },
                event(
                  'onNotificationReceived',
                  'old',
                  now.subtract(const Duration(days: 9)),
                  seq: 6,
                ),
              ],
            };
          });

      final service = NotificationService();
      final received = <AppNotification>[];
      final sub = service.notificationsStream.listen(received.add);
      final drain = await service.drainPendingEvents(now: now);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      // The marked one is its only copy: no age limit. The unmarked one is dropped.
      expect(received.map((n) => n.key).toList(), ['gone']);
      expect(drain.upToSeq, 6);
    },
  );

  test('only this app\'s marked test notification gets through', () async {
    Map<String, dynamic> own(String key, String title, {bool test = false}) => {
      ...event('onNotificationReceived', key, now, seq: 1),
      'packageName': 'in.appkari.notihub',
      'title': title,
      if (test) 'isTestNotification': true,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return {
            'ready': true,
            'events': [
              own('test', 'Test: hello', test: true),
              // Looks like a test by its title, but is not the marked one.
              own('lookalike', 'Test: hello'),
              own('summary', 'Notification Hub Summary'),
              {
                ...own('dev', 'Test', test: true),
                'packageName': 'in.appkari.notihub.dev',
              },
            ],
          };
        });
    final service = NotificationService();
    final received = <AppNotification>[];
    final sub = service.notificationsStream.listen(received.add);
    await service.drainPendingEvents(now: now);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(received.map((n) => n.key).toList(), ['test', 'dev']);
  });

  test('an empty queue does nothing', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => {'events': <dynamic>[], 'ready': true},
        );
    final service = NotificationService();
    final received = <AppNotification>[];
    final sub = service.notificationsStream.listen(received.add);
    await service.drainPendingEvents(now: now);
    await sub.cancel();
    expect(received, isEmpty);
  });

  Future<void> nativeCall(String method, [Object? args]) async {
    final data = const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, args),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(channel.name, data, (_) {});
  }

  test(
    'a live event keeps its queue time and is not judged as a replay',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            return {
              'ready': true,
              'events': [
                {
                  ...event('onNotificationReceived', 'live', now, seq: 5),
                  'live': true,
                  'postTime':
                      now
                          .subtract(const Duration(hours: 5))
                          .millisecondsSinceEpoch,
                },
                {
                  ...event('onNotificationReceived', 'old', now, seq: 6),
                  'postTime':
                      now
                          .subtract(const Duration(hours: 5))
                          .millisecondsSinceEpoch,
                },
              ],
            };
          });
      final service = NotificationService();
      final received = <AppNotification>[];
      final sub = service.notificationsStream.listen(received.add);
      addTearDown(sub.cancel);
      final drain = await service.drainPendingEvents(now: now);
      await pumpEventQueue();
      expect(drain.upToSeq, 6);
      final live = received.firstWhere((n) => n.key == 'live');
      expect(live.fromQueue, isFalse);
      expect(live.timestamp, now);
      final replay = received.firstWhere((n) => n.key == 'old');
      expect(replay.fromQueue, isTrue);
      expect(replay.timestamp, now.subtract(const Duration(hours: 5)));
    },
  );

  test('the native signal is passed on with the icons it carries', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
    final service = NotificationService();
    await service.drainPendingEvents(now: now); // installs the call handler
    final signals = <Map<String, String>>[];
    final sub = service.pendingEventSignals.listen(signals.add);
    addTearDown(sub.cancel);
    await nativeCall('pendingEventsAvailable');
    await nativeCall('pendingEventsAvailable', {
      'icons': {'com.example': 'PNG64'},
    });
    await pumpEventQueue();
    expect(signals, [
      <String, String>{},
      {'com.example': 'PNG64'},
    ]);
  });
}

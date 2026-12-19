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
}

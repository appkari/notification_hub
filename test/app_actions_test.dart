import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:notihub/services/app_actions.dart';

import 'support/logging_service.dart';

void main() {
  late List<String> log;
  late LoggingService service;
  late AppActions actions;

  setUp(() {
    log = [];
    service = LoggingService(log);
    actions = AppActions(
      service: service,
      unpauseCapture: () async => log.add('unpause'),
    );
  });

  test('the open calls pass arguments and answers through', () async {
    expect(await actions.launchApp('p'), isTrue);
    expect(await actions.openAppInfo('p'), isFalse);
    expect(await actions.openAppNotificationSettings('p'), isTrue);
    expect(
      await actions.openChannelNotificationSettings(
        packageName: 'p',
        channelId: 'c',
      ),
      isFalse,
    );
    expect(await actions.executeNotificationAction('k'), isTrue);
    expect(await actions.executeNotificationAction(null), isFalse);
    expect(log, [
      'launchApp p',
      'openAppInfo p',
      'openAppNotificationSettings p',
      'openChannelNotificationSettings p c',
      'executeNotificationAction k',
      'executeNotificationAction null',
    ]);
  });

  test('the test notification un-pauses, starts, then posts', () async {
    await actions.sendTestNotification(title: 'T', body: 'B');
    expect(log, ['unpause', 'startListening', 'sendTest T|B']);
  });

  test('a failure is logged and rethrown without posting', () async {
    service.startError = StateError('no');
    final printed = <String?>[];
    final old = debugPrint;
    debugPrint = (m, {wrapWidth}) => printed.add(m);
    addTearDown(() => debugPrint = old);
    await expectLater(
      actions.sendTestNotification(title: 'T', body: 'B'),
      throwsStateError,
    );
    expect(log, ['unpause', 'startListening']);
    expect(printed, [
      'NotificationProvider: Sending test notification...',
      'NotificationProvider: Error sending test notification: Bad state: no',
    ]);
  });

  test('success logs both lines in order', () async {
    final printed = <String?>[];
    final old = debugPrint;
    debugPrint = (m, {wrapWidth}) => printed.add(m);
    addTearDown(() => debugPrint = old);
    await actions.sendTestNotification(title: 'T', body: 'B');
    expect(printed, [
      'NotificationProvider: Sending test notification...',
      'NotificationProvider: Test notification sent successfully.',
    ]);
  });
}

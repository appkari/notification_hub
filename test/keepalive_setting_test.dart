import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('notification_capture');
  final calls = <MethodCall>[];
  var fail = false;

  setUp(() {
    calls.clear();
    fail = false;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (fail && call.method == 'updateKeepaliveSetting') {
            throw PlatformException(code: 'KEEPALIVE_ERROR', message: 'no');
          }
          return null;
        });
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('turning it off stores false and tells the native side', () async {
    SharedPreferences.setMockInitialValues({});
    await NotificationService().updateKeepaliveSetting(false);
    expect(NotificationService().keepaliveEnabled, isFalse);
    expect((calls.single.arguments as Map)['enabled'], isFalse);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        NotificationService.keepaliveKey,
      ),
      isFalse,
    );
  });

  Future<void> startUp() async {
    try {
      await NotificationService().initialize();
    } catch (_) {
      // Local notification plugins are not available in unit tests; the
      // keepalive push happens before that step.
    }
  }

  Map<dynamic, dynamic> lastKeepalivePush() =>
      calls.lastWhere((c) => c.method == 'updateKeepaliveSetting').arguments
          as Map;

  test('on start the keepalive is off when nothing is stored', () async {
    final service = NotificationService();
    await service.updateKeepaliveSetting(true);
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    await startUp();
    expect(service.keepaliveEnabled, isFalse);
    expect(lastKeepalivePush()['enabled'], isFalse);
  });

  test('on start the stored keepalive choice is pushed to native', () async {
    final service = NotificationService();
    await service.updateKeepaliveSetting(false);
    calls.clear();
    SharedPreferences.setMockInitialValues({
      NotificationService.keepaliveKey: true,
    });
    await startUp();
    expect(service.keepaliveEnabled, isTrue);
    expect(lastKeepalivePush()['enabled'], isTrue);
  });

  test('turning it on and off reaches the native side and is stored', () async {
    final service = NotificationService();
    await service.updateKeepaliveSetting(true);
    expect(service.keepaliveEnabled, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(NotificationService.keepaliveKey), isTrue);

    await service.updateKeepaliveSetting(false);
    expect(service.keepaliveEnabled, isFalse);
    expect(prefs.getBool(NotificationService.keepaliveKey), isFalse);

    expect(calls.map((c) => c.method), everyElement('updateKeepaliveSetting'));
    expect(calls.map((c) => (c.arguments as Map)['enabled']), [true, false]);
  });

  test('a failed native call keeps the old value and stores nothing', () async {
    final service = NotificationService();
    await service.updateKeepaliveSetting(false);
    fail = true;
    await service.updateKeepaliveSetting(true);
    expect(service.keepaliveEnabled, isFalse);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        NotificationService.keepaliveKey,
      ),
      isFalse,
    );
  });
}

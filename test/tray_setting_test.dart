import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('notification_capture');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('sending the setting never asks the tray to be cleared', () async {
    final service = NotificationService();
    // Start-up sends the stored value again and again; the tray must stay put.
    await service.updateRemoveSystemTraySetting(true);
    await service.updateRemoveSystemTraySetting(true);
    await service.updateRemoveSystemTraySetting(false);
    await service.updateRemoveSystemTraySetting(true);

    expect(
      calls.map((c) => c.method),
      everyElement('updateRemoveSystemTraySetting'),
    );
    expect(calls.map((c) => (c.arguments as Map)['remove']), [
      true,
      true,
      false,
      true,
    ]);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        'removeSystemTrayNotification',
      ),
      isTrue,
    );
  });
}

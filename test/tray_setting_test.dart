import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/services/notification_service.dart';
import 'package:notihub/services/rule_engine.dart';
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

  const hide = StoredRule(
    id: '1',
    rule: Rule(name: 'hide', action: RuleAction.ignore, packages: ['com.a']),
  );

  test('the enabled hide rules are sent to the native side', () async {
    await NotificationService().syncIgnoreRulesToNative([
      hide,
      hide.copyWith(enabled: false),
    ]);

    expect(calls.single.method, 'updateIgnoreRules');
    final sent = (calls.single.arguments as Map)['rules'] as String;
    expect(sent, NotificationService.mirroredIgnoreRulesJson([hide]));
    expect(sent, contains('"packages":["com.a"]'));
  });

  test('the result says whether the native side read the rules', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => false);
    expect(
      await NotificationService().syncIgnoreRulesToNative([hide]),
      isFalse,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => true);
    expect(await NotificationService().syncIgnoreRulesToNative([hide]), isTrue);
  });

  test('the rules are marked pending through the channel', () async {
    await NotificationService().markIgnoreRulesPending();
    expect(calls.single.method, 'markIgnoreRulesPending');
  });

  test('a failing native call is swallowed', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'x');
        });
    expect(
      await NotificationService().syncIgnoreRulesToNative([hide]),
      isFalse,
    );
    await NotificationService().markIgnoreRulesPending();
  });
}

import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore;

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  late FakeService service;
  late NotificationProvider p;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = FakeService();
    p = NotificationProvider(
      store: MemStore(),
      notificationService: service,
      iconCacheService: FakeIcons(),
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
    );
    addTearDown(p.dispose);
  });

  const hide = Rule(
    name: 'hide',
    action: RuleAction.ignore,
    packages: ['com.a'],
  );

  test('the rules reach the native side when they are loaded', () async {
    await p.loadRulesForTest();
    expect(service.mirroredRules, [isEmpty]);
  });

  test(
    'a new, a switched-off and a removed rule are each handed over',
    () async {
      await p.addRule(hide);
      final id = p.rules.single.id;
      await p.setRuleEnabled(id, false);
      await p.removeRule(id);

      expect(
        service.mirroredRules.map((l) => l.map((r) => r.enabled).toList()),
        [
          [true],
          [false],
          <bool>[],
        ],
      );
    },
  );
}

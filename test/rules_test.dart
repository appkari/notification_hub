import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/screens/rules_screen.dart';
import 'package:notihub/services/ai_rule_client.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/services/rule_engine.dart';
import 'package:notihub/services/rule_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppNotification note({
  String id = '1',
  String app = 'Swiggy',
  String pkg = 'in.swiggy.android',
  String title = '50% off tonight',
  String body = 'Order now',
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: app,
  title: title,
  body: body,
  timestamp: DateTime(2026, 1, 1),
);

Rule rule(Map<String, Object?> json) => Rule.tryParse({'name': 'r', ...json})!;

StoredRule stored(Map<String, Object?> json, {bool enabled = true}) =>
    StoredRule(id: 'x', rule: rule(json), enabled: enabled);

class _Store implements NotificationStore {
  @override
  Future<void> setSaved(String packageName, String id, bool saved) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) async => null;
}

NotificationProvider newProvider() => NotificationProvider(
  autoInitialize: false,
  enableSummaryNotificationUpdates: false,
  store: _Store(),
);

void main() {
  final noon = DateTime(2026, 1, 1, 12);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('evaluateRules', () {
    test('no rules means no outcome', () {
      final o = evaluateRules([], note(), noon);
      expect(o.ignore, isFalse);
      expect(o.snoozeMinutes, isNull);
      expect(o.important, isFalse);
    });

    test('ignore wins over snooze and important', () {
      final o = evaluateRules(
        [
          stored({
            'action': 'important',
            'appNames': ['swiggy'],
          }),
          stored({
            'action': 'snooze',
            'snoozeMinutes': 30,
            'appNames': ['swiggy'],
          }),
          stored({
            'action': 'ignore',
            'appNames': ['swiggy'],
          }),
        ],
        note(),
        noon,
      );
      expect(o.ignore, isTrue);
      expect(o.important, isFalse);
    });

    test('the longest snooze wins and important can combine', () {
      final o = evaluateRules(
        [
          stored({
            'action': 'snooze',
            'snoozeMinutes': 30,
            'appNames': ['swiggy'],
          }),
          stored({
            'action': 'snooze',
            'snoozeMinutes': 120,
            'anyWords': ['off'],
          }),
          stored({
            'action': 'important',
            'anyWords': ['tonight'],
          }),
        ],
        note(),
        noon,
      );
      expect(o.snoozeMinutes, 120);
      expect(o.important, isTrue);
    });

    test('a paused rule does nothing', () {
      final o = evaluateRules(
        [
          stored({
            'action': 'ignore',
            'appNames': ['swiggy'],
          }, enabled: false),
        ],
        note(),
        noon,
      );
      expect(o.ignore, isFalse);
    });

    test('a rule for another app does nothing', () {
      final o = evaluateRules(
        [
          stored({
            'action': 'ignore',
            'appNames': ['zomato'],
          }),
        ],
        note(),
        noon,
      );
      expect(o.ignore, isFalse);
    });
  });

  group('describeRule', () {
    test('says what the rule does', () {
      expect(
        describeRule(
          rule({
            'action': 'ignore',
            'appNames': ['swiggy'],
            'anyWords': ['off'],
            'fromHour': 22,
            'toHour': 7,
          }),
        ),
        'Hide from swiggy, mentioning "off", between 22:00 and 07:00',
      );
      expect(
        describeRule(
          rule({
            'action': 'snooze',
            'snoozeMinutes': 120,
            'appNames': ['slack'],
          }),
        ),
        'Snooze for 120 min from slack',
      );
    });
  });

  group('RuleStore', () {
    test('round-trips and skips bad entries', () async {
      final store = RuleStore();
      await store.save([
        stored({
          'action': 'ignore',
          'appNames': ['a'],
        }),
      ]);
      final loaded = await store.load();
      expect(loaded, hasLength(1));
      expect(loaded.single.rule.appNames, ['a']);

      SharedPreferences.setMockInitialValues({
        'notification_rules_v1': jsonEncode([
          {
            'id': 'a',
            'rule': {'name': 'x', 'action': 'nope'},
          },
          'junk',
          loaded.single.toJson(),
        ]),
      });
      expect(await RuleStore().load(), hasLength(1));
    });

    test('corrupt data loads as no rules', () async {
      SharedPreferences.setMockInitialValues({'notification_rules_v1': '{{'});
      expect(await RuleStore().load(), isEmpty);
    });
  });

  group('AiRuleClient', () {
    AiRuleClient client(int status, String body, {List<String>? sent}) =>
        AiRuleClient(
          post: (url, b) async {
            sent?.add(b);
            return (status, body);
          },
        );

    test('returns a rule and sends only the sentence and app names', () async {
      final sent = <String>[];
      final r = await client(
        200,
        jsonEncode({
          'rule': {
            'name': 'n',
            'action': 'ignore',
            'appNames': ['swiggy'],
          },
        }),
        sent: sent,
      ).createRule('hide swiggy', apps: ['Swiggy']);
      expect(r.appNames, ['swiggy']);
      expect(jsonDecode(sent.single), {
        'text': 'hide swiggy',
        'apps': ['Swiggy'],
      });
    });

    test('a rule with no condition is reported as unclear', () async {
      expect(
        client(
          200,
          jsonEncode({
            'rule': {'name': 'n', 'action': 'ignore'},
          }),
        ).createRule('delete everything'),
        throwsA(
          isA<AiRuleException>().having((e) => e.code, 'code', 'unclear'),
        ),
      );
    });

    test('maps server errors to messages', () async {
      expect(
        client(
          402,
          jsonEncode({'error': 'subscription_required'}),
        ).createRule('x'),
        throwsA(
          isA<AiRuleException>().having(
            (e) => e.message,
            'message',
            contains('premium'),
          ),
        ),
      );
      expect(
        client(502, 'oops').createRule('x'),
        throwsA(isA<AiRuleException>()),
      );
    });

    test('network failure is reported', () async {
      final c = AiRuleClient(post: (_, _) async => throw Exception('down'));
      expect(
        c.createRule('x'),
        throwsA(
          isA<AiRuleException>().having((e) => e.code, 'code', 'network'),
        ),
      );
    });
  });

  group('NotificationProvider rules', () {
    test('an ignore rule keeps a new notification out', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      await p.addRule(
        rule({
          'action': 'ignore',
          'appNames': ['swiggy'],
        }),
      );
      await p.debugIngest(note(id: '1'));
      await p.debugIngest(note(id: '2', app: 'Mail', pkg: 'com.mail'));
      expect(p.notifications.map((n) => n.id), ['2']);
    });

    test('a snooze rule hides it until the time is up', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      await p.addRule(
        rule({
          'action': 'snooze',
          'snoozeMinutes': 30,
          'appNames': ['swiggy'],
        }),
      );
      await p.debugIngest(note(id: '1'));
      expect(p.notifications, isEmpty);
    });

    test('important rule marks matching notifications', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      await p.addRule(
        rule({
          'action': 'important',
          'anyWords': ['tonight'],
        }),
      );
      expect(p.isImportant(note()), isTrue);
      expect(p.isImportant(note(title: 'Hello', body: 'x')), isFalse);
    });

    test('rules can be paused and removed, and they persist', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      await p.addRule(
        rule({
          'action': 'ignore',
          'appNames': ['swiggy'],
        }),
      );
      final id = p.rules.single.id;
      await p.setRuleEnabled(id, false);
      await p.debugIngest(note(id: '1'));
      expect(p.notifications, hasLength(1));
      expect((await RuleStore().load()).single.enabled, isFalse);
      await p.removeRule(id);
      expect(p.rules, isEmpty);
      expect(await RuleStore().load(), isEmpty);
    });
  });

  group('RulesScreen', () {
    testWidgets('creates a rule from a sentence after confirming', (
      tester,
    ) async {
      final p = newProvider();
      addTearDown(p.dispose);
      final client = AiRuleClient(
        post:
            (_, _) async => (
              200,
              jsonEncode({
                'rule': {
                  'name': 'Quiet promos',
                  'action': 'ignore',
                  'appNames': ['swiggy'],
                  'anyWords': ['off'],
                },
              }),
            ),
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: p,
          child: MaterialApp(
            home: RulesScreen(client: client, requirePremium: false),
          ),
        ),
      );
      expect(find.text('No rules yet.'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'hide swiggy promos');
      await tester.tap(find.byTooltip('Create rule'));
      await tester.pumpAndSettle();
      expect(find.text('Quiet promos'), findsOneWidget);
      expect(find.text('Save rule'), findsOneWidget);

      await tester.tap(find.text('Save rule'));
      await tester.pumpAndSettle();
      expect(p.rules, hasLength(1));
      expect(find.text('Hide from swiggy, mentioning "off"'), findsOneWidget);
    });

    testWidgets('shows the error and saves nothing when the server fails', (
      tester,
    ) async {
      final p = newProvider();
      addTearDown(p.dispose);
      final client = AiRuleClient(post: (_, _) async => (502, 'no'));
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: p,
          child: MaterialApp(
            home: RulesScreen(client: client, requirePremium: false),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'anything');
      await tester.tap(find.byTooltip('Create rule'));
      await tester.pumpAndSettle();
      expect(find.textContaining('could not make that rule'), findsOneWidget);
      expect(p.rules, isEmpty);
    });
  });

  group('provider bug fixes', () {
    test('home list shows more than 20 saved notifications', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      for (var i = 0; i < 30; i++) {
        await p.debugIngest(note(id: '$i', pkg: 'com.p$i', app: 'App$i'));
      }
      final shown = p.getNotificationsByApp().values.expand((e) => e).length;
      expect(shown, 30);
    });

    test('a finished snooze key does not hide a later notification', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      await p.addRule(
        rule({
          'action': 'snooze',
          'snoozeMinutes': 60,
          'anyWords': ['sale'],
        }),
      );
      await p.debugIngest(note(id: '1', title: 'Big sale'));
      expect(p.notifications, isEmpty);
      await p.removeNotification('1', packageName: 'in.swiggy.android');
      await p.debugIngest(note(id: '1', title: 'Order shipped', body: 'x'));
      expect(p.notifications.map((n) => n.title), ['Order shipped']);
    });

    test('rule limit is enforced instead of dropping rules later', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      for (var i = 0; i < RuleStore.maxRules; i++) {
        expect(
          await p.addRule(
            rule({
              'action': 'ignore',
              'anyWords': ['w$i'],
            }),
          ),
          isTrue,
        );
      }
      expect(
        await p.addRule(
          rule({
            'action': 'ignore',
            'anyWords': ['x'],
          }),
        ),
        isFalse,
      );
      expect(p.rules, hasLength(RuleStore.maxRules));
    });
  });
}

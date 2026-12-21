import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/services/notification_service.dart';
import 'package:notihub/services/rule_engine.dart';

// The vectors are shared with the Kotlin test (IgnoreRulesTest), which checks the
// port of this matcher that the Android listener uses while the app is closed.
// If the two ever disagree on a vector, one of the tests fails.
Map<String, dynamic> _vectors() =>
    jsonDecode(
          File('test/fixtures/ignore_rule_vectors.json').readAsStringSync(),
        )
        as Map<String, dynamic>;

AppNotification _post(Map<String, dynamic> n) => AppNotification(
  id: '1',
  packageName: n['packageName'] as String,
  appName: n['appName'] as String,
  title: n['title'] as String,
  body: n['body'] as String,
  channelId: n['channelId'] as String?,
  channelName: n['channelName'] as String?,
  timestamp: DateTime(2026, 1, 1),
);

List<StoredRule> _rules(Object? raw) => [
  for (final e in raw as List<dynamic>)
    StoredRule.tryParse(e) ?? (throw StateError('invalid rule in vector: $e')),
];

void main() {
  final vectors = _vectors();
  final cases =
      (vectors['cases'] as List<dynamic>).cast<Map<String, dynamic>>();

  group('hide-rule vectors', () {
    for (final c in cases) {
      test(c['name'] as String, () {
        final rules = _rules(c['rules']);
        final hour = c['hour'] as int;
        final at = DateTime(2026, 1, 1, hour, 30);
        final post = _post(c['notification'] as Map<String, dynamic>);

        final got = evaluateRules(rules, post, at).ignore;
        // Text the Android side refuses to judge has no expected answer.
        if (c['nativeJudgeable'] == false) {
          expect(c.containsKey('ignored'), isFalse);
        } else {
          expect(got, c['ignored']);
        }

        // What is mirrored to Android must decide the same: the enabled hide
        // rules, written as stored rules and read back.
        final mirrored = _rules(
          jsonDecode(NotificationService.mirroredIgnoreRulesJson(rules)),
        );
        expect(evaluateRules(mirrored, post, at).ignore, got);
      });
    }
  });

  group('invalid rule vectors', () {
    final invalid =
        (vectors['invalidRules'] as List<dynamic>).cast<Map<String, dynamic>>();
    for (final v in invalid) {
      test(v['name'] as String, () {
        expect(StoredRule.tryParse(v['entry']), isNull);
      });
    }
  });

  test('the vectors cover both outcomes', () {
    expect(cases.where((c) => c['ignored'] == true), isNotEmpty);
    expect(cases.where((c) => c['ignored'] == false), isNotEmpty);
  });

  group('mirrored rules', () {
    test('only enabled hide rules are sent', () {
      final rules = _rules([
        {
          'id': 'a',
          'rule': {
            'name': 'hide',
            'action': 'ignore',
            'packages': ['x'],
          },
        },
        {
          'id': 'b',
          'enabled': false,
          'rule': {
            'name': 'off',
            'action': 'ignore',
            'packages': ['x'],
          },
        },
        {
          'id': 'c',
          'rule': {
            'name': 'snz',
            'action': 'snooze',
            'snoozeMinutes': 5,
            'packages': ['x'],
          },
        },
        {
          'id': 'd',
          'rule': {
            'name': 'imp',
            'action': 'important',
            'packages': ['x'],
          },
        },
      ]);
      final sent =
          jsonDecode(NotificationService.mirroredIgnoreRulesJson(rules))
              as List<dynamic>;
      expect(sent.map((e) => (e as Map)['id']), ['a']);
    });

    test('no rules is an empty list, which native reads as "none"', () {
      expect(NotificationService.mirroredIgnoreRulesJson(const []), '[]');
    });
  });
}

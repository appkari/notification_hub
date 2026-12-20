import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';

AppNotification note({
  String app = 'Swiggy',
  String pkg = 'in.swiggy.android',
  String title = '50% off tonight',
  String body = 'Order now',
  String? channel = 'Promotions',
}) => AppNotification(
  id: '1',
  packageName: pkg,
  appName: app,
  title: title,
  body: body,
  timestamp: DateTime(2026, 1, 1),
  channelName: channel,
  channelId: channel,
);

void main() {
  group('Rule.tryParse', () {
    test('refuses an hour window whose two hours are equal', () {
      Map<String, Object?> json(int f, int t) => {
        'name': 'Window',
        'action': 'ignore',
        'fromHour': f,
        'toHour': t,
      };
      expect(Rule.tryParse(json(22, 22)), isNull);
      expect(Rule.tryParse(json(0, 0)), isNull);
      expect(Rule.tryParse(json(22, 7)), isNotNull);
      expect(Rule.tryParse(json(7, 22)), isNotNull);
    });

    test('accepts a valid rule and round-trips it', () {
      final r =
          Rule.tryParse({
            'name': 'Quiet promos',
            'action': 'ignore',
            'appNames': ['Swiggy'],
            'anyWords': ['off', 'sale'],
          })!;
      expect(r.action, RuleAction.ignore);
      expect(r.appNames, ['swiggy']);
      expect(Rule.tryParse(r.toJson())!.toJson(), r.toJson());
    });

    test('rejects bad input', () {
      expect(Rule.tryParse(null), isNull);
      expect(Rule.tryParse('x'), isNull);
      expect(Rule.tryParse({'name': 'a', 'action': 'delete_all'}), isNull);
      expect(
        Rule.tryParse({'name': 'a', 'action': 'ignore', 'anyWords': 'sale'}),
        isNull,
      );
    });

    test('rejects a rule with no condition', () {
      expect(Rule.tryParse({'name': 'All', 'action': 'ignore'}), isNull);
    });

    test('snooze needs minutes in range', () {
      Map<String, Object?> s(Object? m) => {
        'name': 'n',
        'action': 'snooze',
        'anyWords': ['x'],
        'snoozeMinutes': m,
      };
      expect(Rule.tryParse(s(30)), isNotNull);
      expect(Rule.tryParse(s(0)), isNull);
      expect(Rule.tryParse(s(100000)), isNull);
      expect(Rule.tryParse(s(null)), isNull);
    });

    test('hour range needs both ends, 0 to 23', () {
      Map<String, Object?> h(Object? f, Object? t) => {
        'name': 'n',
        'action': 'ignore',
        'fromHour': f,
        'toHour': t,
      };
      expect(Rule.tryParse(h(22, 7)), isNotNull);
      expect(Rule.tryParse(h(22, null)), isNull);
      expect(Rule.tryParse(h(24, 7)), isNull);
    });
  });

  group('Rule.matches', () {
    final promo =
        Rule.tryParse({
          'name': 'p',
          'action': 'ignore',
          'appNames': ['swiggy'],
          'anyWords': ['off', 'sale'],
          'notWords': ['delivered'],
        })!;
    final now = DateTime(2026, 1, 1, 12);

    test('matches app and words', () {
      expect(promo.matches(note(), now), isTrue);
    });

    test('other app or missing words do not match', () {
      expect(promo.matches(note(app: 'Zomato'), now), isFalse);
      expect(promo.matches(note(title: 'Hello', body: 'x'), now), isFalse);
    });

    test('notWords blocks a match', () {
      expect(promo.matches(note(body: '50% off, delivered'), now), isFalse);
    });

    test('hour range wraps past midnight', () {
      final night =
          Rule.tryParse({
            'name': 'n',
            'action': 'ignore',
            'fromHour': 22,
            'toHour': 7,
          })!;
      expect(night.matches(note(), DateTime(2026, 1, 1, 23)), isTrue);
      expect(night.matches(note(), DateTime(2026, 1, 1, 3)), isTrue);
      expect(night.matches(note(), DateTime(2026, 1, 1, 12)), isFalse);
    });

    test('package match is exact', () {
      final r =
          Rule.tryParse({
            'name': 'p',
            'action': 'important',
            'packages': ['in.swiggy.android'],
          })!;
      expect(r.matches(note(), now), isTrue);
      expect(r.matches(note(pkg: 'in.swiggy.android.beta'), now), isFalse);
    });
  });
}

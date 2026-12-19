import 'dart:convert' show jsonDecode;

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart' show AppNotification;
import 'package:notihub/services/home_widget_sync.dart' show HomeWidgetSync;
import 'package:notihub/utils/widget_summary.dart' show WidgetSummary;

AppNotification n(
  String id,
  int minute, {
  String app = 'Bank',
  String title = 'Your OTP is 1234',
  bool removed = false,
}) => AppNotification(
  id: id,
  packageName: 'pkg.$app',
  appName: app,
  title: title,
  body: 'secret body',
  timestamp: DateTime(2026, 1, 1, 10, minute),
  isRemoved: removed,
);

void main() {
  group('WidgetSummary.from', () {
    test('count only by default: no items, no text', () {
      final s = WidgetSummary.from([n('1', 1), n('2', 2)], showItems: false);
      expect(s.count, 2);
      expect(s.items, isEmpty);
      expect(s.encode(), isNot(contains('OTP')));
      expect(s.encode(), isNot(contains('Bank')));
    });

    test('opt-in lists latest items, newest first, capped at 3', () {
      final s = WidgetSummary.from([
        n('1', 1, title: 'a'),
        n('2', 4, title: 'd'),
        n('3', 2, title: 'b'),
        n('4', 3, title: 'c'),
      ], showItems: true);
      expect(s.count, 4);
      expect([for (final i in s.items) i.title], ['d', 'c', 'b']);
    });

    test('removed notifications are not counted or listed', () {
      final s = WidgetSummary.from([
        n('1', 1),
        n('2', 2, removed: true, title: 'gone'),
      ], showItems: true);
      expect(s.count, 1);
      expect(s.encode(), isNot(contains('gone')));
    });

    test('empty list', () {
      final s = WidgetSummary.from(const [], showItems: true);
      expect(s.count, 0);
      expect(s.items, isEmpty);
    });

    test('long text is clipped and whitespace collapsed', () {
      final s = WidgetSummary.from([
        n('1', 1, title: 'x' * 200),
        n('2', 0, title: 'a\n  b'),
      ], showItems: true);
      expect(s.items.first.title.length, WidgetSummary.maxTextLength);
      expect(s.items.last.title, 'a b');
    });

    test('json shape', () {
      final s = WidgetSummary.from([n('1', 1)], showItems: true);
      final j = jsonDecode(s.encode()) as Map<String, dynamic>;
      expect(j['count'], 1);
      expect(j['items'], [
        {'app': 'Bank', 'title': 'Your OTP is 1234'},
      ]);
    });

    test('equality', () {
      expect(
        WidgetSummary.from([n('1', 1)], showItems: true),
        WidgetSummary.from([n('9', 1)], showItems: true),
      );
    });
  });

  group('HomeWidgetSync', () {
    test('debounces and sends only the last summary', () async {
      final sent = <String>[];
      final sync = HomeWidgetSync(
        send: (j) async => sent.add(j),
        delay: const Duration(milliseconds: 20),
      );
      sync.schedule(const WidgetSummary(count: 1));
      sync.schedule(const WidgetSummary(count: 2));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(sent, hasLength(1));
      expect(jsonDecode(sent.single)['count'], 2);
      sync.dispose();
    });

    test('skips an unchanged summary and survives send errors', () async {
      var calls = 0;
      final sync = HomeWidgetSync(
        send: (j) async {
          calls++;
          if (calls == 1) throw Exception('no channel');
        },
        delay: const Duration(milliseconds: 5),
      );
      sync.schedule(const WidgetSummary(count: 1));
      await sync.flush();
      expect(calls, 1);
      // First send failed, so the same summary is retried.
      sync.schedule(const WidgetSummary(count: 1));
      await sync.flush();
      expect(calls, 2);
      sync.schedule(const WidgetSummary(count: 1));
      await sync.flush();
      expect(calls, 2);
      sync.dispose();
    });
  });
}

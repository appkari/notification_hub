import 'dart:convert' show jsonDecode;

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart' show AppNotification;
import 'package:notihub/services/home_widget_sync.dart' show HomeWidgetSync;
import 'package:notihub/services/summary_sync.dart';

AppNotification n(
  String id,
  String pkg,
  int minute, {
  bool removed = false,
  String title = 't',
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: title,
  body: 'b',
  timestamp: DateTime(2026, 1, 1, 10, minute),
  isRemoved: removed,
);

class _Rig {
  _Rig({
    List<AppNotification> items = const [],
    bool enabled = true,
    this.disposed = false,
  }) : items = List.of(items) {
    widget = HomeWidgetSync(
      send: (json) async => sent.add(json),
      delay: Duration.zero,
    );
    sync = SummarySync(
      widgetSync: widget,
      visible: () => this.items,
      updateSummaryNotification: ({required count, required packages}) async {
        calls.add((count, packages));
      },
      isDisposed: () => disposed,
      summaryNotificationEnabled: enabled,
    );
  }

  List<AppNotification> items;
  bool disposed;
  late final HomeWidgetSync widget;
  late final SummarySync sync;
  final sent = <String>[];
  final calls = <(int, List<String>)>[];
}

void main() {
  test('updatePersistentSummary: count, packages newest first, no dupes', () {
    final r = _Rig(
      items: [
        n('1', 'a', 1),
        n('2', 'b', 5),
        n('3', 'a', 3),
        n('4', 'c', 9, removed: true),
      ],
    );
    r.sync.updatePersistentSummary();
    expect(r.calls, hasLength(1));
    expect(r.calls.single.$1, 3);
    expect(r.calls.single.$2, ['b', 'a']);
  });

  test('packages are capped at 8, count is not', () {
    final r = _Rig(items: [for (var i = 0; i < 10; i++) n('$i', 'p$i', i)]);
    r.sync.updatePersistentSummary();
    expect(r.calls.single.$1, 10);
    expect(r.calls.single.$2, [for (var i = 9; i > 1; i--) 'p$i']);
  });

  test('disabled or disposed: nothing goes out, widget not touched', () async {
    final off = _Rig(items: [n('1', 'a', 1)], enabled: false);
    off.sync.updatePersistentSummary();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(off.calls, isEmpty);
    expect(off.sent, isEmpty);

    final dead = _Rig(items: [n('1', 'a', 1)], disposed: true);
    dead.sync.updatePersistentSummary();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(dead.calls, isEmpty);
    expect(dead.sent, isEmpty);
  });

  test('updatePersistentSummary also queues the widget', () async {
    final r = _Rig(items: [n('1', 'a', 1), n('2', 'a', 2)]);
    r.sync.updatePersistentSummary();
    await r.sync.flushWidget();
    expect(r.sent, hasLength(1));
    final j = jsonDecode(r.sent.single) as Map<String, dynamic>;
    expect(j['showItems'], false);
  });

  test(
    'updateHomeWidget: count only by default, items when opted in',
    () async {
      final r = _Rig(
        items: [n('1', 'a', 1, title: 'x'), n('2', 'a', 2, title: 'y')],
      );
      r.sync.updateHomeWidget();
      await r.sync.flushWidget();
      expect(r.sent.single, isNot(contains('"x"')));
      expect(jsonDecode(r.sent.single)['showItems'], false);

      r.sync.widgetShowItems = true;
      r.sync.updateHomeWidget();
      await r.sync.flushWidget();
      expect(r.sent, hasLength(2));
      final j = jsonDecode(r.sent.last) as Map<String, dynamic>;
      expect(j['showItems'], true);
      expect(r.sent.last, contains('"y"'));
      expect(r.calls, isEmpty);
    },
  );

  test(
    'widget reads the list at call time and skips unchanged sends',
    () async {
      final r = _Rig(items: [n('1', 'a', 1)]);
      r.sync.updateHomeWidget();
      await r.sync.flushWidget();
      r.sync.updateHomeWidget();
      await r.sync.flushWidget();
      expect(r.sent, hasLength(1));
      r.items = [n('1', 'a', 1), n('2', 'a', 2)];
      r.sync.updateHomeWidget();
      await r.sync.flushWidget();
      expect(r.sent, hasLength(2));
      expect(jsonDecode(r.sent.last)['count'], 2);
    },
  );

  test('dispose stops the widget sync', () async {
    final r = _Rig(items: [n('1', 'a', 1)]);
    r.sync.dispose();
    r.sync.updateHomeWidget();
    await r.sync.flushWidget();
    expect(r.sent, isEmpty);
  });
}

import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/utils/quiet_hours.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore;

const _overnight = QuietHoursConfig(
  enabled: true,
  startMinute: 22 * 60,
  endMinute: 7 * 60,
);

AppNotification _n(
  String id, {
  String pkg = 'com.promo',
  String title = 'Sale',
  required DateTime at,
  bool fromQueue = false,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: title,
  body: 'body $id',
  timestamp: at,
  fromQueue: fromQueue,
);

class _H {
  _H(this.now) {
    provider = NotificationProvider(
      notificationService: service,
      iconCacheService: FakeIcons(),
      store: store,
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
      clock: () => now,
    );
  }
  DateTime now;
  final service = FakeService();
  final store = MemStore();
  late final NotificationProvider provider;

  Future<void> post(AppNotification n) => provider.debugIngest(n);
  List<String> get visible => [for (final n in provider.notifications) n.id];
  List<String> get held => [for (final n in provider.heldNotifications) n.id];
}

/// Quiet hours on, "com.promo" low priority.
Future<_H> _armed(DateTime now) async {
  final h = _H(now);
  await h.provider.setQuietHours(_overnight);
  await h.provider.setLowPriority('com.promo', true);
  return h;
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final night = DateTime(2026, 1, 5, 23);
  final morning = DateTime(2026, 1, 6, 7, 1);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('folding a held repeat', () {
    test('the folded row stays held and leaves no old entry', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      AppNotification same(String id) =>
          _n(id, at: night).copyWith(title: 'Sale', body: 'same text');
      await h.post(same('1'));
      await h.post(same('2'));
      expect(h.visible, isEmpty);
      expect(h.held, ['2']);
      expect(h.provider.heldNotifications, hasLength(1));
      // The hold moved to the folded row's key: the old key is not kept.
      final keys = h.provider.heldKeysForTest;
      expect(keys, hasLength(1));
      expect(keys.single, startsWith('com.promo|2#'));
      expect(keys.any((k) => k.startsWith('com.promo|1#')), isFalse);
      // One hold only: the wake time is the end of the window.
      expect(h.provider.digestReleaseAt, isNotNull);
    });
  });

  group('dismissing a held row', () {
    test('clears its hold and folded tray keys', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      AppNotification same(String id, String key) => _n(
        id,
        at: night,
      ).copyWith(title: 'Sale', body: 'same text', key: key);
      await h.post(same('1', 'k1'));
      await h.post(same('2', 'k2'));
      expect(h.provider.heldKeysForTest, hasLength(1));
      expect(h.provider.foldedTrayKeysForTest, hasLength(1));
      await h.provider.removeNotification('2', packageName: 'com.promo');
      expect(h.provider.heldKeysForTest, isEmpty);
      expect(h.provider.foldedTrayKeysForTest, isEmpty);
      expect(h.provider.digestReleaseAt, isNull);
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('quiet_hours_held_until_v1') ?? '{}';
      expect(saved, '{}');
    });
  });

  group('feature off changes nothing', () {
    test('default: low priority marks alone hold nothing', () async {
      final h = _H(night);
      addTearDown(h.provider.dispose);
      await h.provider.setLowPriority('com.promo', true);
      await h.post(_n('1', at: night));
      expect(h.visible, ['1']);
      expect(h.held, isEmpty);
      expect(h.provider.heldNotifications, isEmpty);
      expect(h.provider.digestSummary.count, 0);
      expect(h.provider.digestReleaseAt, isNull);
      expect(h.provider.quietHours.enabled, isFalse);
    });

    test('turned on but no app marked: nothing held', () async {
      final h = _H(night);
      addTearDown(h.provider.dispose);
      await h.provider.setQuietHours(_overnight);
      await h.post(_n('1', at: night));
      expect(h.visible, ['1']);
      expect(h.held, isEmpty);
    });
  });

  group('holding', () {
    test('a low-priority app is held in the window, still stored', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: night));
      await h.post(_n('2', pkg: 'com.chat', title: 'Hi', at: night));
      expect(h.visible, ['2']);
      expect(h.held, ['1']);
      expect(
        h.store.active.keys,
        unorderedEquals(['com.promo|1', 'com.chat|2']),
      );
      expect(h.provider.digestSummary.count, 1);
      expect(h.provider.digestReleaseAt, DateTime(2026, 1, 6, 7));
    });

    test('held items stay exportable and in the saved total', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: night));
      expect(h.provider.exportableNotifications.map((n) => n.id), ['1']);
    });

    test('outside the window nothing is held', () async {
      final noon = DateTime(2026, 1, 5, 12);
      final h = await _armed(noon);
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: noon));
      expect(h.visible, ['1']);
      expect(h.held, isEmpty);
    });

    test('an Important rule is never held', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      await h.provider.addRule(
        Rule.tryParse({
          'name': 'otp',
          'action': 'important',
          'anyWords': ['otp'],
        })!,
      );
      await h.post(_n('1', title: 'Your OTP is 1', at: night));
      await h.post(_n('2', title: 'Sale', at: night));
      expect(h.visible, ['1']);
      expect(h.held, ['2']);
    });

    test('several held items make one summary', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      for (var i = 0; i < 3; i++) {
        await h.post(_n('$i', at: night));
      }
      await h.post(_n('9', pkg: 'com.other', at: night));
      await h.provider.setLowPriority('com.other', true);
      await h.post(_n('10', pkg: 'com.other', at: night));
      final s = h.provider.digestSummary;
      expect(s.count, 4);
      expect(s.apps.map((a) => a.count), [3, 1]);
    });

    test('an update after the window ended is not held', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: night));
      expect(h.held, ['1']);
      h.now = morning;
      await h.post(_n('1', title: 'Sale v2', at: morning));
      expect(h.visible, ['1']);
      expect(h.held, isEmpty);
    });

    test('a post replayed from the queue is judged by its post time', () async {
      // Posted 23:00 while the app was closed, replayed at 08:00: not held,
      // its window is over.
      final h = await _armed(DateTime(2026, 1, 6, 8));
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: night, fromQueue: true));
      expect(h.visible, ['1']);
      expect(h.held, isEmpty);
      // Posted 06:00, replayed 06:30: still inside the window.
      h.now = DateTime(2026, 1, 6, 6, 30);
      await h.post(_n('2', at: DateTime(2026, 1, 6, 6), fromQueue: true));
      expect(h.held, ['2']);
    });

    test('a timestamp in the future does not extend a hold', () async {
      final h = await _armed(DateTime(2026, 1, 5, 12));
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: DateTime(2026, 1, 5, 23)));
      expect(h.held, isEmpty);
    });
  });

  group('release', () {
    test('items return when the window ends, with no call needed', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: night));
      expect(h.visible, isEmpty);
      h.now = DateTime(2026, 1, 6, 6, 59);
      expect(h.visible, isEmpty);
      h.now = DateTime(2026, 1, 6, 7);
      expect(h.visible, ['1']);
      expect(h.held, isEmpty);
    });

    test('Move to inbox now releases everything, deletes nothing', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: night));
      await h.post(_n('2', at: night));
      await h.provider.releaseHeld();
      expect(h.visible.toSet(), {'1', '2'});
      expect(h.held, isEmpty);
      expect(h.store.active, hasLength(2));
    });

    test('turning the feature off releases everything', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: night));
      await h.provider.setQuietHours(_overnight.copyWith(enabled: false));
      expect(h.visible, ['1']);
      expect(h.held, isEmpty);
    });

    test('unmarking an app releases only that app', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      await h.provider.setLowPriority('com.other', true);
      await h.post(_n('1', at: night));
      await h.post(_n('2', pkg: 'com.other', at: night));
      await h.provider.setLowPriority('com.promo', false);
      expect(h.visible, ['1']);
      expect(h.held, ['2']);
    });

    test('clear all does not clear held items', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: night));
      await h.post(_n('2', pkg: 'com.chat', at: night));
      await h.provider.clearAllNotifications();
      expect(h.visible, isEmpty);
      expect(h.held, ['1']);
      expect(
        h.provider.exportableNotifications.map((n) => n.id),
        contains('1'),
      );
    });
  });

  group('persistence and fail-safe', () {
    test('settings and held list survive a restart', () async {
      final h = await _armed(night);
      await h.post(_n('1', at: night));
      h.provider.dispose();

      final h2 = _H(night);
      addTearDown(h2.provider.dispose);
      await h2.provider.testInitialize();
      expect(h2.provider.quietHours, _overnight);
      expect(h2.provider.lowPriorityApps, {'com.promo'});
      // The notification itself comes back from the store.
      h2.store.active.addAll(h.store.active);
      await h2.provider.loadNotifications();
      expect(h2.held, ['1']);
      expect(h2.visible, isEmpty);
    });

    test('unreadable settings hold nothing and say so', () async {
      SharedPreferences.setMockInitialValues({
        QuietHoursConfig.enabledKey: true,
        QuietHoursConfig.startKey: 'late',
        'quiet_hours_low_priority_apps': ['com.promo'],
      });
      final h = _H(night);
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      expect(h.provider.quietHoursUnreadable, isTrue);
      expect(h.provider.quietHours.enabled, isFalse);
      await h.post(_n('1', at: night));
      expect(h.visible, ['1']);
      expect(h.held, isEmpty);
    });

    test('unreadable settings release a persisted hold', () async {
      final h = await _armed(night);
      addTearDown(h.provider.dispose);
      await h.post(_n('1', at: night));
      expect(h.held, ['1']);
      // The settings get damaged while the hold is saved.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(QuietHoursConfig.startKey, 'late');
      final h2 = _H(night);
      addTearDown(h2.provider.dispose);
      h2.store.active.addAll(h.store.active);
      await h2.provider.testInitialize();
      await h2.provider.loadNotifications();
      expect(h2.provider.quietHoursUnreadable, isTrue);
      expect(h2.held, isEmpty);
      expect(h2.visible, ['1']);
    });

    test('a corrupt held list holds nothing', () async {
      SharedPreferences.setMockInitialValues({
        'quiet_hours_held_until_v1': '{not json',
      });
      final h = _H(night);
      addTearDown(h.provider.dispose);
      await h.provider.testInitialize();
      expect(h.provider.heldNotifications, isEmpty);
    });

    test('an invalid config is refused', () async {
      final h = _H(night);
      addTearDown(h.provider.dispose);
      await h.provider.setQuietHours(
        const QuietHoursConfig(enabled: true, startMinute: 5000),
      );
      expect(h.provider.quietHours.enabled, isFalse);
    });
  });
}

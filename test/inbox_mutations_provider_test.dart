import 'package:flutter/foundation.dart' show DebugPrintCallback, debugPrint;
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/utils/quiet_hours.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore;

const _overnight = QuietHoursConfig(
  enabled: true,
  startMinute: 22 * 60,
  endMinute: 7 * 60,
);

AppNotification _n(String id, String pkg, DateTime at) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: 'T$id',
  body: 'body $id',
  timestamp: at,
);

/// Counts calls to the two reloads, to see that InboxMutations reaches them
/// through the provider (so an override is used).
class _Spy extends NotificationProvider {
  _Spy({required super.store, required super.clock})
    : super(
        notificationService: FakeService(),
        iconCacheService: FakeIcons(),
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
      );
  int notificationLoads = 0;
  int historyLoads = 0;

  @override
  Future<void> loadNotifications() {
    notificationLoads++;
    return super.loadNotifications();
  }

  @override
  Future<void> loadHistory() {
    historyLoads++;
    return super.loadHistory();
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final night = DateTime(2026, 1, 5, 23);
  late DebugPrintCallback originalDebugPrint;
  late List<String> printed;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    originalDebugPrint = debugPrint;
    printed = [];
    debugPrint = (String? m, {int? wrapWidth}) => printed.add(m ?? '');
  });
  tearDown(() => debugPrint = originalDebugPrint);

  test(
    'clearAll leaves a held row in place and archives only the visible one',
    () async {
      final store = MemStore();
      final p = _Spy(store: store, clock: () => night);
      addTearDown(p.dispose);
      await p.setQuietHours(_overnight);
      await p.setLowPriority('com.promo', true);
      await p.debugIngest(_n('held', 'com.promo', night));
      await p.debugIngest(_n('shown', 'com.other', night));
      expect(p.heldNotifications.map((n) => n.id), ['held']);
      expect(p.notifications.map((n) => n.id), ['shown']);

      final cleared = await p.clearAllNotifications();

      expect(cleared.map((n) => n.id), ['shown']);
      expect(p.notifications, isEmpty);
      expect(p.heldNotifications.map((n) => n.id), ['held']);
      expect(store.active.keys.single, startsWith('com.promo|held'));
      expect(store.history.keys.single, startsWith('com.other|shown'));
      expect(
        printed,
        contains('NotificationProvider: Clearing all notifications...'),
      );
    },
  );

  test(
    'undo goes through the provider loads, so overrides are called',
    () async {
      final store = MemStore();
      final p = _Spy(store: store, clock: () => night);
      addTearDown(p.dispose);
      await p.debugIngest(_n('1', 'com.a', night));
      await p.debugIngest(_n('2', 'com.a', night));
      final removed = await p.dismissMany([('com.a', '1'), ('com.a', '2')]);

      final loads0 = p.notificationLoads;
      final history0 = p.historyLoads;
      await p.restoreNotifications([removed.first]);
      expect(p.notificationLoads, loads0 + 1);
      expect(p.historyLoads, history0 + 1);
      expect(
        printed,
        contains(
          'NotificationProvider: 1 notifications restored and lists reloaded.',
        ),
      );

      await p.restoreNotifications(removed.skip(1).toList());
      expect(p.notificationLoads, loads0 + 2);
      expect(p.historyLoads, history0 + 2);
      expect(p.notifications, hasLength(2));
    },
  );
}

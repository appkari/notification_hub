import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/utils/quiet_hours.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore;

/// Pins the provider's own resume wiring: the lifecycle watcher is started by
/// startup and, on resume, the provider expires holds that came due while the
/// app was in the background.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final night = DateTime(2026, 1, 5, 23);
  final morning = DateTime(2026, 1, 6, 7, 1);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('resuming releases a hold that came due in the background', () async {
    final binding = WidgetsBinding.instance;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var now = night;
    final provider = NotificationProvider(
      notificationService: FakeService(),
      iconCacheService: FakeIcons(),
      store: MemStore(),
      enableSummaryNotificationUpdates: false,
      clock: () => now,
    );
    addTearDown(provider.dispose);
    // Let startup finish (it subscribes the lifecycle watcher).
    for (var i = 0; i < 50 && !provider.isInitialized; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(provider.isInitialized, isTrue);

    await provider.setQuietHours(
      const QuietHoursConfig(
        enabled: true,
        startMinute: 22 * 60,
        endMinute: 7 * 60,
      ),
    );
    await provider.setLowPriority('com.promo', true);
    await provider.debugIngest(
      AppNotification(
        id: '1',
        packageName: 'com.promo',
        appName: 'com.promo',
        title: 'Sale',
        body: 'body',
        timestamp: night,
      ),
    );
    expect(provider.heldNotifications.map((n) => n.id), ['1']);

    // The hold timer did not run while the app was away: the clock moves on.
    now = morning;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    // Backgrounding does nothing; the hold record is still there.
    expect(provider.heldKeysForTest, hasLength(1));

    var notified = 0;
    provider.addListener(() => notified++);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // The due hold is dropped (and saved) on resume, and the screen told.
    expect(provider.heldKeysForTest, isEmpty);
    // The screen update is throttled by 100 ms.
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(notified, greaterThan(0));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('quiet_hours_held_until_v1') ?? '{}', '{}');
    expect(provider.notifications.map((n) => n.id), ['1']);
  });
}

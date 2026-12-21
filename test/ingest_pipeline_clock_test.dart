import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore, note;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('one ingested post reads the provider clock exactly once', () async {
    var reads = 0;
    final base = DateTime(2026, 1, 5, 12);
    final p = NotificationProvider(
      notificationService: FakeService(),
      iconCacheService: FakeIcons(),
      store: MemStore(),
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
      clock: () {
        reads++;
        // A clock that moves on every read: two reads would disagree.
        return base.add(Duration(minutes: reads));
      },
    );
    addTearDown(p.dispose);
    await p.debugIngest(note('1'));
    expect(reads, 1, reason: 'decide() gets one `now` for all its checks');
    await p.debugIngest(note('2'));
    expect(reads, 2, reason: 'and the next post reads it afresh, once');
  });
}

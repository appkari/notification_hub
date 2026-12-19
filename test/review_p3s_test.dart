import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/services/backup_service.dart';
import 'package:notihub/utils/quiet_hours.dart';
import 'package:notihub/widgets/home/digest_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore;

const _overnight = QuietHoursConfig(
  enabled: true,
  startMinute: 22 * 60,
  endMinute: 7 * 60,
);

AppNotification _n(
  String id,
  String body, {
  String pkg = 'com.chat',
  String ch = 'c',
  DateTime? at,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: 'T$id',
  body: body,
  timestamp: at ?? DateTime(2026, 1, 5, 23),
  channelId: ch,
);

NotificationProvider _mk(MemStore store, {DateTime? now}) =>
    NotificationProvider(
      notificationService: FakeService(),
      iconCacheService: FakeIcons(),
      store: store,
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
      clock: now == null ? null : () => now,
    );

BackupContents _file(List<AppNotification> ns) => BackupService.parse(
  Uint8List.fromList(
    BackupService.build(notifications: ns, rules: const []).codeUnits,
  ),
);

Future<String?> _heldPrefs() async {
  await Future<void>.delayed(const Duration(milliseconds: 50));
  return (await SharedPreferences.getInstance()).getString(
    'quiet_hours_held_until_v1',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('import summary', () {
    test('a file with only settings does not say "Imported 0"', () {
      const r = BackupImportResult(imported: 0, retentionApplied: 2);
      expect(r.summary, isNot(contains('Imported 0')));
      expect(r.summary, contains('No notifications or rules in the file'));
      expect(r.summary, contains('2 per-app history settings restored'));
    });

    test('a normal result is unchanged', () {
      expect(
        const BackupImportResult(imported: 3).summary,
        'Imported 3, skipped 0',
      );
    });
  });

  group('same app and id, different message, in one file', () {
    test('both are imported, and importing again adds nothing', () async {
      final store = MemStore();
      final p = _mk(store);
      addTearDown(p.dispose);
      final f = _file([
        _n('1', 'first body', at: DateTime(2026, 1, 1)),
        _n('1', 'second body', at: DateTime(2026, 1, 2)),
      ]);
      expect(f.notifications.length, 2);
      final a = await p.importBackup(f);
      expect(a.imported, 2, reason: a.summary);
      final b = await p.importBackup(f);
      expect(b.imported, 0, reason: b.summary);
      expect(b.alreadyPresent, 2);
      expect(store.active.length + store.history.length, 2);
    });

    test('a derived id stays within the id limit', () async {
      final store = MemStore();
      final p = _mk(store);
      addTearDown(p.dispose);
      final long = 'x' * (BackupService.maxIdLength - 2);
      await p.debugIngest(_n(long, 'on this phone'));
      final r = await p.importBackup(
        _file([_n(long, 'from the file', at: DateTime(2026, 1, 1))]),
      );
      expect(r.imported, 1, reason: r.summary);
      final ids = [
        for (final k in [...store.active.keys, ...store.history.keys])
          k.split('|').last,
      ];
      expect(ids.length, 2);
      expect(
        ids.every((i) => i.length <= BackupService.maxIdLength),
        isTrue,
        reason: ids.map((i) => i.length).toString(),
      );
      // The export of what is stored reads back in full.
      final again = _file([for (final n in p.exportableNotifications) n]);
      expect(again.notifications.length, 2);
      final second = await p.importBackup(again);
      expect(second.imported, 0, reason: second.summary);
    });
  });

  group('quiet-hours holds leave with their rows', () {
    final night = DateTime(2026, 1, 5, 23);

    Future<NotificationProvider> armed() async {
      final p = _mk(MemStore(), now: night);
      await p.setQuietHours(_overnight);
      await p.setLowPriority('com.promo', true);
      return p;
    }

    test('clearing an app drops its hold keys', () async {
      final p = await armed();
      addTearDown(p.dispose);
      await p.debugIngest(_n('1', 'a', pkg: 'com.promo', at: night));
      expect(p.heldNotifications.length, 1);
      expect(await _heldPrefs(), contains('com.promo|1'));
      await p.clearAppNotifications('com.promo');
      expect(await _heldPrefs(), isNot(contains('com.promo|1')));
    });

    test('clearing a channel drops its hold keys', () async {
      final p = await armed();
      addTearDown(p.dispose);
      await p.debugIngest(_n('1', 'a', pkg: 'com.promo', at: night));
      expect(await _heldPrefs(), contains('com.promo|1'));
      await p.clearChannelNotifications(
        packageName: 'com.promo',
        channelId: 'c',
      );
      expect(await _heldPrefs(), isNot(contains('com.promo|1')));
    });
  });

  group('clearing a channel is queued with the other changes', () {
    test('an id posted again while it runs is kept', () async {
      final store =
          MemStore()..historyInsertDelay = const Duration(milliseconds: 40);
      final p = _mk(store);
      addTearDown(p.dispose);
      await p.debugIngest(_n('1', 'old text'));
      final clear = p.clearChannelNotifications(
        packageName: 'com.chat',
        channelId: 'c',
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await p.debugIngest(_n('1', 'posted again while clearing'));
      await clear;
      expect(p.notifications.map((n) => n.body), [
        'posted again while clearing',
      ]);
      expect(store.active.keys, ['com.chat|1']);
    });
  });

  group('digest card at large text size', () {
    testWidgets('long app names do not overflow at 2x', (tester) async {
      tester.view.physicalSize = const Size(400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final apps = [
        for (var i = 0; i < 6; i++)
          DigestApp(
            packageName: 'com.long.$i',
            appName: 'A very long application name number $i',
            count: 3,
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: DigestCard(
                  held: const [],
                  summary: DigestSummary(count: 18, apps: apps),
                  releaseAt: DateTime(2026, 1, 6, 7),
                  onRelease: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('digest_card')), findsOneWidget);
    });
  });
}

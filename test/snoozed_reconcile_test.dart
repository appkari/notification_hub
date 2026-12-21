import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/utils/snoozed_reconcile.dart';

TrayNotification _tray(String key, {String package = 'com.a'}) =>
    TrayNotification(
      key: key,
      packageName: package,
      appName: package,
      title: 't $key',
      body: '',
      canRemove: false,
    );

SnoozedNotification _stored(String key, DateTime? until) => SnoozedNotification(
  key: key,
  packageName: 'com.a',
  appName: 'com.a',
  title: 't $key',
  body: '',
  until: until,
);

void main() {
  final now = DateTime(2026, 12, 21, 12);
  final later = now.add(const Duration(hours: 3));
  final earlier = now.subtract(const Duration(hours: 1));

  TraySnapshot snap({
    List<TrayNotification> items = const [],
    List<TrayNotification>? snoozed,
    bool connected = true,
  }) => TraySnapshot(items: items, connected: connected, snoozed: snoozed);

  group('reconcileSnoozed', () {
    test('keeps a stored entry Android still holds, with its time', () {
      final r = reconcileSnoozed(
        stored: [_stored('k', later)],
        snapshot: snap(snoozed: [_tray('k')]),
        now: now,
      );
      expect(r.shown.single.until, later);
      expect(r.persist.single.key, 'k');
    });

    test('drops a stored entry Android does not hold', () {
      final r = reconcileSnoozed(
        stored: [_stored('k', later)],
        snapshot: snap(snoozed: const []),
        now: now,
      );
      expect(r.shown, isEmpty);
      expect(r.persist, isEmpty);
    });

    test('shows one Android holds without a time and does not save it', () {
      final r = reconcileSnoozed(
        stored: const [],
        snapshot: snap(snoozed: [_tray('x')]),
        now: now,
      );
      expect(r.shown.single.key, 'x');
      expect(r.shown.single.until, isNull);
      expect(r.persist, isEmpty);
    });

    test('an expired entry Android still holds loses its time', () {
      final r = reconcileSnoozed(
        stored: [_stored('k', earlier)],
        snapshot: snap(snoozed: [_tray('k')]),
        now: now,
      );
      expect(r.shown.single.until, isNull);
      expect(r.persist, isEmpty);
    });

    test('an entry that is back in the bar is dropped', () {
      final r = reconcileSnoozed(
        stored: [_stored('k', later)],
        snapshot: snap(items: [_tray('k')], snoozed: [_tray('k')]),
        now: now,
      );
      expect(r.shown, isEmpty);
      expect(r.persist, isEmpty);
    });

    test('a just-snoozed key stays although Android has not listed it', () {
      final r = reconcileSnoozed(
        stored: [_stored('k', later)],
        snapshot: snap(snoozed: const []),
        now: now,
        justSnoozed: {'k'},
      );
      expect(r.shown.single.key, 'k');
      expect(r.persist.single.key, 'k');
    });

    test('ignores the app\'s own notifications', () {
      final r = reconcileSnoozed(
        stored: const [],
        snapshot: snap(snoozed: [_tray('own', package: 'in.appkari.notihub')]),
        now: now,
        ignorePackage: (p) => p.startsWith('in.appkari.notihub'),
      );
      expect(r.shown, isEmpty);
    });

    test('without Android\'s list, the old rule applies', () {
      final r = reconcileSnoozed(
        stored: [_stored('live', later), _stored('old', earlier)],
        snapshot: snap(),
        now: now,
      );
      expect(r.shown.map((s) => s.key), ['live']);
      expect(r.persist.map((s) => s.key), ['live']);
    });
  });
}

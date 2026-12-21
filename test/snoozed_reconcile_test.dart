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

SnoozedNotification _stored(String key, DateTime? until, {DateTime? at}) =>
    SnoozedNotification(
      snoozedAt: at,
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

    test('hides a stored entry Android does not list but keeps the record', () {
      final r = reconcileSnoozed(
        stored: [_stored('k', later)],
        snapshot: snap(snoozed: const []),
        now: now,
      );
      expect(r.shown, isEmpty);
      expect(r.persist.single.key, 'k');
    });

    test('an entry unlisted once shows again when Android lists it', () {
      final stored = [_stored('k', later)];
      final first = reconcileSnoozed(
        stored: stored,
        snapshot: snap(snoozed: const []),
        now: now,
      );
      final second = reconcileSnoozed(
        stored: first.persist,
        snapshot: snap(snoozed: [_tray('k')]),
        now: now,
      );
      expect(second.shown.single.until, later);
    });

    test('an expired entry Android does not list is pruned', () {
      final r = reconcileSnoozed(
        stored: [_stored('old', earlier), _stored('live', later)],
        snapshot: snap(snoozed: const []),
        now: now,
      );
      expect(r.shown, isEmpty);
      expect(r.persist.map((s) => s.key), ['live']);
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

    test('ignores the app\'s own notifications', () {
      final r = reconcileSnoozed(
        stored: const [],
        snapshot: snap(snoozed: [_tray('own', package: 'in.appkari.notihub')]),
        now: now,
        ignorePackage: (p) => p.startsWith('in.appkari.notihub'),
      );
      expect(r.shown, isEmpty);
    });

    test('a null list from Android hides nothing', () {
      final r = reconcileSnoozed(
        stored: [_stored('k', later)],
        snapshot: snap(),
        now: now,
      );
      expect(r.shown.single.key, 'k');
      expect(r.persist.single.key, 'k');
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

    test('an unlisted entry younger than the grace period is shown', () {
      final r = reconcileSnoozed(
        stored: [
          _stored('k', later, at: now.subtract(const Duration(seconds: 30))),
        ],
        snapshot: snap(snoozed: const []),
        now: now,
      );
      expect(r.shown.single.until, later);
      expect(r.persist.single.key, 'k');
    });

    test('an unlisted entry older than the grace is hidden but kept', () {
      final r = reconcileSnoozed(
        stored: [_stored('k', later, at: now.subtract(snoozeListingGrace * 2))],
        snapshot: snap(snoozed: const []),
        now: now,
      );
      expect(r.shown, isEmpty);
      expect(r.persist.single.key, 'k');
    });

    test('a record without a snooze time counts as older', () {
      final r = reconcileSnoozed(
        stored: [_stored('k', later)],
        snapshot: snap(snoozed: const []),
        now: now,
      );
      expect(r.shown, isEmpty);
      expect(r.persist, hasLength(1));
    });

    test('a young entry that is active in the bar is dropped', () {
      final r = reconcileSnoozed(
        stored: [_stored('k', later, at: now)],
        snapshot: snap(items: [_tray('k')], snoozed: const []),
        now: now,
      );
      expect(r.shown, isEmpty);
      expect(r.persist, isEmpty);
    });

    test('an entry further away than the longest snooze is pruned', () {
      final far = now.add(maxSnoozeSpan + const Duration(hours: 1));
      final r = reconcileSnoozed(
        stored: [_stored('k', far, at: now)],
        snapshot: snap(snoozed: [_tray('k')]),
        now: now,
      );
      expect(r.persist, isEmpty);
      expect(r.shown.single.until, isNull);
    });

    test('a null list shows only future entries that are not active', () {
      final r = reconcileSnoozed(
        stored: [
          _stored('live', later),
          _stored('old', earlier),
          _stored('active', later),
        ],
        snapshot: snap(items: [_tray('active')]),
        now: now,
      );
      expect(r.shown.map((s) => s.key), ['live']);
      expect(r.persist.map((s) => s.key), ['live']);
    });

    test('a changed return time counts as a changed entry', () {
      expect(
        sameSnoozedEntries([_stored('k', later)], [_stored('k', later)]),
        isTrue,
      );
      expect(
        sameSnoozedEntries(
          [_stored('k', later)],
          [_stored('k', later.add(const Duration(minutes: 1)))],
        ),
        isFalse,
      );
    });

    test('snoozedAt survives a save and load', () {
      final e = _stored('k', later, at: now);
      expect(SnoozedNotification.fromJson(e.toJson())!.snoozedAt, now);
      final old = e.toJson()..remove('snoozedAt');
      expect(SnoozedNotification.fromJson(old)!.snoozedAt, isNull);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/utils/quiet_hours.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppNotification _n(String id, String pkg, String app, int minute) =>
    AppNotification(
      id: id,
      packageName: pkg,
      appName: app,
      title: 't$id',
      body: 'b',
      timestamp: DateTime(2026, 1, 5, 10, minute),
    );

void main() {
  // 2026-01-05 is a Monday.
  const overnight = QuietHoursConfig(
    enabled: true,
    startMinute: 22 * 60,
    endMinute: 7 * 60,
  );
  const daytime = QuietHoursConfig(
    enabled: true,
    startMinute: 13 * 60,
    endMinute: 14 * 60,
  );

  group('quietWindowEnd, window crossing midnight', () {
    test('start is inclusive', () {
      expect(
        quietWindowEnd(overnight, DateTime(2026, 1, 5, 22, 0)),
        DateTime(2026, 1, 6, 7, 0),
      );
    });

    test('one minute before start is not quiet', () {
      expect(quietWindowEnd(overnight, DateTime(2026, 1, 5, 21, 59)), isNull);
    });

    test('after midnight is quiet and ends the same morning', () {
      expect(
        quietWindowEnd(overnight, DateTime(2026, 1, 6, 0, 30)),
        DateTime(2026, 1, 6, 7, 0),
      );
    });

    test('end is exclusive', () {
      expect(quietWindowEnd(overnight, DateTime(2026, 1, 6, 6, 59)), isNotNull);
      expect(quietWindowEnd(overnight, DateTime(2026, 1, 6, 7, 0)), isNull);
    });

    test('midday is not quiet', () {
      expect(isQuietAt(overnight, DateTime(2026, 1, 5, 12)), isFalse);
    });

    test('exact midnight is quiet', () {
      expect(isQuietAt(overnight, DateTime(2026, 1, 6)), isTrue);
    });
  });

  group('quietWindowEnd, same-day window', () {
    test('inside, start inclusive, end exclusive', () {
      expect(
        quietWindowEnd(daytime, DateTime(2026, 1, 5, 13, 0)),
        DateTime(2026, 1, 5, 14, 0),
      );
      expect(isQuietAt(daytime, DateTime(2026, 1, 5, 13, 59)), isTrue);
      expect(isQuietAt(daytime, DateTime(2026, 1, 5, 14, 0)), isFalse);
      expect(isQuietAt(daytime, DateTime(2026, 1, 5, 12, 59)), isFalse);
    });

    test('a window ending at midnight (end 00:00) runs to the next day', () {
      const c = QuietHoursConfig(
        enabled: true,
        startMinute: 23 * 60,
        endMinute: 0,
      );
      expect(
        quietWindowEnd(c, DateTime(2026, 1, 5, 23, 30)),
        DateTime(2026, 1, 6),
      );
      expect(isQuietAt(c, DateTime(2026, 1, 6)), isFalse);
    });
  });

  group('quietWindowEnd, off states', () {
    test('disabled is never quiet', () {
      final c = overnight.copyWith(enabled: false);
      expect(isQuietAt(c, DateTime(2026, 1, 5, 23)), isFalse);
      expect(
        isQuietAt(QuietHoursConfig.disabled, DateTime(2026, 1, 5, 23)),
        isFalse,
      );
    });

    test('start equal to end is off, not all day', () {
      const c = QuietHoursConfig(
        enabled: true,
        startMinute: 600,
        endMinute: 600,
      );
      expect(c.hasWindow, isFalse);
      for (var h = 0; h < 24; h++) {
        expect(isQuietAt(c, DateTime(2026, 1, 5, h)), isFalse);
      }
    });

    test('out-of-range values are never quiet', () {
      for (final c in const [
        QuietHoursConfig(enabled: true, startMinute: -1),
        QuietHoursConfig(enabled: true, startMinute: 1440),
        QuietHoursConfig(enabled: true, endMinute: 5000),
        QuietHoursConfig(enabled: true, days: 0),
        QuietHoursConfig(enabled: true, days: 200),
      ]) {
        expect(c.isValid, isFalse);
        expect(isQuietAt(c, DateTime(2026, 1, 5, 23)), isFalse);
      }
    });
  });

  group('quietWindowEnd, days', () {
    // Friday only (bit 4). 2026-01-09 is a Friday.
    const friday = QuietHoursConfig(
      enabled: true,
      startMinute: 22 * 60,
      endMinute: 7 * 60,
      days: 1 << 4,
    );

    test('the window belongs to the day it starts on', () {
      expect(isQuietAt(friday, DateTime(2026, 1, 9, 23)), isTrue);
      // Saturday 03:00 is the tail of Friday's window.
      expect(isQuietAt(friday, DateTime(2026, 1, 10, 3)), isTrue);
      // Saturday 23:00 starts Saturday's window, which is not ticked.
      expect(isQuietAt(friday, DateTime(2026, 1, 10, 23)), isFalse);
      // Friday 03:00 is the tail of Thursday's window, not ticked.
      expect(isQuietAt(friday, DateTime(2026, 1, 9, 3)), isFalse);
    });

    test('runsOn maps DateTime.weekday', () {
      expect(friday.runsOn(DateTime.friday), isTrue);
      expect(friday.runsOn(DateTime.monday), isFalse);
      expect(friday.runsOn(DateTime.sunday), isFalse);
    });
  });

  group('quietWindowEnd, clock changes', () {
    test('every minute around daylight-saving days is well formed', () {
      // Zone independent: where the zone has no change these are plain days.
      for (final day in [
        DateTime(2026, 3, 7),
        DateTime(2026, 3, 8),
        DateTime(2026, 3, 29),
        DateTime(2026, 10, 25),
        DateTime(2026, 11, 1),
      ]) {
        for (final cfg in [overnight, daytime]) {
          for (var m = 0; m < 24 * 60 * 2; m += 5) {
            final t = DateTime(day.year, day.month, day.day, 0, m);
            final end = quietWindowEnd(cfg, t);
            if (end != null) expect(end.isAfter(t), isTrue, reason: '$t');
          }
        }
      }
    });

    test('a UTC instant is judged in local time', () {
      final local = DateTime(2026, 1, 5, 23);
      expect(
        quietWindowEnd(overnight, local.toUtc()),
        quietWindowEnd(overnight, local),
      );
    });
  });

  group('QuietHoursConfig.read', () {
    test('nothing saved means off and readable', () async {
      SharedPreferences.setMockInitialValues({});
      final r = QuietHoursConfig.read(await SharedPreferences.getInstance());
      expect(r.config.enabled, isFalse);
      expect(r.unreadable, isFalse);
    });

    test('a saved config round-trips', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await overnight.copyWith(days: 0x15).write(prefs);
      final r = QuietHoursConfig.read(prefs);
      expect(r.config, overnight.copyWith(days: 0x15));
      expect(r.unreadable, isFalse);
    });

    test('an out-of-range value turns it off and says so', () async {
      SharedPreferences.setMockInitialValues({
        QuietHoursConfig.enabledKey: true,
        QuietHoursConfig.startKey: 99999,
      });
      final r = QuietHoursConfig.read(await SharedPreferences.getInstance());
      expect(r.config.enabled, isFalse);
      expect(r.unreadable, isTrue);
    });

    test('a value of the wrong type turns it off and says so', () async {
      SharedPreferences.setMockInitialValues({
        QuietHoursConfig.enabledKey: true,
        QuietHoursConfig.startKey: 'late',
      });
      final r = QuietHoursConfig.read(await SharedPreferences.getInstance());
      expect(r.config.enabled, isFalse);
      expect(r.unreadable, isTrue);
    });
  });

  group('summarizeDigest', () {
    test('empty', () {
      final s = summarizeDigest(const []);
      expect(s.count, 0);
      expect(s.apps, isEmpty);
      expect(s.oldest, isNull);
    });

    test('groups by app, most first, then by name', () {
      final s = summarizeDigest([
        _n('1', 'p.b', 'Bravo', 1),
        _n('2', 'p.a', 'alpha', 2),
        _n('3', 'p.c', 'Chat', 3),
        _n('4', 'p.c', 'Chat', 4),
        _n('5', 'p.c', 'Chat', 5),
      ]);
      expect(s.count, 5);
      expect(
        [for (final a in s.apps) '${a.appName}:${a.count}'],
        ['Chat:3', 'alpha:1', 'Bravo:1'],
      );
      expect(s.oldest, DateTime(2026, 1, 5, 10, 1));
      expect(s.newest, DateTime(2026, 1, 5, 10, 5));
    });

    test('removed items are not counted', () {
      final removed = _n('1', 'p.a', 'A', 1).copyWith(isRemoved: true);
      expect(summarizeDigest([removed, _n('2', 'p.a', 'A', 2)]).count, 1);
    });
  });
}

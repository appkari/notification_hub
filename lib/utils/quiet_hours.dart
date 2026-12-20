import 'package:shared_preferences/shared_preferences.dart';

import '../models/notification_model.dart' show AppNotification;

/// Quiet hours settings: a daily window in local wall-clock time.
///
/// Rules, all in the device's local time:
/// - [startMinute] and [endMinute] are minutes after local midnight (0-1439).
/// - The window includes its start minute and excludes its end minute:
///   with 22:00 to 07:00, 22:00:00 is quiet and 07:00:00 is not.
/// - When start is later than end the window crosses midnight. [days] then
///   names the day the window STARTS on (Friday ticked: Friday 22:00 to
///   Saturday 07:00).
/// - Start equal to end is "no window" (off), never "all day".
/// - [days] is a bit mask, bit 0 Monday to bit 6 Sunday (DateTime.weekday - 1).
/// - Disabled, or any value out of range, means nothing is ever quiet.
class QuietHoursConfig {
  const QuietHoursConfig({
    this.enabled = false,
    this.startMinute = 22 * 60,
    this.endMinute = 7 * 60,
    this.days = allDays,
  });

  static const int allDays = 0x7f;
  static const disabled = QuietHoursConfig();

  final bool enabled;
  final int startMinute;
  final int endMinute;
  final int days;

  bool get isValid =>
      startMinute >= 0 &&
      startMinute < 1440 &&
      endMinute >= 0 &&
      endMinute < 1440 &&
      days > 0 &&
      days <= allDays;

  /// True when this config can ever produce a window.
  bool get hasWindow => enabled && isValid && startMinute != endMinute;

  bool runsOn(int weekday) => days & (1 << (weekday - 1)) != 0;

  QuietHoursConfig copyWith({
    bool? enabled,
    int? startMinute,
    int? endMinute,
    int? days,
  }) => QuietHoursConfig(
    enabled: enabled ?? this.enabled,
    startMinute: startMinute ?? this.startMinute,
    endMinute: endMinute ?? this.endMinute,
    days: days ?? this.days,
  );

  static const enabledKey = 'quiet_hours_enabled';
  static const startKey = 'quiet_hours_start_minute';
  static const endKey = 'quiet_hours_end_minute';
  static const daysKey = 'quiet_hours_days';

  /// Reads the saved settings. Anything missing means off. Anything unreadable
  /// or out of range also means off, so a bad value can never hide
  /// notifications: [unreadable] tells the caller it happened.
  static ({QuietHoursConfig config, bool unreadable}) read(
    SharedPreferences prefs,
  ) {
    try {
      final enabled = prefs.getBool(enabledKey) ?? false;
      final config = QuietHoursConfig(
        enabled: enabled,
        startMinute: prefs.getInt(startKey) ?? 22 * 60,
        endMinute: prefs.getInt(endKey) ?? 7 * 60,
        days: prefs.getInt(daysKey) ?? allDays,
      );
      if (!config.isValid) return (config: disabled, unreadable: true);
      return (config: config, unreadable: false);
    } catch (_) {
      return (config: disabled, unreadable: true);
    }
  }

  Future<void> write(SharedPreferences prefs) async {
    await prefs.setBool(enabledKey, enabled);
    await prefs.setInt(startKey, startMinute);
    await prefs.setInt(endKey, endMinute);
    await prefs.setInt(daysKey, days);
  }

  @override
  bool operator ==(Object other) =>
      other is QuietHoursConfig &&
      other.enabled == enabled &&
      other.startMinute == startMinute &&
      other.endMinute == endMinute &&
      other.days == days;

  @override
  int get hashCode => Object.hash(enabled, startMinute, endMinute, days);
}

/// The end of the quiet window that contains [instant], or null when
/// [instant] is not inside one (or [config] can never be quiet).
///
/// Pure: the caller supplies the time. Local wall-clock time is used, so a
/// 22:00 window is 22:00 on the clock whatever the UTC offset is. Across a
/// daylight-saving change the window follows the wall clock (a window can be
/// an hour longer or shorter that night); a wall-clock time that does not
/// exist (spring forward) is moved forward by the platform, which keeps the
/// window well formed.
DateTime? quietWindowEnd(QuietHoursConfig config, DateTime instant) {
  if (!config.hasWindow) return null;
  final t = instant.toLocal();
  final crosses = config.startMinute > config.endMinute;
  // A window that starts yesterday can still be running; one that starts
  // today may have begun. No window is longer than a day, so these two are
  // the only candidates.
  for (final dayOffset in const [-1, 0]) {
    final day = DateTime(t.year, t.month, t.day + dayOffset);
    if (!config.runsOn(day.weekday)) continue;
    final start = DateTime(
      day.year,
      day.month,
      day.day,
      config.startMinute ~/ 60,
      config.startMinute % 60,
    );
    final end = DateTime(
      day.year,
      day.month,
      day.day + (crosses ? 1 : 0),
      config.endMinute ~/ 60,
      config.endMinute % 60,
    );
    if (!t.isBefore(start) && t.isBefore(end)) return end;
  }
  return null;
}

/// True when [instant] is inside a quiet window.
bool isQuietAt(QuietHoursConfig config, DateTime instant) =>
    quietWindowEnd(config, instant) != null;

/// One app's share of the digest.
class DigestApp {
  const DigestApp({
    required this.packageName,
    required this.appName,
    required this.count,
  });
  final String packageName;
  final String appName;
  final int count;
}

/// What the digest card says about the held notifications.
class DigestSummary {
  const DigestSummary({
    required this.count,
    required this.apps,
    this.oldest,
    this.newest,
  });

  static const empty = DigestSummary(count: 0, apps: []);

  final int count;

  /// Apps with the most held notifications first, then by name.
  final List<DigestApp> apps;
  final DateTime? oldest;
  final DateTime? newest;
}

/// Groups held notifications into one summary. Removed items are not counted.
DigestSummary summarizeDigest(Iterable<AppNotification> held) {
  final counts = <String, int>{};
  final names = <String, String>{};
  DateTime? oldest;
  DateTime? newest;
  var total = 0;
  for (final n in held) {
    if (n.isRemoved) continue;
    total++;
    counts[n.packageName] = (counts[n.packageName] ?? 0) + 1;
    names.putIfAbsent(n.packageName, () => n.appName);
    if (oldest == null || n.timestamp.isBefore(oldest)) oldest = n.timestamp;
    if (newest == null || n.timestamp.isAfter(newest)) newest = n.timestamp;
  }
  final apps = [
    for (final e in counts.entries)
      DigestApp(
        packageName: e.key,
        appName: names[e.key] ?? e.key,
        count: e.value,
      ),
  ]..sort((a, b) {
    final c = b.count.compareTo(a.count);
    return c != 0
        ? c
        : a.appName.toLowerCase().compareTo(b.appName.toLowerCase());
  });
  return DigestSummary(
    count: total,
    apps: apps,
    oldest: oldest,
    newest: newest,
  );
}

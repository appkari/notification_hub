import 'dart:convert' show jsonDecode;

import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

/// SharedPreferences key of the snooze map up to schema 9: row key
/// (`package|id#rowId`) to epoch millis.
const legacySnoozedKey = 'rule_snoozed_until_v1';

/// SharedPreferences key of the quiet-hours hold map up to schema 9.
const legacyHeldKey = 'quiet_hours_held_until_v1';

/// The snooze and hold maps a schema 9 build kept in SharedPreferences, read
/// once by the 9 to 10 migration so they can move into the `snoozed_until` and
/// `held_until` columns.
class LegacyDeadlines {
  const LegacyDeadlines({this.snoozed = const {}, this.held = const {}});

  static const none = LegacyDeadlines();

  /// Row key to epoch millis.
  final Map<String, int> snoozed;
  final Map<String, int> held;
}

/// Where the migration gets the old maps from, and how it removes them once
/// the new schema is committed. Replaceable so tests need no platform channel.
abstract class LegacyDeadlineSource {
  /// Reads the old maps. May throw; the migration then stops and the database
  /// stays at schema 9, so the next start tries again and nothing is lost.
  Future<LegacyDeadlines> read();

  /// Removes the old keys. Runs after the migration committed; a failure or a
  /// crash before it only leaves keys nobody reads (the provider removes them
  /// on its next start).
  Future<void> clear();
}

class PrefsLegacyDeadlineSource implements LegacyDeadlineSource {
  const PrefsLegacyDeadlineSource();

  /// A value that is not a JSON object of ints is unreadable data, not lost
  /// data: it is ignored, as the provider did before.
  static Map<String, int> _map(String? raw) {
    if (raw == null) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final e in decoded.entries)
          if (e.key is String && e.value is int)
            e.key as String: e.value as int,
      };
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<LegacyDeadlines> read() async {
    final prefs = await SharedPreferences.getInstance();
    // A key holding something that is not a string (it can only come from a
    // damaged file) is unreadable data like bad JSON: its deadlines are
    // dropped, the upgrade goes on. Failing to open the preferences at all
    // still stops the upgrade, which is retried at the next start.
    String? text(String key) {
      try {
        return prefs.getString(key);
      } catch (_) {
        return null;
      }
    }

    return LegacyDeadlines(
      snoozed: _map(text(legacySnoozedKey)),
      held: _map(text(legacyHeldKey)),
    );
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(legacySnoozedKey);
    await prefs.remove(legacyHeldKey);
  }
}

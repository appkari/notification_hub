import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

/// What the app had Android snooze because it could not remove it. Android
/// posts it again, unchanged, when the time is up; without this record a snooze
/// rule would match it and hide it again every time.
class ShadeSnoozes {
  static const prefsKey = 'shadeSnoozed';

  /// Records this long past their end are forgotten.
  static const _keep = Duration(days: 7);

  Future<void> add(
    String trayKey,
    String title,
    String body,
    DateTime until,
  ) async {
    final all = await _read();
    final cutoff = DateTime.now().subtract(_keep).millisecondsSinceEpoch;
    all.removeWhere((_, v) => v is! Map || (v['until'] as int? ?? 0) < cutoff);
    all[trayKey] = {
      'title': title,
      'body': body,
      'until': until.millisecondsSinceEpoch,
    };
    await _write(all);
  }

  /// The user ended the snooze early.
  Future<void> end(String trayKey) async {
    final all = await _read();
    final entry = all[trayKey];
    if (entry is! Map) return;
    all[trayKey] = {...entry, 'until': DateTime.now().millisecondsSinceEpoch};
    await _write(all);
  }

  /// True when this post is the one Android gives back after its snooze, with
  /// nothing new in it. True once: the same text posted later is a new post.
  Future<bool> takeReturn(String trayKey, String title, String body) async {
    final all = await _read();
    final entry = all[trayKey];
    if (entry is! Map ||
        (entry['until'] as int? ?? 0) > DateTime.now().millisecondsSinceEpoch) {
      return false;
    }
    all.remove(trayKey);
    await _write(all);
    return entry['title'] == title && entry['body'] == body;
  }

  Future<Map<String, Object?>> _read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw != null) return Map<String, Object?>.from(jsonDecode(raw) as Map);
    } catch (e) {
      debugPrint('ShadeSnoozes: could not read: $e');
    }
    return {};
  }

  Future<void> _write(Map<String, Object?> all) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(all));
    } catch (e) {
      debugPrint('ShadeSnoozes: could not save: $e');
    }
  }
}

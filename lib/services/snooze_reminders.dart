import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

/// One snooze the user asked for, kept after it ends so the Snoozed tab can
/// show what came back.
class SnoozeReminder {
  const SnoozeReminder({
    required this.key,
    required this.rowId,
    required this.appName,
    required this.until,
    this.seen = false,
  });

  /// The deadline key of the row (see `RowIdentity.snoozeKey`).
  final String key;

  /// The stored row, which keeps its id when it moves to history.
  final int rowId;
  final String appName;
  final DateTime until;

  /// The user has seen that it ended.
  final bool seen;

  bool ended(DateTime now) => !until.isAfter(now);

  SnoozeReminder copyWith({String? key, bool? seen}) => SnoozeReminder(
    key: key ?? this.key,
    rowId: rowId,
    appName: appName,
    until: until,
    seen: seen ?? this.seen,
  );

  Map<String, Object> toJson() => {
    'key': key,
    'rowId': rowId,
    'appName': appName,
    'until': until.millisecondsSinceEpoch,
    'seen': seen,
  };

  static SnoozeReminder? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['key'];
    final rowId = raw['rowId'];
    final until = raw['until'];
    if (key is! String || rowId is! int || until is! int) return null;
    final appName = raw['appName'];
    return SnoozeReminder(
      key: key,
      rowId: rowId,
      appName: appName is String ? appName : '',
      until: DateTime.fromMillisecondsSinceEpoch(until),
      seen: raw['seen'] == true,
    );
  }
}

/// The record of manual snoozes. When to hide a row is the deadline ledger's
/// job; this only remembers which snoozes the user made, for the reminder, the
/// badge and the list of ended ones.
class SnoozeReminders {
  SnoozeReminders({
    required Future<void> Function(SnoozeReminder r) schedule,
    required Future<void> Function(int rowId) cancel,
    required Future<void> Function(Future<void> Function() task) track,
  }) : _schedule = schedule,
       _cancel = cancel,
       _track = track;

  static const prefsKey = 'manualSnoozes';

  /// Ended ones older than this are forgotten.
  static const keepEnded = Duration(days: 7);

  final Future<void> Function(SnoozeReminder r) _schedule;
  final Future<void> Function(int rowId) _cancel;
  final Future<void> Function(Future<void> Function() task) _track;
  final Map<int, SnoozeReminder> _byRow = {};

  Iterable<SnoozeReminder> get all => _byRow.values;

  void read(SharedPreferences prefs, DateTime now) {
    final raw = prefs.getString(prefsKey);
    if (raw == null) return;
    try {
      for (final item in jsonDecode(raw) as List) {
        final r = SnoozeReminder.fromJson(item);
        if (r != null && now.difference(r.until) < keepEnded) {
          _byRow[r.rowId] = r;
        }
      }
    } catch (e) {
      debugPrint('SnoozeReminders: could not read: $e');
    }
  }

  /// True while the user's own snooze of [key] is running.
  bool isRunning(String key, DateTime now) =>
      _byRow.values.any((r) => r.key == key && !r.ended(now));

  Future<void> add(SnoozeReminder r) async {
    _byRow[r.rowId] = r;
    await _save();
    await _schedule(r);
  }

  /// The snooze of [key] was taken off before it ended: no reminder.
  void cancelRunning(String key, DateTime now) {
    final gone = [
      for (final r in _byRow.values)
        if (r.key == key && !r.ended(now)) r.rowId,
    ];
    if (gone.isEmpty) return;
    for (final rowId in gone) {
      _byRow.remove(rowId);
      _track(() => _cancel(rowId));
    }
    _track(_save);
  }

  void move(String oldKey, String newKey) {
    for (final r in _byRow.values.toList()) {
      if (r.key == oldKey) _byRow[r.rowId] = r.copyWith(key: newKey);
    }
    _track(_save);
  }

  void remove(int rowId) {
    if (_byRow.remove(rowId) == null) return;
    _track(() => _cancel(rowId));
    _track(_save);
  }

  void markSeen(DateTime now) {
    var changed = false;
    for (final r in _byRow.values.toList()) {
      if (r.seen || !r.ended(now)) continue;
      _byRow[r.rowId] = r.copyWith(seen: true);
      changed = true;
    }
    if (changed) _track(_save);
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode([for (final r in _byRow.values) r.toJson()]),
      );
    } catch (e) {
      debugPrint('SnoozeReminders: could not save: $e');
    }
  }
}

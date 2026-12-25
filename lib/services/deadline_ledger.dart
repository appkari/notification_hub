import 'dart:async' show Timer;
import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

import '../database/app_database.dart'
    show Notification, legacyHeldKey, legacySnoozedKey;
import '../models/notification_model.dart' show AppNotification;
import '../utils/quiet_hours.dart' show DigestSummary, summarizeDigest;
import 'notification_store.dart' show DeadlineStore, NotificationStore;

/// The snooze and quiet-hours hold deadlines of the active rows.
///
/// Two maps, "package|id#rowId" to epoch millis: a snooze hides a row until its
/// deadline, a hold keeps it out of the main list (and in the digest) until
/// the quiet-hours window ends. Each map has a timer that drops finished
/// entries, and both are persisted: as columns of the message row when the
/// store is a [DeadlineStore] (one write at a time, only what changed), else
/// as the schema 9 SharedPreferences maps.
///
/// Plain Dart: the owner passes what it needs and gets told when entries
/// expire. Nothing here touches the list of notifications except to read it.
class DeadlineLedger {
  DeadlineLedger({
    required NotificationStore store,
    required DateTime Function() clock,
    required DateTime Function() wallClock,
    required List<AppNotification> Function() notifications,
    required String Function(AppNotification n) keyOf,
    required bool Function() quietHasWindow,
    required bool Function() isDisposed,
    required Future<void> Function(Future<void> Function() task) track,
    required void Function() onExpired,
    void Function(String key)? onSnoozeRemoved,
    void Function(String oldKey, String newKey)? onSnoozeMoved,
  }) : _onSnoozeRemoved = onSnoozeRemoved,
       _onSnoozeMoved = onSnoozeMoved,
       _store = store,
       _clock = clock,
       _wallClock = wallClock,
       _notifications = notifications,
       _keyOf = keyOf,
       _quietHasWindow = quietHasWindow,
       _isDisposed = isDisposed,
       _track = track,
       _onExpired = onExpired;

  /// A snooze was taken off before it ended.
  final void Function(String key)? _onSnoozeRemoved;
  final void Function(String oldKey, String newKey)? _onSnoozeMoved;

  final NotificationStore _store;

  /// Time source of holds (quiet hours). Replaced in tests.
  final DateTime Function() _clock;

  /// Time source of snoozes.
  final DateTime Function() _wallClock;

  /// The owner's list, read only.
  final List<AppNotification> Function() _notifications;
  final String Function(AppNotification n) _keyOf;
  final bool Function() _quietHasWindow;
  final bool Function() _isDisposed;

  /// Runs a background write so the owner can wait for it.
  final Future<void> Function(Future<void> Function() task) _track;

  /// Called when entries expired (after the save was started).
  final void Function() _onExpired;

  static const _heldKey = legacyHeldKey;
  static const _snoozedKey = legacySnoozedKey;

  final Map<String, int> _heldUntil = {};
  Timer? _holdTimer;
  final Map<String, int> _snoozedUntil = {};
  Timer? _snoozeTimer;

  // The row ids last written, so only what changed is sent.
  final Map<int, int> _writtenSnoozed = {};
  final Map<int, int> _writtenHeld = {};
  Future<void> _deadlineTail = Future<void>.value();
  bool _legacyDeadlineKeysChecked = false;

  /// The keys of the held rows.
  Set<String> get heldKeys => _heldUntil.keys.toSet();

  /// The snooze deadline of [key], or null.
  int? snoozeDeadline(String key) => _snoozedUntil[key];

  /// The hold deadline of [key], or null.
  int? holdDeadline(String key) => _heldUntil[key];

  /// The notifications without the ones a snooze is hiding and the ones quiet
  /// hours are holding.
  List<AppNotification> visible() {
    final notifications = _notifications();
    if (_snoozedUntil.isEmpty && _heldUntil.isEmpty) return notifications;
    final now = _wallClock().millisecondsSinceEpoch;
    final heldNow = _clock().millisecondsSinceEpoch;
    return notifications
        .where(
          (n) =>
              (_snoozedUntil[_keyOf(n)] ?? 0) <= now &&
              (_heldUntil[_keyOf(n)] ?? 0) <= heldNow,
        )
        .toList();
  }

  /// Notifications held right now (newest first).
  List<AppNotification> heldNotifications() {
    if (_heldUntil.isEmpty) return const [];
    final now = _wallClock().millisecondsSinceEpoch;
    final heldNow = _clock().millisecondsSinceEpoch;
    return _notifications()
        .where(
          (n) =>
              !n.isRemoved &&
              (_heldUntil[_keyOf(n)] ?? 0) > heldNow &&
              (_snoozedUntil[_keyOf(n)] ?? 0) <= now,
        )
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  /// One summary of everything held now.
  DigestSummary get digestSummary => summarizeDigest(heldNotifications());

  /// When the earliest running hold ends, or null when nothing is held.
  DateTime? get digestReleaseAt {
    final held = heldNotifications();
    if (held.isEmpty) return null;
    final ms = held
        .map((n) => _heldUntil[_keyOf(n)]!)
        .reduce((a, b) => a < b ? a : b);
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Forgets the snooze and hold of each key, saving once per map.
  void dropKeys(Iterable<String> keys) {
    var changed = false;
    var heldChanged = false;
    for (final key in keys) {
      if (_snoozedUntil.remove(key) != null) {
        changed = true;
        _onSnoozeRemoved?.call(key);
      }
      // A quiet-hours hold on a removed row would only be left behind.
      heldChanged = _heldUntil.remove(key) != null || heldChanged;
    }
    if (changed) saveSnoozed();
    if (heldChanged) saveHeld();
  }

  /// Forgets the snooze of [key]. Returns true when there was one.
  bool removeSnooze(String key) {
    final had = _snoozedUntil.remove(key) != null;
    if (had) {
      saveSnoozed();
      _onSnoozeRemoved?.call(key);
    }
    return had;
  }

  /// Forgets the hold of [key], saving when there was one.
  void removeHold(String key) {
    if (_heldUntil.remove(key) != null) saveHeld();
  }

  /// Moves the entries of [oldKey] to [newKey]: the snooze deadline is kept,
  /// the hold is only dropped (it is judged again by the caller).
  void moveKey(String oldKey, String newKey) {
    final snoozed = _snoozedUntil.remove(oldKey);
    if (snoozed != null) {
      _snoozedUntil[newKey] = snoozed;
      saveSnoozed();
      _onSnoozeMoved?.call(oldKey, newKey);
    }
    removeHold(oldKey);
  }

  /// Snoozes [key] until [untilMs], saves and re-arms the timer.
  void setSnooze(String key, int untilMs) {
    _snoozedUntil[key] = untilMs;
    saveSnoozed();
    expireSnoozed();
  }

  /// Holds [key] until [untilMs], saves and re-arms the timer (without telling
  /// the owner).
  void setHold(String key, int untilMs) {
    _heldUntil[key] = untilMs;
    saveHeld();
    expireHeld(notify: false);
  }

  /// Removes the holds [test] accepts, without saving. Returns true when any
  /// went.
  bool removeHeldWhere(bool Function(String key) test) {
    final before = _heldUntil.length;
    _heldUntil.removeWhere((k, _) => test(k));
    return _heldUntil.length != before;
  }

  /// Reads the schema 9 held map (stores without deadline columns only).
  /// Throws on bad JSON; the owner treats that as unreadable quiet hours.
  void readLegacyHeld(SharedPreferences prefs) {
    final raw = _store is DeadlineStore ? null : prefs.getString(_heldKey);
    if (raw != null) {
      final map = jsonDecode(raw);
      if (map is Map) {
        map.forEach((k, v) {
          if (k is String && v is int) _heldUntil[k] = v;
        });
      }
    }
  }

  /// Reads the schema 9 snoozed map (stores without deadline columns only).
  /// Throws on bad JSON.
  void readLegacySnoozed(SharedPreferences prefs) {
    final raw = _store is DeadlineStore ? null : prefs.getString(_snoozedKey);
    if (raw != null) {
      final map = jsonDecode(raw);
      if (map is Map) {
        map.forEach((k, v) {
          if (k is String && v is int) _snoozedUntil[k] = v;
        });
      }
    }
  }

  /// Forgets every hold without saving.
  void clearHeld() => _heldUntil.clear();

  /// Holds only mean something while a window can exist: with no window they
  /// are dropped (and saved). Then finished holds expire and the timer arms.
  void settleHolds() {
    if (!_quietHasWindow() && _heldUntil.isNotEmpty) {
      _heldUntil.clear();
      saveHeld();
    }
    expireHeld(notify: false);
  }

  Future<void> saveHeld() => _track(() async {
    if (await _saveDeadlines(held: true)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_heldKey, jsonEncode(_heldUntil));
    } catch (e) {
      debugPrint('NotificationProvider: could not save held list: $e');
    }
  });

  Future<void> saveSnoozed() => _track(() async {
    if (await _saveDeadlines(held: false)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_snoozedKey, jsonEncode(_snoozedUntil));
    } catch (e) {
      debugPrint('NotificationProvider: could not save snoozed list: $e');
    }
  });

  /// The entries of a deadline map that name a stored row, by row id.
  Map<int, int> _byRowId(Map<String, int> map) {
    final result = <int, int>{};
    for (final e in map.entries) {
      final at = e.key.lastIndexOf('#');
      final rowId = at < 0 ? null : int.tryParse(e.key.substring(at + 1));
      if (rowId != null) result[rowId] = e.value;
    }
    return result;
  }

  /// Writes the changes of the snooze (or hold) map to the store, one write at
  /// a time and from the map as it is when the write starts, so the latest
  /// state always wins. Returns false when the store has no deadline columns.
  Future<bool> _saveDeadlines({required bool held}) async {
    final store = _store;
    if (store is! DeadlineStore) return false;
    final deadlines = store as DeadlineStore;
    final run = _deadlineTail.then((_) async {
      final written = held ? _writtenHeld : _writtenSnoozed;
      final current = _byRowId(held ? _heldUntil : _snoozedUntil);
      final changes = <int, int?>{
        for (final e in current.entries)
          if (written[e.key] != e.value) e.key: e.value,
        for (final id in written.keys)
          if (!current.containsKey(id)) id: null,
      };
      if (changes.isEmpty) return;
      try {
        await (held
            ? deadlines.setHolds(changes)
            : deadlines.setSnoozes(changes));
        written
          ..clear()
          ..addAll(current);
      } catch (e) {
        debugPrint(
          'NotificationProvider: could not save ${held ? 'held' : 'snoozed'} '
          'list: $e',
        );
      }
    });
    _deadlineTail = run;
    await run;
    return true;
  }

  /// Takes the snooze and hold deadlines stored with [rows] into the maps (what
  /// is in memory wins), applies the quiet-hours rule that holds only mean
  /// something while a window can exist, and arms the timers.
  void adopt(List<Notification> rows) {
    if (_store is! DeadlineStore) return;
    for (final row in rows) {
      final key = '${row.packageName}|${row.id}#${row.rowId}';
      final snoozed = row.snoozedUntil;
      if (snoozed != null) {
        _snoozedUntil.putIfAbsent(key, () => snoozed);
        _writtenSnoozed[row.rowId] = snoozed;
      }
      final held = row.heldUntil;
      if (held != null) {
        _heldUntil.putIfAbsent(key, () => held);
        _writtenHeld[row.rowId] = held;
      }
    }
    settleHolds();
    expireSnoozed();
  }

  /// Removes the schema 9 snooze and hold keys from SharedPreferences. Runs
  /// after the first successful database read, so the migration that moves
  /// them into the columns has run (it reads them when the database opens).
  /// Normally the migration removed them already; this covers a crash between
  /// its commit and that removal.
  Future<void> removeLegacyKeys() async {
    if (_legacyDeadlineKeysChecked || _store is! DeadlineStore) return;
    _legacyDeadlineKeysChecked = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_snoozedKey);
      await prefs.remove(_heldKey);
    } catch (e) {
      debugPrint('NotificationProvider: could not remove old deadlines: $e');
    }
  }

  /// Drops finished holds and arms a timer for the next one to end. Items
  /// whose hold ended simply show in the main list again.
  void expireHeld({bool notify = true}) {
    if (_isDisposed()) return;
    _holdTimer?.cancel();
    _holdTimer = null;
    final now = _clock().millisecondsSinceEpoch;
    final before = _heldUntil.length;
    _heldUntil.removeWhere((_, until) => until <= now);
    if (_heldUntil.length != before) {
      saveHeld();
      if (notify) _onExpired();
    }
    if (_heldUntil.isEmpty) return;
    final next = _heldUntil.values.reduce((a, b) => a < b ? a : b);
    _holdTimer = Timer(Duration(milliseconds: next - now + 50), expireHeld);
  }

  /// Drops finished snoozes and arms a timer for the next one to end.
  void expireSnoozed() {
    if (_isDisposed()) return;
    _snoozeTimer?.cancel();
    _snoozeTimer = null;
    final now = _wallClock().millisecondsSinceEpoch;
    final before = _snoozedUntil.length;
    _snoozedUntil.removeWhere((_, until) => until <= now);
    if (_snoozedUntil.length != before) {
      saveSnoozed();
      _onExpired();
    }
    if (_snoozedUntil.isEmpty) return;
    final next = _snoozedUntil.values.reduce((a, b) => a < b ? a : b);
    _snoozeTimer = Timer(
      Duration(milliseconds: next - now + 50),
      expireSnoozed,
    );
  }

  /// Cancels both timers.
  void dispose() {
    _snoozeTimer?.cancel();
    _holdTimer?.cancel();
  }
}

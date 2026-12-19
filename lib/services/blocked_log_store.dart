import 'dart:async' show Completer;
import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

import '../models/blocked_entry.dart' show BlockedEntry;

/// Keeps a short log of notifications that were dropped, in SharedPreferences
/// as one JSON list, newest first.
///
/// Privacy: the log holds message text. It stays on this device, never goes
/// into the database, an export or any network call, keeps at most
/// [maxEntries] entries of [maxAge], and the user can clear it from the
/// Blocked log screen. Bodies are cut to [BlockedEntry.maxBodyLength].
class BlockedLogStore {
  static const _key = 'blocked_log_v1';
  static const maxEntries = 200;
  static const maxAge = Duration(days: 7);

  // Every change reads then writes the whole list. The service and the provider
  // each hold a store, so the changes of all stores run one after another.
  static Future<void> _queue = Future<void>.value();

  /// A widget test can end with a change still queued in its fake-async zone,
  /// which would block every later change. Tests reset the queue in setUp.
  @visibleForTesting
  static void debugResetQueue() => _queue = Future<void>.value();

  Future<T> _serial<T>(Future<T> Function() task) {
    final done = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        done.complete(await task());
      } catch (e, stack) {
        done.completeError(e, stack);
      }
    });
    return done.future;
  }

  /// The entries, newest first, without the ones older than [maxAge].
  Future<List<BlockedEntry>> load({DateTime? now}) =>
      _serial(() => _read(now ?? DateTime.now()));

  /// Adds [entry] on top. An older entry for the same item is replaced, so a
  /// progress notification that updates many times takes one place.
  Future<void> add(BlockedEntry entry, {DateTime? now}) => _serial(() async {
    final list = await _read(now ?? DateTime.now());
    list.removeWhere((e) => e.identity == entry.identity);
    list.insert(0, entry);
    await _write(list.take(maxEntries).toList());
  });

  /// Removes every entry for which [test] is true. Returns how many.
  Future<int> removeWhere(
    bool Function(BlockedEntry entry) test, {
    DateTime? now,
  }) => _serial(() async {
    final list = await _read(now ?? DateTime.now());
    final before = list.length;
    list.removeWhere(test);
    if (list.length != before) await _write(list);
    return before - list.length;
  });

  Future<void> clear() => _serial(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  });

  Future<List<BlockedEntry>> _read(DateTime now) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final cutoff = now.subtract(maxAge);
      final list =
          decoded
              .map(BlockedEntry.tryParse)
              .whereType<BlockedEntry>()
              .where((e) => e.blockedAt.isAfter(cutoff))
              .toList();
      list.sort((a, b) => b.blockedAt.compareTo(a.blockedAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> _write(List<BlockedEntry> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(list.map((e) => e.toJson()).toList()),
    );
  }
}

import 'dart:async' show Completer;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

import '../utils/history_retention.dart'
    show
        encodeRetentionOverrides,
        historyRetentionOverridesKey,
        parseRetentionOverrides;
import 'notification_store.dart' show NotificationStore;

/// History retention: the default and per-app keep-days, how they are read from
/// and written to SharedPreferences, and when history is pruned. A plain
/// collaborator of the provider; it never notifies, the provider does.
class RetentionController {
  RetentionController({
    required NotificationStore store,
    DateTime Function()? now,
  }) : _store = store,
       _now = now ?? DateTime.now;

  final NotificationStore _store;
  final DateTime Function() _now;

  /// How often history is read again (and pruned) while the app stays alive.
  static const pruneInterval = Duration(hours: 1);

  int _historyDays = 7;

  /// Per-app history retention in days (0 = forever), last read from
  /// SharedPreferences. Null until read once without error.
  Map<String, int>? _overrides;
  Future<void> _write = Future<void>.value();

  /// When history was last pruned and with which retention settings. Pruning
  /// deletes rows in the database, so it runs once per app start, at most once
  /// an hour after that, and at once when a retention setting changed. Reading
  /// history (settings screens, import, restore) does not prune every time.
  DateTime? _lastPruneAt;
  String? _lastPruneKey;

  /// When history was last read through the provider's `loadHistory` (which
  /// prunes when due). An archive reloads once this is older than
  /// [pruneInterval]. A retention change clears it, so the next archive applies
  /// the change.
  DateTime? lastHistoryLoadAt;

  /// How many days history is kept for apps without their own setting.
  /// 0 means forever.
  int get historyDays => _historyDays;

  /// Reads the default days from [prefs] (7 when unset), at start.
  void readHistoryDays(SharedPreferences prefs) {
    _historyDays = prefs.getInt('historyDays') ?? 7;
  }

  /// True when history was never read or the last read is an hour old.
  bool get historyReloadDue {
    final last = lastHistoryLoadAt;
    return last == null || _now().difference(last) >= pruneInterval;
  }

  bool _pruneDue(String key) {
    final last = _lastPruneAt;
    return last == null ||
        key != _lastPruneKey ||
        _now().difference(last) >= pruneInterval;
  }

  // The debug strings below (and elsewhere in this file) still start with
  // `NotificationProvider:`: they were moved here from the provider unchanged,
  // byte for byte on purpose, so log searches keep working.

  /// Re-reads the retention settings so changes from the settings screens take
  /// effect without restarting the app. Never throws.
  Future<void> refreshSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _historyDays = prefs.getInt('historyDays') ?? _historyDays;
      final overrides = parseRetentionOverrides(
        prefs.getString(historyRetentionOverridesKey),
      );
      if (overrides == null) {
        debugPrint(
          'NotificationProvider: Per-app retention setting is unreadable, '
          '${_overrides == null ? 'skipping pruning' : 'using the last good value'}.',
        );
      } else {
        _overrides = overrides;
      }
    } catch (e) {
      debugPrint(
        'NotificationProvider: Failed to read retention preferences, using existing values ($_historyDays): $e',
      );
    }
  }

  /// Deletes history older than the retention settings, when a prune is due.
  /// Throws what the store throws, so the caller can retry the read.
  Future<void> pruneIfDue() async {
    // Without the per-app settings we cannot tell which apps the user
    // wanted kept longer, so nothing is deleted this time.
    final overrides = _overrides;
    final pruneKey =
        '$_historyDays|${encodeRetentionOverrides(overrides ?? const {})}';
    if (overrides != null && _pruneDue(pruneKey)) {
      final now = _now();
      DateTime? cutoffFor(int days) =>
          days > 0 ? now.subtract(Duration(days: days)) : null;
      final defaultCutoff = cutoffFor(_historyDays);
      final overrideCutoffs = {
        for (final e in overrides.entries) e.key: cutoffFor(e.value),
      };
      if (defaultCutoff != null ||
          overrideCutoffs.values.any((c) => c != null)) {
        await _store.pruneHistory(
          defaultCutoff: defaultCutoff,
          overrideCutoffs: overrideCutoffs,
        );
      }
      _lastPruneAt = now;
      _lastPruneKey = pruneKey;
    }
  }

  /// Per-app history retention in days, by package name. 0 means forever.
  /// Apps without an entry use the global setting.
  Future<Map<String, int>> overrides() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return parseRetentionOverrides(
            prefs.getString(historyRetentionOverridesKey),
          ) ??
          <String, int>{};
    } catch (e) {
      debugPrint('NotificationProvider: Could not read retention: $e');
      return <String, int>{};
    }
  }

  /// Sets how long history of one app is kept; [days] 0 means forever and
  /// null removes the override, so the global setting applies again.
  ///
  /// Nothing is deleted here. Older entries go at the next history cleanup,
  /// which skips saved entries.
  Future<void> setOverride(String packageName, int? days) {
    if (packageName.trim().isEmpty) {
      throw ArgumentError.value(
        packageName,
        'packageName',
        'must not be blank',
      );
    }
    if (days != null && days < 0) {
      throw ArgumentError.value(days, 'days', 'must not be negative');
    }
    return _serial(() async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(historyRetentionOverridesKey);
      final current = parseRetentionOverrides(raw);
      if (current == null) {
        // Never overwrite a value we cannot read: it may hold other apps. Only
        // [resetOverrides] replaces it.
        throw StateError('Stored retention settings are unreadable');
      }
      if (days == null) {
        current.remove(packageName);
      } else {
        current[packageName] = days;
      }
      final saved = await prefs.setString(
        historyRetentionOverridesKey,
        encodeRetentionOverrides(current),
      );
      if (!saved) throw StateError('Could not save retention settings');
      _overrides = current;
      // The next archive reads history again, which prunes with the new setting.
      lastHistoryLoadAt = null;
    });
  }

  /// Runs [task] after the earlier retention writes. Writes run one after
  /// another so two quick changes do not lose one.
  Future<T> _serial<T>(Future<T> Function() task) {
    final done = Completer<T>();
    _write = _write.then((_) async {
      try {
        done.complete(await task());
      } catch (e, stack) {
        done.completeError(e, stack);
      }
    });
    return done.future;
  }

  /// True when the stored per-app settings cannot be read. History cleanup is
  /// paused until [resetOverrides] clears them.
  Future<bool> settingsUnreadable() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return parseRetentionOverrides(
            prefs.getString(historyRetentionOverridesKey),
          ) ==
          null;
    } catch (e) {
      debugPrint('NotificationProvider: Could not read retention: $e');
      return false;
    }
  }

  /// Removes every per-app setting, so all apps use the default retention. The
  /// only way to replace an unreadable stored value. The caller runs the
  /// history cleanup that was paused.
  Future<void> resetOverrides() => _serial(() async {
    final prefs = await SharedPreferences.getInstance();
    final removed = await prefs.remove(historyRetentionOverridesKey);
    if (!removed) throw StateError('Could not reset retention settings');
    _overrides = <String, int>{};
  });

  /// Adds [incoming] settings for apps without a local one, skipping any that
  /// would keep history for less time than the default. Returns how many
  /// were added; [unreadable] is true when the stored value cannot be read, in
  /// which case it is left untouched.
  Future<({int applied, bool unreadable})> merge(Map<String, int> incoming) =>
      _serial(() async {
        final prefs = await SharedPreferences.getInstance();
        final current = parseRetentionOverrides(
          prefs.getString(historyRetentionOverridesKey),
        );
        if (current == null) return (applied: 0, unreadable: true);
        final defaultDays = prefs.getInt('historyDays') ?? _historyDays;
        var applied = 0;
        for (final e in incoming.entries) {
          if (e.key.trim().isEmpty || e.value < 0) continue;
          if (current.containsKey(e.key)) continue; // the local choice wins
          // An import may only keep history longer than this phone's default,
          // never shorten it, because the next cleanup would delete the older
          // rows.
          final keepsAtLeastDefault =
              e.value == 0 || (defaultDays != 0 && e.value >= defaultDays);
          if (!keepsAtLeastDefault) continue;
          current[e.key] = e.value;
          applied++;
        }
        if (applied == 0) return (applied: 0, unreadable: false);
        final saved = await prefs.setString(
          historyRetentionOverridesKey,
          encodeRetentionOverrides(current),
        );
        if (!saved) throw StateError('Could not save retention settings');
        _overrides = current;
        return (applied: applied, unreadable: false);
      });
}

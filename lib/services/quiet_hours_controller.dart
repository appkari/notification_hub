import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

import '../models/notification_model.dart' show AppNotification;
import '../utils/quiet_hours.dart' show DigestSummary, QuietHoursConfig;
import 'deadline_ledger.dart' show DeadlineLedger;
import 'rule_engine.dart' show StoredRule, evaluateRules;

/// Quiet hours, the low-priority app list and the digest of what is held.
///
/// Owns the settings state (the window, the "could not be read" flag and the
/// low-priority set), reads and saves it, and releases holds kept in the
/// [DeadlineLedger] when the settings change. A plain object: the provider
/// builds it and delegates to it.
class QuietHoursController {
  QuietHoursController({
    required DeadlineLedger ledger,
    required List<StoredRule> Function() rules,
    required void Function() onChanged,
    required void Function() onReleased,
  }) : _ledger = ledger,
       _rules = rules,
       _onChanged = onChanged,
       _onReleased = onReleased;

  final DeadlineLedger _ledger;
  final List<StoredRule> Function() _rules;

  /// The owner's notifyListeners.
  final void Function() _onChanged;

  /// Called after a release, before [_onChanged] (the summary notification).
  final void Function() _onReleased;

  static const lowPriorityKey = 'quiet_hours_low_priority_apps';

  QuietHoursConfig _config = QuietHoursConfig.disabled;
  bool _unreadable = false;
  Set<String> _lowPriorityApps = {};

  /// Quiet hours settings. Off until the user turns them on.
  QuietHoursConfig get config => _config;

  /// True when the saved settings could not be read or were out of range.
  bool get unreadable => _unreadable;

  /// The live low-priority set (replaced, never changed in place).
  Set<String> get lowPriorityApps => _lowPriorityApps;

  bool isLowPriority(String packageName) =>
      _lowPriorityApps.contains(packageName);

  /// Notifications held right now (newest first).
  List<AppNotification> get heldNotifications => _ledger.heldNotifications();

  /// One summary of everything held now.
  DigestSummary get digestSummary => _ledger.digestSummary;

  /// When the earliest running hold ends, or null when nothing is held.
  DateTime? get digestReleaseAt => _ledger.digestReleaseAt;

  /// Reads quiet hours settings. Any problem leaves quiet hours off.
  void load(SharedPreferences prefs) {
    final read = QuietHoursConfig.read(prefs);
    _config = read.config;
    _unreadable = read.unreadable;
    try {
      _lowPriorityApps = (prefs.getStringList(lowPriorityKey) ?? []).toSet();
      _ledger.readLegacyHeld(prefs);
    } catch (e) {
      // Holding nothing is the safe answer when the lists cannot be read.
      debugPrint('NotificationProvider: could not read quiet hours: $e');
      _lowPriorityApps = {};
      _ledger.clearHeld();
      _config = QuietHoursConfig.disabled;
      _unreadable = true;
    }
    // Holds only mean something while a window can exist. With unreadable,
    // invalid or switched-off settings nothing may stay hidden.
    _ledger.settleHolds();
  }

  /// Moves everything held into the main list now. Nothing is deleted.
  Future<void> releaseHeld({bool Function(String key)? only}) async {
    if (!_ledger.removeHeldWhere((k) => only == null || only(k))) return;
    await _ledger.saveHeld();
    _ledger.expireHeld(notify: false);
    _onReleased();
    _onChanged();
  }

  /// Saves new quiet hours settings. Held items are released first, so a
  /// change (including turning the feature off) never leaves anything hidden.
  Future<void> setQuietHours(QuietHoursConfig config) async {
    if (!config.isValid) return;
    _config = config;
    _unreadable = false;
    final release = releaseHeld();
    _onChanged();
    try {
      final prefs = await SharedPreferences.getInstance();
      await config.write(prefs);
    } catch (e) {
      debugPrint('NotificationProvider: could not save quiet hours: $e');
    }
    await release;
  }

  /// Marks or unmarks an app as low priority. Unmarking releases what is held
  /// from that app.
  Future<void> setLowPriority(String packageName, bool value) async {
    final next = {..._lowPriorityApps};
    if (value ? !next.add(packageName) : !next.remove(packageName)) return;
    _lowPriorityApps = next;
    _onChanged();
    if (!value) {
      await releaseHeld(only: (k) => k.startsWith('$packageName|'));
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(lowPriorityKey, next.toList()..sort());
    } catch (e) {
      debugPrint('NotificationProvider: could not save low priority: $e');
    }
  }

  /// True when an enabled "important" rule matches [n].
  bool isImportant(AppNotification n) =>
      evaluateRules(_rules(), n, DateTime.now()).important;
}

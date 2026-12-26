import 'package:flutter/foundation.dart' show debugPrint;

import '../database/app_database.dart' show NotificationsCompanion;
import '../models/blocked_entry.dart' show BlockedEntry;
import '../models/notification_model.dart' show AppNotification;
import '../utils/quiet_hours.dart' show QuietHoursConfig;
import 'deadline_ledger.dart' show DeadlineLedger;
import 'ingest_pipeline.dart' show IngestAction, IngestPipeline;
import 'notification_store.dart' show NotificationStore;
import 'rule_engine.dart' show StoredRule;

/// What [InboxIngest.restoreBlocked] did.
enum RestoreResult { restored, newerExists }

/// The live capture path: one event from the listener (a post or a removal)
/// and the carrying out of [IngestPipeline]'s decision on the stored rows.
/// Owns the throttle of its debug log; the lists, the maps and the queue stay
/// the provider's and are reached through callbacks, so every list is read at
/// the moment it is used (the provider replaces them while awaiting). A plain
/// collaborator: it never notifies on its own, the provider does (through
/// [onChanged] and [scheduleNotify]), and it never queues: the provider runs
/// each call inside its serial queue.
class InboxIngest {
  InboxIngest({
    required NotificationStore store,
    required DeadlineLedger ledger,
    required Map<String, Set<String>> foldedTrayKeys,
    required Map<String, String> liveIcons,
    required Duration repeatWindow,
    required List<AppNotification> Function() active,
    required List<StoredRule> Function() rules,
    required bool Function() collapseRepeats,
    required QuietHoursConfig Function() quiet,
    required Set<String> Function() lowPriorityApps,
    required String Function(AppNotification n) keyOf,
    required bool Function(AppNotification a, AppNotification b) sameRow,
    bool Function(String key)? keepsSnooze,
    Future<bool> Function(AppNotification n)? cameBackFromShade,
    required NotificationsCompanion Function(AppNotification n) toActiveRow,
    required int Function() newRowId,
    required Future<void> Function() awaitStartup,
    required Future<void> Function(String packageName, String iconData)
    cacheIcon,
    required bool Function() removeIfSourceAppRemoves,
    required bool Function() removeSystemTrayNotification,
    required Future<void> Function(String? key) removeSavedFromSystemTray,
    required void Function(AppNotification n) logBlocked,
    required Future<void> Function(AppNotification n) deleteRow,
    required Future<void> Function(AppNotification n) addToHistory,
    required Future<int> Function(bool Function(BlockedEntry entry) test)
    removeBlocked,
    required void Function() updateSummary,
    required void Function() scheduleNotify,
    required void Function() onChanged,
    required bool Function() isDisposed,
    required DateTime Function() clock,
    DateTime Function()? wallClock,
  }) : _keepsSnoozeTest = keepsSnooze,
       _cameBackFromShade = cameBackFromShade,
       _store = store,
       _ledger = ledger,
       _foldedTrayKeys = foldedTrayKeys,
       _liveIcons = liveIcons,
       _repeatWindow = repeatWindow,
       _active = active,
       _rules = rules,
       _collapseRepeats = collapseRepeats,
       _quiet = quiet,
       _lowPriorityApps = lowPriorityApps,
       _keyOf = keyOf,
       _sameRow = sameRow,
       _toDbNotification = toActiveRow,
       _newRowId = newRowId,
       _awaitStartup = awaitStartup,
       _cacheIcon = cacheIcon,
       _removeIfSourceAppRemoves = removeIfSourceAppRemoves,
       _removeSystemTrayNotification = removeSystemTrayNotification,
       _removeSavedFromSystemTray = removeSavedFromSystemTray,
       _logBlocked = logBlocked,
       _deleteRow = deleteRow,
       _addToHistory = addToHistory,
       _removeBlocked = removeBlocked,
       _updateSummary = updateSummary,
       _scheduleNotify = scheduleNotify,
       _onChanged = onChanged,
       _isDisposed = isDisposed,
       _clock = clock,
       _wallClock = wallClock ?? DateTime.now;

  final NotificationStore _store;
  final DeadlineLedger _ledger;

  /// Tray keys of earlier posts folded into a row, as "package|id" to keys.
  /// The provider's map: the same instance is shared with the mutations.
  final Map<String, Set<String>> _foldedTrayKeys;

  /// App icons the native side sent earlier in this session, by package.
  final Map<String, String> _liveIcons;
  final Duration _repeatWindow;
  final List<AppNotification> Function() _active;
  final List<StoredRule> Function() _rules;
  final bool Function() _collapseRepeats;
  final QuietHoursConfig Function() _quiet;
  final Set<String> Function() _lowPriorityApps;
  final String Function(AppNotification n) _keyOf;
  final bool Function(AppNotification a, AppNotification b) _sameRow;
  final NotificationsCompanion Function(AppNotification n) _toDbNotification;
  final int Function() _newRowId;

  /// Waits for the first load (bounded); events must not overtake it.
  final Future<void> Function() _awaitStartup;
  final Future<void> Function(String packageName, String iconData) _cacheIcon;
  final bool Function() _removeIfSourceAppRemoves;
  final bool Function() _removeSystemTrayNotification;
  final Future<void> Function(String? key) _removeSavedFromSystemTray;
  final void Function(AppNotification n) _logBlocked;
  final Future<void> Function(AppNotification n) _deleteRow;
  final Future<void> Function(AppNotification n) _addToHistory;
  final Future<int> Function(bool Function(BlockedEntry entry) test)
  _removeBlocked;
  final void Function() _updateSummary;
  final void Function() _scheduleNotify;
  final void Function() _onChanged;
  final bool Function() _isDisposed;
  final bool Function(String key)? _keepsSnoozeTest;
  final Future<bool> Function(AppNotification n)? _cameBackFromShade;
  final DateTime Function() _clock;
  final DateTime Function() _wallClock;

  // Rate limiting for debug logs
  DateTime? _lastLogTime;
  String? _lastLoggedNotificationId;

  /// True while the user's own snooze of this key is running.
  bool _keepsSnooze(String key) => _keepsSnoozeTest?.call(key) ?? false;

  /// Forgets the snooze of [n]. Returns true when there was one.
  bool _removeSnooze(AppNotification n) => _ledger.removeSnooze(_keyOf(n));

  /// A tray key that is posted again is live again, so it must no longer be
  /// cancelled together with the row it was once folded into: apps reuse ids
  /// for unrelated messages.
  void _forgetFoldedTrayKey(String? key) {
    if (key == null || _foldedTrayKeys.isEmpty) return;
    _foldedTrayKeys.removeWhere((_, keys) {
      keys.remove(key);
      return keys.isEmpty;
    });
  }

  /// Saves one new or updated notification, after the rules had their say.
  /// Returns whether the app now holds it (a row stored, updated or folded);
  /// false when a rule ignored it, so the caller leaves it in the tray.
  Future<bool> ingestSaved(
    AppNotification notification,
    bool shouldLog, {
    bool applyRules = true,
  }) async {
    _forgetFoldedTrayKey(notification.key);
    // The pure decision (see [IngestPipeline.decide]); everything below only
    // carries it out. Nothing changes the rows between the two.
    final decision = IngestPipeline.decide(
      post: notification,
      rows: _active(),
      rules: _rules(),
      applyRules: applyRules,
      collapseRepeats: _collapseRepeats(),
      repeatWindow: _repeatWindow,
      quiet: _quiet(),
      lowPriorityApps: _lowPriorityApps(),
      now: _clock(),
      wallNowMs: _wallClock().millisecondsSinceEpoch,
    );
    final isUpdate = decision.action == IngestAction.update;
    if (decision.action == IngestAction.ignore) {
      // A rule says not to keep this one. Note it in the blocked log.
      _logBlocked(notification);
      if (shouldLog) {
        debugPrint(
          'NotificationProvider: Notification \\${notification.id} ignored by a rule.',
        );
      }
      if (decision.index != -1) {
        // The stored version must not stay once the new text is ignored.
        final gone = _active()[decision.index];
        _active().removeWhere((n) => _sameRow(n, gone));
        _removeSnooze(gone);
        _ledger.removeHold(_keyOf(gone));
        await _deleteRow(gone);
      }
      return false;
    }

    AppNotification? folded;
    int? carriedSnooze;
    if (decision.action == IngestAction.lateRepeat) {
      // A late, older copy: nothing to show, but its tray entry must still
      // go when the row is dismissed.
      final existing = _active()[decision.index];
      final k = notification.key;
      if (k != null) {
        (_foldedTrayKeys[_keyOf(existing)] ??= <String>{}).add(k);
      }
      return true;
    }
    if (decision.action == IngestAction.staleReplay) {
      // A replayed post older than the stored one must not overwrite it.
      return true;
    }
    final repeatIdx =
        decision.action == IngestAction.fold ? decision.index : -1;
    if (repeatIdx != -1) {
      folded = _active()[repeatIdx];
      carriedSnooze = _ledger.snoozeDeadline(_keyOf(folded));
    }

    // The row this post is stored in. A folded post takes over the row of the
    // earlier one (same row id, new text and id), so its snooze, hold and tray
    // keys stay with it; a new message gets a row id of its own.
    late final AppNotification stored;
    // What this post replaces, if anything.
    final earlier = folded ?? (isUpdate ? _active()[decision.index] : null);
    if (folded != null) {
      final oldKey = _keyOf(folded);
      final keys = _foldedTrayKeys.remove(oldKey) ?? <String>{};
      final oldTrayKey = folded.key;
      if (oldTrayKey != null) keys.add(oldTrayKey);
      stored = notification.copyWith(
        iconData: notification.iconData ?? folded.iconData,
        saved: folded.saved,
        rowId: folded.rowId ?? _newRowId(),
      );
      // The key names the id too, so the row's entries move to the new key:
      // the original snooze deadline is kept (not restarted), the hold is
      // judged again below, and no entry stays behind under the old key.
      final newKey = _keyOf(stored);
      if (keys.isNotEmpty) _foldedTrayKeys[newKey] = keys;
      if (newKey != oldKey) {
        _ledger.moveKey(oldKey, newKey);
      }
      _active()[repeatIdx] = stored;
      if (shouldLog) {
        debugPrint(
          'NotificationProvider: Notification \${notification.id} repeats \${folded.id}, folded into it.',
        );
      }
    } else if (isUpdate) {
      final existing = _active()[decision.index];
      // Ongoing notification updated in place (e.g. download/install progress).
      // A replayed post has no icon; keep the one already known.
      // The incoming post never carries the user's bookmark, so keep it.
      stored = notification.copyWith(
        iconData: notification.iconData ?? existing.iconData,
        saved: existing.saved,
        rowId: existing.rowId ?? _newRowId(),
      );
      _active()[decision.index] = stored;
      if (shouldLog) {
        debugPrint(
          'NotificationProvider: Updated existing notification \\${notification.id} in place.',
        );
      }
    } else {
      // New notification - insert at top
      stored = notification.copyWith(rowId: _newRowId());
      _active().insert(0, stored);
      if (shouldLog) {
        debugPrint(
          'NotificationProvider: Inserting new notification \\${notification.id} into database...',
        );
      }
    }

    if (decision.snoozeMinutes == null) {
      // An older snooze on this row must not hide the new post. The user's own
      // snooze stays while the same text is only posted again.
      final sameText =
          earlier != null &&
          earlier.title == stored.title &&
          earlier.body == stored.body;
      if (!sameText || !_keepsSnooze(_keyOf(stored))) _removeSnooze(stored);
    } else {
      final key = _keyOf(stored);
      final running = _ledger.snoozeDeadline(key);
      // A running snooze is not pushed back by each update of the same item.
      if (decision.restartRunningSnooze) {
        _ledger.setSnooze(key, decision.snoozeUntilMs);
      } else if (running == null || running <= decision.snoozeNowMs) {
        // Android giving back what it held is the end of the snooze, not a
        // reason for another.
        if (!(await _cameBackFromShade?.call(stored) ?? false)) {
          _ledger.setSnooze(key, decision.snoozeUntilMs);
        }
      }
    }
    // Quiet hours: judged on every post, so an older hold for the same app and
    // id never outlives the window it was made for.
    final holdEnd = decision.holdEnd;
    final holdKey = _keyOf(stored);
    if (holdEnd == null) {
      _ledger.removeHold(holdKey);
    } else {
      _ledger.setHold(holdKey, holdEnd.millisecondsSinceEpoch);
    }
    // One write: a new row, or the same row id rewritten (an update, or a fold
    // that gives the row its new id). Nothing else needs deleting.
    await _store.insertNotification(_toDbNotification(stored));
    if (folded != null && carriedSnooze != null) _ledger.saveSnoozed();
    if (shouldLog) {
      debugPrint(
        'NotificationProvider: Notification \\${notification.id} saved to database.',
      );
    }
    return true;
  }

  Future<void> handleEvent(AppNotification notification) async {
    // A hung start must not stall the queue for ever.
    await _awaitStartup();
    if (_isDisposed()) return;
    // Rate limiting for debug logs - only log once per second for the same notification
    final now = _wallClock();
    final shouldLog =
        _lastLogTime == null ||
        _lastLoggedNotificationId != notification.id ||
        now.difference(_lastLogTime!).inSeconds >= 1;

    if (shouldLog && notification.title.isNotEmpty) {
      debugPrint(
        'Provider received notification: \\${notification.title} from \\${notification.packageName}',
      );
      _lastLogTime = now;
      _lastLoggedNotificationId = notification.id;
    }

    if (notification.isRemoved) {
      await _handleRemovalEvent(notification, shouldLog);
    } else {
      if (notification.iconData == null) {
        final known = _liveIcons[notification.packageName];
        if (known != null) {
          notification = notification.copyWith(iconData: known);
        }
      }
      if (notification.iconData != null) {
        try {
          await _cacheIcon(notification.packageName, notification.iconData!);
        } catch (e) {
          debugPrint('NotificationProvider: Could not cache icon: $e');
        }
        if (_isDisposed()) return;
      }
      final kept = await ingestSaved(notification, shouldLog);
      // The app decided to keep it and has stored it: only now does it leave the
      // shade. One a rule ignored stays there, and is in the blocked log.
      if (kept &&
          !_isDisposed() &&
          notification.key != null &&
          _removeSystemTrayNotification()) {
        await _removeSavedFromSystemTray(notification.key);
      }
    }
    if (_isDisposed()) return;
    if (shouldLog) {
      debugPrint(
        'Provider notifications list now has \\${_active().length} items',
      );
    }
    _updateSummary();
    // Debounce UI rebuilds so rapid-fire updates (e.g. progress bars) are
    // coalesced into a single frame instead of causing continuous redraws.
    _scheduleNotify();
  }

  Future<void> _handleRemovalEvent(
    AppNotification notification,
    bool shouldLog,
  ) async {
    // Package, id and tray key name the row (see [IngestPipeline.liveIndex]):
    // sbn.id is not unique across apps, and a restored message of the same id
    // is not the one the app just removed.
    final idx = IngestPipeline.liveIndex(_active(), notification);
    if (idx == -1) return;
    if (!_removeIfSourceAppRemoves()) {
      if (shouldLog) {
        debugPrint(
          'NotificationProvider: Source app removed notification, but setting is off. Keeping in app.',
        );
      }
      return;
    }
    final removedNotif = _active()[idx].copyWith(isRemoved: true);
    await _addToHistory(removedNotif);
    await _deleteRow(removedNotif);
    // Other calls may have changed the list during the awaits above, so
    // remove by identity, not by the index found earlier.
    _active().removeWhere((n) => _sameRow(n, removedNotif));
    _removeSnooze(removedNotif);
    _ledger.removeHold(_keyOf(removedNotif));
    _foldedTrayKeys.remove(_keyOf(removedNotif));
    if (shouldLog) {
      debugPrint(
        'NotificationProvider: Notification \\${removedNotif.id} deleted from active database due to source app removal.',
      );
    }
    _onChanged();
  }

  /// Puts a blocked notification back among the visible ones. It is saved like
  /// any other notification; rules are not applied again, or the rule that hid
  /// it would hide it again. A visible notification of the same app and id that
  /// is newer than the entry is not overwritten: the result is
  /// [RestoreResult.newerExists] and the log entry stays. The caller queues it.
  Future<RestoreResult> restoreBlocked(BlockedEntry entry) async {
    final notification = entry.toNotification();
    final hasNewer = _active().any(
      (n) =>
          n.id == notification.id &&
          n.packageName == notification.packageName &&
          n.timestamp.isAfter(notification.timestamp),
    );
    if (hasNewer) return RestoreResult.newerExists;
    await ingestSaved(notification, false, applyRules: false);
    _active().sort((a, b) => b.timestamp.compareTo(a.timestamp));
    await _removeBlocked((e) => e.identity == entry.identity);
    _updateSummary();
    _onChanged();
    return RestoreResult.restored;
  }
}

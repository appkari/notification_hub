import 'package:flutter/foundation.dart' show debugPrint;

import '../database/app_database.dart'
    show NotificationHistoryCompanion, NotificationsCompanion;
import '../models/message_key.dart' show MessageKey;
import '../models/notification_model.dart' show AppNotification;
import 'notification_store.dart' show NotificationStore;

/// Taking messages out of the active list: dismissing one or many, clearing
/// all, an app or a channel, excluding an app, archiving to history and undo
/// (restore). Each path interleaves store writes, tray removal, edits of the
/// in-memory lists and notifications; the order is part of the behavior and is
/// kept exactly. A plain collaborator of the provider; it never notifies on its
/// own, the provider does (through [onChanged]), and the provider's serial
/// queue wraps the writes that need it.
class InboxMutations {
  InboxMutations({
    required NotificationStore store,
    required bool Function(AppNotification n) isSnoozed,
    required Map<String, Set<String>> foldedTrayKeys,
    required List<AppNotification> Function() active,
    required List<AppNotification> Function() history,
    required List<AppNotification> Function() visible,
    required String Function(AppNotification n) keyOf,
    required bool Function(AppNotification a, AppNotification b) sameRow,
    required NotificationHistoryCompanion Function(AppNotification n)
    toHistoryRow,
    required NotificationsCompanion Function(AppNotification n) toActiveRow,
    required int Function() newRowId,
    required Future<void> Function(String? key) removeFromSystemTray,
    required Future<void> Function(String packageName) excludeAppInService,
    required void Function(Iterable<AppNotification> items) dropSnoozes,
    required bool Function(AppNotification n) removeSnooze,
    required void Function(String key) removeHold,
    required void Function() updateSummary,
    required void Function() onChanged,
    required Future<void> Function() loadHistoryIfStale,
    required Future<void> Function() loadNotifications,
    required Future<void> Function() loadHistory,
    required bool Function() isDisposed,
  }) : _store = store,
       _isSnoozed = isSnoozed,
       _foldedTrayKeys = foldedTrayKeys,
       _active = active,
       _history = history,
       _visible = visible,
       _keyOf = keyOf,
       _sameRow = sameRow,
       _toHistoryRow = toHistoryRow,
       _toActiveRow = toActiveRow,
       _newRowId = newRowId,
       _removeFromSystemTray = removeFromSystemTray,
       _excludeAppInService = excludeAppInService,
       _dropSnoozes = dropSnoozes,
       _removeSnooze = removeSnooze,
       _removeHold = removeHold,
       _updateSummary = updateSummary,
       _onChanged = onChanged,
       _loadHistoryIfStale = loadHistoryIfStale,
       _loadNotifications = loadNotifications,
       _loadHistory = loadHistory,
       _isDisposed = isDisposed;

  final NotificationStore _store;

  /// Tray keys of earlier posts folded into a row, by row key. Shared with the
  /// provider, which fills it while ingesting.
  final bool Function(AppNotification n) _isSnoozed;
  final Map<String, Set<String>> _foldedTrayKeys;
  final List<AppNotification> Function() _active;
  final List<AppNotification> Function() _history;
  final List<AppNotification> Function() _visible;
  final String Function(AppNotification n) _keyOf;
  final bool Function(AppNotification a, AppNotification b) _sameRow;
  final NotificationHistoryCompanion Function(AppNotification n) _toHistoryRow;
  final NotificationsCompanion Function(AppNotification n) _toActiveRow;
  final int Function() _newRowId;
  final Future<void> Function(String? key) _removeFromSystemTray;
  final Future<void> Function(String packageName) _excludeAppInService;
  final void Function(Iterable<AppNotification> items) _dropSnoozes;
  final bool Function(AppNotification n) _removeSnooze;
  final void Function(String key) _removeHold;
  final void Function() _updateSummary;
  final void Function() _onChanged;
  final Future<void> Function() _loadHistoryIfStale;
  final Future<void> Function() _loadNotifications;
  final Future<void> Function() _loadHistory;
  final bool Function() _isDisposed;

  /// Deletes the stored row of [n]; other rows of its package and id stay.
  Future<void> deleteRow(AppNotification n) async {
    final rowId = n.rowId;
    if (rowId != null) await _store.deleteNotificationRow(rowId);
  }

  /// Removes [n] from the tray, and the earlier posts folded into it.
  Future<void> removeFromTray(AppNotification n) async {
    final folded = _foldedTrayKeys.remove(_keyOf(n));
    await _removeFromSystemTray(n.key);
    for (final key in folded ?? const <String>{}) {
      if (key != n.key) {
        await _removeFromSystemTray(key);
      }
    }
  }

  /// Clears all visible notifications, returns the cleared list for undo.
  /// Snoozed (hidden) ones and ones that arrive during the awaits are kept.
  Future<List<AppNotification>> clearAll() async {
    debugPrint('NotificationProvider: Clearing all notifications...');
    final cleared = List<AppNotification>.from(_visible());
    final clearedKeys = {for (final n in cleared) _keyOf(n)};
    // Add the snapshot to history in the database
    await archive(cleared);

    // Delete only the snapshot rows, never the whole table
    for (final n in cleared) {
      await deleteRow(n);
      // Only what was cleared leaves the shade: the rest there was not saved.
      await removeFromTray(n);
    }
    if (_isDisposed()) return cleared;

    // Remove only the snapshot items from the in-memory list
    _active().removeWhere((n) => clearedKeys.contains(_keyOf(n)));
    _updateSummary();
    _onChanged();
    return cleared;
  }

  /// Excludes an app from capture and removes its existing notifications.
  /// Returns the removed notifications so the caller can offer undo.
  Future<List<AppNotification>> excludeApp(String packageName) async {
    await _excludeAppInService(packageName);

    debugPrint(
      'NotificationProvider: Excluding app $packageName, removing existing notifications...',
    );

    // Remove existing notifications for this app from the active list
    final removed =
        _active().where((n) => n.packageName == packageName).toList();
    _active().removeWhere((n) => n.packageName == packageName);

    // Archive to history and clean up from DB / system tray
    await archive(removed);
    for (final notification in removed) {
      await removeFromTray(notification);
      await deleteRow(notification);
    }
    _dropSnoozes(removed);

    _updateSummary();
    _onChanged();

    debugPrint(
      'NotificationProvider: Removed ${removed.length} notifications for excluded app $packageName.',
    );
    return removed;
  }

  /// Clears the notifications of one app, returns the cleared list for undo.
  Future<List<AppNotification>> clearApp(String packageName) async {
    debugPrint(
      'NotificationProvider: Clearing notifications for app: $packageName...',
    );
    // Snoozed ones stay: the card does not show them, and they are due back.
    final appNotifications =
        _active()
            .where((n) => n.packageName == packageName && !_isSnoozed(n))
            .toList();
    final clearedKeys = {for (final n in appNotifications) _keyOf(n)};

    // Remove from in-memory list first to avoid intermediate rebuilds
    // while the dismissed Dismissible is still in the tree.
    _active().removeWhere((n) => clearedKeys.contains(_keyOf(n)));
    _updateSummary();
    _onChanged();

    // Archive to history and clean up system tray / DB
    await archive(appNotifications);
    for (final notification in appNotifications) {
      await removeFromTray(notification);
      await deleteRow(notification);
    }
    _dropSnoozes(appNotifications);

    return appNotifications;
  }

  /// Clears the notifications of one channel of an app.
  Future<void> clearChannel(String packageName, String channelId) async {
    final channelNotifications =
        _active()
            .where(
              (n) => n.packageName == packageName && n.channelId == channelId,
            )
            .toList();
    // Only these rows go from memory: others may arrive during the awaits.
    final clearedKeys = {for (final n in channelNotifications) _keyOf(n)};

    await archive(channelNotifications);
    for (final notification in channelNotifications) {
      await removeFromTray(notification);
      await deleteRow(notification);
    }

    _active().removeWhere((n) => clearedKeys.contains(_keyOf(n)));
    _dropSnoozes(channelNotifications);
    _updateSummary();
    _onChanged();
  }

  /// Dismisses one notification, see the provider's `removeNotification`.
  /// With [batch] the summary and listeners are left to the caller.
  Future<void> remove(
    String id,
    String? packageName, {
    int? rowId,
    bool batch = false,
  }) async {
    debugPrint('NotificationProvider: Removing notification with id: $id...');
    try {
      // Without a row id the newest match is taken: the live message when an
      // app reused an id.
      var index = -1;
      final active = _active();
      for (var i = 0; i < active.length; i++) {
        final n = active[i];
        if (n.id != id ||
            (packageName != null && n.packageName != packageName) ||
            (rowId != null && n.rowId != rowId)) {
          continue;
        }
        if (index == -1 || n.timestamp.isAfter(active[index].timestamp)) {
          index = i;
        }
      }
      if (index == -1) {
        debugPrint(
          'NotificationProvider: Notification $id not found, skipping removal.',
        );
        return;
      }
      final notification = active[index];

      // Persist to history DB and update in-memory history directly — avoids
      // a full DB reload (loadHistory) for every single notification removal.
      await _store.insertHistory(_toHistoryRow(notification));
      // The store keeps one row per message; so does the list.
      final archivedKey = MessageKey.of(notification).dedupeKey;
      _history().removeWhere((n) => MessageKey.of(n).dedupeKey == archivedKey);
      _history().insert(0, notification);

      await removeFromTray(notification);

      // Remove from active notifications (by identity: the list may have changed
      // during the awaits above, so the earlier index can point at another item).
      _active().removeWhere((n) => _sameRow(n, notification));
      _removeSnooze(notification);
      _removeHold(_keyOf(notification));
      // removeFromTray above already dropped the row's folded tray keys.
      debugPrint(
        'NotificationProvider: Deleting notification $id from active database...',
      );
      await deleteRow(notification);
      debugPrint(
        'NotificationProvider: Notification $id deleted from active database.',
      );
      if (!batch) {
        _updateSummary();
        _onChanged();
      }
    } catch (e) {
      debugPrint('NotificationProvider: Error removing notification $id: $e');
    }
  }

  /// Dismisses the rows with these package + id pairs (all rows of a pair).
  Future<List<AppNotification>> dismissMany(List<(String, String)> refs) {
    final wanted = refs.toSet();
    return _dismissRows(
      _active().where((n) => wanted.contains((n.packageName, n.id))).toList(),
    );
  }

  /// Dismisses exactly these rows (matched by row id).
  Future<List<AppNotification>> dismissItems(List<AppNotification> items) =>
      _dismissRows([
        for (final n in _active())
          if (items.any((m) => _sameRow(m, n))) n,
      ]);

  Future<List<AppNotification>> _dismissRows(
    List<AppNotification> targets,
  ) async {
    final removed = <AppNotification>[];
    for (final n in targets) {
      await remove(n.id, n.packageName, rowId: n.rowId, batch: true);
      final gone = !_active().any((m) => _sameRow(m, n));
      if (gone) removed.add(n);
    }
    if (removed.isNotEmpty && !_isDisposed()) {
      _updateSummary();
      _onChanged();
    }
    return removed;
  }

  /// Archives [notifications] to history, in the store and on the in-memory
  /// list, then reads history again when it is stale.
  Future<void> archive(List<AppNotification> notifications) async {
    for (final notification in notifications) {
      await _store.insertHistory(_toHistoryRow(notification));
      if (_isDisposed()) return;
      recordArchived(notification);
    }
    _onChanged();
    await _loadHistoryIfStale();
  }

  /// Saves one notification to history. The list in memory is updated in place
  /// (newest first, one entry per message, like the store). Pass
  /// [reloadHistory] only to force a full read.
  Future<void> addToHistory(
    AppNotification notification, {
    bool reloadHistory = false,
  }) async {
    debugPrint(
      'NotificationProvider: Adding notification \\${notification.id} to history database...',
    );
    await _store.insertHistory(_toHistoryRow(notification));
    debugPrint(
      'NotificationProvider: Notification \\${notification.id} added to history database.',
    );
    if (_isDisposed()) return;
    if (reloadHistory) {
      await _loadHistory();
    } else {
      recordArchived(notification);
      _onChanged();
      await _loadHistoryIfStale();
    }
  }

  /// Puts [notification] at the top of the in-memory history. It was archived
  /// just now, so it is inside any retention window. A copy of the same message
  /// (see [MessageKey]) is replaced, and keeps its bookmark, as the store does.
  void recordArchived(AppNotification notification) {
    final key = MessageKey.of(notification).dedupeKey;
    var saved = notification.saved;
    _history().removeWhere((n) {
      if (MessageKey.of(n).dedupeKey != key) return false;
      saved = saved || n.saved;
      return true;
    });
    _history().insert(
      0,
      saved == notification.saved
          ? notification
          : notification.copyWith(saved: saved),
    );
  }

  /// Brings one notification back from history (undo).
  Future<void> restoreOne(AppNotification notification) async {
    debugPrint(
      'NotificationProvider: Restoring notification ${notification.id} from history...',
    );
    await _store.restoreFromHistory([_restoredRow(notification)]);
    debugPrint(
      'NotificationProvider: Notification ${notification.id} deleted from history database.',
    );
    await _loadNotifications();
    await _loadHistory();
    debugPrint(
      'NotificationProvider: Notification ${notification.id} restored and lists reloaded.',
    );
  }

  /// Brings several notifications back from history (bulk undo).
  Future<void> restoreMany(List<AppNotification> notifications) async {
    debugPrint(
      'NotificationProvider: Restoring ${notifications.length} notifications from history...',
    );
    await _store.restoreFromHistory(notifications.map(_restoredRow).toList());
    await _loadNotifications();
    await _loadHistory();
    debugPrint(
      'NotificationProvider: ${notifications.length} notifications restored and lists reloaded.',
    );
  }

  /// The active row an undo brings back. It gets a row id of its own, so it
  /// never replaces a newer message under the same package and id, and no tray
  /// key: it is not in the tray any more, so its app cannot update or remove
  /// it, and its old key (which a newer post may be using) must not be used to
  /// cancel or open that other notification.
  NotificationsCompanion _restoredRow(AppNotification n) =>
      _toActiveRow(n.copyWith(rowId: _newRowId(), clearKey: true));
}

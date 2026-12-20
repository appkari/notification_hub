import 'package:flutter/foundation.dart' show debugPrint;

import '../database/app_database.dart'
    show Notification, NotificationHistoryData;
import '../models/notification_model.dart' show AppNotification;
import 'notification_store.dart' show NotificationStore;
import 'retention_controller.dart' show RetentionController;

/// Reading the inbox from the database: the active list (replace or merge with
/// what is in memory), the history, and loading more active rows page by page.
/// Owns the paging flags and the two read errors. A plain collaborator of the
/// provider; it never notifies on its own, the provider does (through
/// [onChanged]), and it reads and replaces the provider's lists through
/// callbacks.
class InboxLoader {
  InboxLoader({
    required NotificationStore store,
    required RetentionController retention,
    required AppNotification Function(Notification row) fromRow,
    required AppNotification Function(NotificationHistoryData row)
    fromHistoryRow,
    required String Function(AppNotification n) keyOf,
    required bool Function(
      AppNotification n,
      Set<String> excludedApps,
      Set<String> excludedChannels,
    )
    isAllowed,
    required Future<Set<String>> Function() excludedApps,
    required Future<Set<String>> Function() excludedChannels,
    required List<AppNotification> Function() active,
    required void Function(List<AppNotification> active) replaceActive,
    required void Function(List<AppNotification> history) replaceHistory,
    required void Function(int rowId) noteRowId,
    required void Function(List<Notification> rows) adoptStored,
    required bool Function() isDisposed,
    required Duration Function() retryDelay,
    required void Function() onActiveLoaded,
    required void Function() onChanged,
    DateTime Function()? now,
  }) : _store = store,
       _retention = retention,
       _fromRow = fromRow,
       _fromHistoryRow = fromHistoryRow,
       _keyOf = keyOf,
       _isAllowed = isAllowed,
       _excludedApps = excludedApps,
       _excludedChannels = excludedChannels,
       _active = active,
       _replaceActive = replaceActive,
       _replaceHistory = replaceHistory,
       _noteRowId = noteRowId,
       _adoptStored = adoptStored,
       _isDisposed = isDisposed,
       _retryDelay = retryDelay,
       _onActiveLoaded = onActiveLoaded,
       _onChanged = onChanged,
       _now = now ?? DateTime.now;

  final NotificationStore _store;
  final RetentionController _retention;
  final AppNotification Function(Notification row) _fromRow;
  final AppNotification Function(NotificationHistoryData row) _fromHistoryRow;
  final String Function(AppNotification n) _keyOf;
  final bool Function(
    AppNotification n,
    Set<String> excludedApps,
    Set<String> excludedChannels,
  )
  _isAllowed;
  final Future<Set<String>> Function() _excludedApps;
  final Future<Set<String>> Function() _excludedChannels;
  final List<AppNotification> Function() _active;
  final void Function(List<AppNotification> active) _replaceActive;
  final void Function(List<AppNotification> history) _replaceHistory;

  /// Raises the provider's last row id to [rowId] when it is higher.
  final void Function(int rowId) _noteRowId;

  /// Hands freshly read active rows to the deadline ledger.
  final void Function(List<Notification> rows) _adoptStored;
  final bool Function() _isDisposed;
  final Duration Function() _retryDelay;

  /// Called after every active read, before [_onChanged].
  final void Function() _onActiveLoaded;
  final void Function() _onChanged;
  final DateTime Function() _now;

  /// How many rows one "load more" page reads.
  static const pageSize = 20;

  bool _isLoadingMore = false;
  bool _hasMoreData = true; // Assuming initially there's more data to load
  int _paginationOffset = 0;
  String? _notificationsLoadError;
  String? _historyLoadError;

  bool get isLoadingMore => _isLoadingMore;
  bool get hasMoreData => _hasMoreData;

  /// Why the last active read failed (after one retry), or null.
  String? get notificationsLoadError => _notificationsLoadError;

  /// Why the last history read failed (after one retry), or null.
  String? get historyLoadError => _historyLoadError;

  /// Why the last database read failed (after one automatic retry), or null.
  String? get loadError => _notificationsLoadError ?? _historyLoadError;

  void setLoadingMore(bool value) => _isLoadingMore = value;

  void setHasMoreData(bool value) => _hasMoreData = value;

  /// With [merge], items already in memory (for example new ones from the
  /// listener) that are not in the database yet are kept.
  Future<void> loadNotifications({bool merge = false}) async {
    debugPrint('NotificationProvider: Loading notifications from database...');
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final dbNotifs = await _store.getAllNotifications();
        final exclusionSets = await Future.wait<Set<String>>([
          _excludedApps(),
          _excludedChannels(),
        ]);
        if (_isDisposed()) return;
        for (final row in dbNotifs) {
          _noteRowId(row.rowId);
        }
        _adoptStored(dbNotifs);
        final excludedApps = exclusionSets[0];
        final excludedChannels = exclusionSets[1];
        final loaded =
            dbNotifs
                .map(_fromRow)
                .where((n) => _isAllowed(n, excludedApps, excludedChannels))
                .toList();
        if (merge) {
          final loadedKeys = {for (final n in loaded) _keyOf(n)};
          // The in-memory copy of an item is at least as new as the stored one.
          final current = _active();
          final inMemory = {for (final n in current) _keyOf(n): n};
          _replaceActive([
            for (final n in loaded) inMemory[_keyOf(n)] ?? n,
            for (final n in current)
              if (!loadedKeys.contains(_keyOf(n))) n,
          ]);
        } else {
          _replaceActive(loaded);
        }
        _paginationOffset = dbNotifs.length;
        _active().sort((a, b) => b.timestamp.compareTo(a.timestamp));
        _notificationsLoadError = null;
        debugPrint(
          'NotificationProvider: Loaded ${_active().length} notifications from database (${dbNotifs.length - _active().length} filtered by exclusion).',
        );
        break;
      } catch (e) {
        // A failed read (locked or busy database) must not delete saved data.
        // Keep what is in memory, try once more, then report the error.
        debugPrint('NotificationProvider: Error loading notifications: $e');
        if (attempt == 0) {
          await Future<void>.delayed(_retryDelay());
          if (_isDisposed()) return;
        } else {
          _notificationsLoadError = 'Could not load notifications: $e';
        }
      }
    }
    _onActiveLoaded();
    _onChanged();
  }

  /// Reads history again when the last read is an hour old (or there was none).
  /// [reload] is the provider's own `loadHistory`.
  Future<void> loadHistoryIfStale(Future<void> Function() reload) async {
    final due = _retention.historyReloadDue;
    if (_isDisposed()) return;
    if (due) {
      await reload();
    }
  }

  Future<void> loadHistory() async {
    debugPrint('NotificationProvider: Loading history from database...');
    _retention.lastHistoryLoadAt = _now();
    // Re-read the retention settings so changes from the settings screens
    // take effect without restarting the app.
    await _retention.refreshSettings();
    if (_isDisposed()) return;

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _retention.pruneIfDue();
        // "Forever" (0), globally or for one app, is never pruned.
        final rows = await _store.getAllHistory();
        if (_isDisposed()) return;
        // Newest archived first: the order they were deleted in.
        rows.sort(
          (a, b) => (b.archivedAt ?? b.timestamp).compareTo(
            a.archivedAt ?? a.timestamp,
          ),
        );
        for (final row in rows) {
          // Archived rows share the id space of active ones: never hand out
          // an id that a history row holds (a restore brings the row back).
          _noteRowId(row.rowId);
        }
        _replaceHistory(rows.map(_fromHistoryRow).toList());
        _historyLoadError = null;
        debugPrint(
          'NotificationProvider: Loaded ${rows.length} history entries from database.',
        );
        break;
      } catch (e) {
        // Keep the saved history; a failed read must not delete it.
        debugPrint('NotificationProvider: Error loading history: $e');
        if (attempt == 0) {
          await Future<void>.delayed(_retryDelay());
          if (_isDisposed()) return;
        } else {
          _historyLoadError = 'Could not load history: $e';
        }
      }
    }
    _onChanged();
  }

  /// One page of active rows by page number, without touching the lists.
  Future<List<AppNotification>> getPaginatedNotifications(
    int page,
    int pageSize,
  ) async {
    final rows = await _store.getPaginatedNotifications(
      page * pageSize, // Offset
      pageSize, // Limit
    );
    return rows.map(_fromRow).toList();
  }

  /// Appends the next page to the active list. Returns whether more may
  /// follow; false at once when a page is loading or the end was reached.
  Future<bool> loadMoreNotifications() async {
    if (_isLoadingMore || !_hasMoreData) return false;

    _isLoadingMore = true;
    _onChanged();

    try {
      final newNotifications = await _store.getPaginatedNotifications(
        _paginationOffset,
        pageSize,
      );
      _paginationOffset += newNotifications.length;

      final exclusionSets = await Future.wait<Set<String>>([
        _excludedApps(),
        _excludedChannels(),
      ]);
      final excludedApps = exclusionSets[0];
      final excludedChannels = exclusionSets[1];
      final filtered =
          newNotifications
              .map(_fromRow)
              .where((n) => _isAllowed(n, excludedApps, excludedChannels))
              .toList();
      _active().addAll(filtered);

      _hasMoreData =
          newNotifications.length ==
          pageSize; // Assume more data if we got a full page
      return _hasMoreData;
    } finally {
      _isLoadingMore = false;
      _onChanged();
    }
  }
}

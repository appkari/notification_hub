import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint;

import '../database/app_database.dart'
    show Notification, NotificationHistoryCompanion, NotificationHistoryData;
import '../models/message_key.dart' show MessageKey;
import '../models/notification_model.dart' show AppNotification;
import 'backup_service.dart' show BackupContents, BackupImportResult;
import 'notification_store.dart' show HistoryImporter, NotificationStore;

/// What merging a backup's rules changed.
typedef RuleMergeCounts = ({int added, int present, int skipped});

/// What merging a backup's per-app history settings changed.
typedef RetentionMergeCounts = ({int applied, bool unreadable});

/// Adds what a backup holds to the stored notifications: the part of
/// `NotificationProvider.importBackup` that decides which messages are new and
/// writes them to history. Nothing existing is deleted or overwritten.
///
/// No widgets or platform channels (only `debugPrint` comes from
/// `flutter/foundation`); the caller runs it inside its own serial queue and supplies the
/// parts that live elsewhere (row conversion, the bookmark write, the retention
/// and rule merges, and the reload that follows).
class BackupImporter {
  BackupImporter({
    required NotificationStore store,
    required AppNotification Function(Notification row) fromActiveRow,
    required AppNotification Function(NotificationHistoryData row)
    fromHistoryRow,
    required NotificationHistoryCompanion Function(AppNotification n)
    toHistoryRow,
    required Future<void> Function(AppNotification n, bool saved)
    setStoredSaved,
    DateTime Function()? clock,
  }) : _store = store,
       _fromActiveRow = fromActiveRow,
       _fromHistoryRow = fromHistoryRow,
       _toHistoryRow = toHistoryRow,
       _setStoredSaved = setStoredSaved,
       _clock = clock ?? DateTime.now;

  final NotificationStore _store;
  final AppNotification Function(Notification row) _fromActiveRow;
  final AppNotification Function(NotificationHistoryData row) _fromHistoryRow;
  final NotificationHistoryCompanion Function(AppNotification n) _toHistoryRow;
  final Future<void> Function(AppNotification n, bool saved) _setStoredSaved;
  final DateTime Function() _clock;

  /// Runs the import. Order: read the stored messages (throws when the
  /// database cannot be read, before anything is written), [mergeRetention]
  /// (only when the file has settings), insert the new messages into history,
  /// switch on bookmarks, [mergeRules], then [reload].
  Future<BackupImportResult> run(
    BackupContents contents, {
    required Future<RetentionMergeCounts> Function(Map<String, int> incoming)
    mergeRetention,
    required Future<RuleMergeCounts> Function(BackupContents contents)
    mergeRules,
    required Future<void> Function() reload,
  }) async {
    // One message is its package, id, title, text and time (whole seconds:
    // the database keeps seconds, a live row ms). The same message is never
    // added twice, so importing a file again adds nothing. Another message
    // under the same package and id is a different message and is added with
    // its own id unchanged.
    final stored = <String, List<AppNotification>>{};
    for (final n in await _store.getAllNotifications()) {
      final m = _fromActiveRow(n);
      (stored[MessageKey.of(m).dedupeKey] ??= []).add(m);
    }
    for (final n in await _store.getAllHistory()) {
      final m = _fromHistoryRow(n);
      (stored[MessageKey.of(m).dedupeKey] ??= []).add(m);
    }

    final fresh = <AppNotification>[];
    final toBookmark = <AppNotification>[];
    var alreadyPresent = 0;
    for (final n in contents.notifications) {
      final key = MessageKey.of(n).dedupeKey;
      final existing = stored[key];
      if (existing == null) {
        stored[key] = [n];
        fresh.add(n);
      } else {
        alreadyPresent++;
        if (n.saved && !existing.any((m) => m.saved)) {
          toBookmark.add(existing.first);
        }
      }
    }

    // Before any row is inserted or any cleanup runs, so imported history of an
    // app the user keeps forever is never cleaned by the default retention.
    var retentionApplied = 0;
    var retentionUnreadable = false;
    if (contents.retention.isNotEmpty) {
      final merged = await mergeRetention(contents.retention);
      retentionApplied = merged.applied;
      retentionUnreadable = merged.unreadable;
    }

    final now = _clock();
    final rows = [
      for (final n in fresh)
        // Icons are never read from a backup; archivedAt starts the history
        // retention from the import time.
        _toHistoryRow(n).copyWith(archivedAt: Value(now)),
    ];
    final store = _store;
    var added = 0;
    if (store is HistoryImporter) {
      added = await (store as HistoryImporter).importHistory(rows);
    } else {
      for (final row in rows) {
        await _store.insertHistory(row);
        added++;
      }
    }
    var bookmarks = 0;
    for (final n in toBookmark) {
      try {
        await _setStoredSaved(n, true);
        bookmarks++;
      } catch (e) {
        debugPrint('NotificationProvider: Failed to bookmark ${n.id}: $e');
      }
    }

    final rules = await mergeRules(contents);

    await reload();
    return BackupImportResult(
      imported: added,
      alreadyPresent: alreadyPresent + (fresh.length - added),
      skipped: contents.skippedNotifications + contents.duplicatesInFile,
      bookmarksRestored: bookmarks,
      rulesImported: rules.added,
      rulesAlreadyPresent: rules.present,
      rulesSkipped: rules.skipped,
      retentionApplied: retentionApplied,
      retentionUnreadable: retentionUnreadable,
    );
  }
}

import 'package:flutter/foundation.dart' show debugPrint;

import '../models/message_key.dart' show MessageKey;
import '../models/notification_model.dart' show AppNotification;
import 'notification_store.dart' show MessageStore, NotificationStore;

/// Bookmarks: which messages are saved, how the flag is written to the store
/// and how it is kept on the in-memory active and history lists. A plain
/// collaborator of the provider; it never notifies on its own, the provider
/// does (through [onChanged]), and the provider's serial queue wraps every
/// write.
class SavedMessages {
  SavedMessages({
    required NotificationStore store,
    required List<AppNotification> Function() active,
    required List<AppNotification> Function() history,
    required void Function(
      List<AppNotification> active,
      List<AppNotification> history,
    )
    replaceLists,
    required void Function() onChanged,
  }) : _store = store,
       _active = active,
       _history = history,
       _replaceLists = replaceLists,
       _onChanged = onChanged;

  final NotificationStore _store;
  final List<AppNotification> Function() _active;
  final List<AppNotification> Function() _history;
  final void Function(
    List<AppNotification> active,
    List<AppNotification> history,
  )
  _replaceLists;
  final void Function() _onChanged;

  /// Bookmarked messages from the active list and history, newest first. An
  /// app that reuses an id can have several messages; each is listed on its own.
  List<AppNotification> get notifications {
    final seen = <String>{};
    final result = <AppNotification>[];
    for (final n in [..._active(), ..._history()]) {
      if (n.saved && seen.add(MessageKey.of(n).dedupeKey)) result.add(n);
    }
    result.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return result;
  }

  /// True when any message with this package and id is bookmarked.
  bool isSaved(String packageName, String id) =>
      notifications.any((n) => n.packageName == packageName && n.id == id);

  /// True when this message (see [MessageKey]) is bookmarked.
  bool isMessageSaved(AppNotification n) {
    final key = MessageKey.of(n).dedupeKey;
    return notifications.any((m) => MessageKey.of(m).dedupeKey == key);
  }

  /// The message with this package and id: the active one if there is one,
  /// else the newest in history.
  AppNotification? byPackageAndId(String packageName, String id) {
    for (final n in [..._active(), ..._history()]) {
      if (n.packageName == packageName && n.id == id) return n;
    }
    return null;
  }

  /// Flips the bookmark of exactly this message, wherever it lives.
  Future<void> toggle(AppNotification message) async {
    final key = MessageKey.of(message).dedupeKey;
    bool matches(AppNotification n) => MessageKey.of(n).dedupeKey == key;
    final current = [..._active(), ..._history()].where(matches);
    if (current.isEmpty) return;
    final saved = !current.any((n) => n.saved);
    try {
      await setStoredSaved(current.first, saved);
    } catch (e) {
      debugPrint('NotificationProvider: Failed to save ${message.id}: $e');
      return;
    }
    AppNotification mark(AppNotification n) =>
        matches(n) ? n.copyWith(saved: saved) : n;
    _replaceLists(_active().map(mark).toList(), _history().map(mark).toList());
    _onChanged();
  }

  /// Writes the saved flag for one message. Stores without [MessageStore]
  /// only know package + id.
  Future<void> setStoredSaved(AppNotification n, bool saved) {
    final store = _store;
    if (store is MessageStore) {
      return (store as MessageStore).setMessageSaved(MessageKey.of(n), saved);
    }
    return _store.setSaved(n.packageName, n.id, saved);
  }

  /// Saves or unsaves exactly these messages. Returns how many were changed.
  Future<int> setMany(List<AppNotification> targets, bool saved) async {
    final done = <String>{};
    for (final n in targets) {
      if (n.saved == saved) continue;
      final key = MessageKey.of(n).dedupeKey;
      if (done.contains(key)) continue;
      try {
        await setStoredSaved(n, saved);
        done.add(key);
      } catch (e) {
        debugPrint('NotificationProvider: Failed to save ${n.id}: $e');
      }
    }
    if (done.isEmpty) return 0;
    AppNotification mark(AppNotification n) =>
        done.contains(MessageKey.of(n).dedupeKey)
            ? n.copyWith(saved: saved)
            : n;
    _replaceLists(_active().map(mark).toList(), _history().map(mark).toList());
    _onChanged();
    return done.length;
  }
}

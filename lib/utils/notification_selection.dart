import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../models/notification_model.dart' show AppNotification;

/// Package plus id, as the provider's pair-based methods take it. An app can
/// reuse an id, so several rows may share one pair; the selection itself
/// tells rows apart by [AppNotification.rowKey].
typedef NotificationRef = (String packageName, String id);

NotificationRef refOf(AppNotification n) => (n.packageName, n.id);

/// Which home-screen notifications are selected for a bulk action.
/// Selection mode is on while at least one notification is selected.
class NotificationSelection extends ChangeNotifier {
  /// Selected rows, by [AppNotification.rowKey].
  final Map<String, NotificationRef> _selected = {};

  bool get isActive => _selected.isNotEmpty;
  int get length => _selected.length;

  /// The package and id of each selected row (a pair repeats when two selected
  /// rows share it).
  List<NotificationRef> get refs => List.unmodifiable(_selected.values);

  /// True when any selected row has this package and id.
  bool contains(String packageName, String id) =>
      _selected.values.any((r) => r.$1 == packageName && r.$2 == id);

  /// True when this very row is selected.
  bool containsItem(AppNotification n) => _selected.containsKey(n.rowKey);

  /// Selects [n] when it is not selected, otherwise deselects it.
  void toggle(AppNotification n) {
    if (_selected.remove(n.rowKey) == null) _selected[n.rowKey] = refOf(n);
    notifyListeners();
  }

  void selectAll(Iterable<AppNotification> items) {
    final before = _selected.length;
    for (final n in items) {
      _selected[n.rowKey] = refOf(n);
    }
    if (_selected.length != before) notifyListeners();
  }

  void clear() {
    if (_selected.isEmpty) return;
    _selected.clear();
    notifyListeners();
  }

  /// Drops selected notifications that are not in [existing] any more (for
  /// example the source app removed them). Returns true when any were dropped.
  bool retainOnly(Iterable<AppNotification> existing) {
    final present = {for (final n in existing) n.rowKey};
    final before = _selected.length;
    _selected.removeWhere((key, _) => !present.contains(key));
    final changed = _selected.length != before;
    if (changed) notifyListeners();
    return changed;
  }

  /// The selected notifications taken from [items], newest first.
  List<AppNotification> resolve(Iterable<AppNotification> items) {
    final result =
        items.where((n) => _selected.containsKey(n.rowKey)).toList()
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return result;
  }

  /// True when every notification in [selected] is saved (so the bulk action
  /// should unsave them), false when any is not.
  static bool allSaved(Iterable<AppNotification> selected) =>
      selected.isNotEmpty && selected.every((n) => n.saved);
}

import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../models/notification_model.dart' show AppNotification;

/// Identity of a notification: package plus id, never the id alone.
typedef NotificationRef = (String packageName, String id);

NotificationRef refOf(AppNotification n) => (n.packageName, n.id);

/// Which home-screen notifications are selected for a bulk action.
/// Selection mode is on while at least one notification is selected.
class NotificationSelection extends ChangeNotifier {
  final Set<NotificationRef> _selected = {};

  bool get isActive => _selected.isNotEmpty;
  int get length => _selected.length;
  List<NotificationRef> get refs => List.unmodifiable(_selected);

  bool contains(String packageName, String id) =>
      _selected.contains((packageName, id));

  /// Selects [n] when it is not selected, otherwise deselects it.
  void toggle(AppNotification n) {
    final ref = refOf(n);
    if (!_selected.remove(ref)) _selected.add(ref);
    notifyListeners();
  }

  void selectAll(Iterable<AppNotification> items) {
    final before = _selected.length;
    _selected.addAll(items.map(refOf));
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
    final present = existing.map(refOf).toSet();
    final before = _selected.length;
    _selected.retainAll(present);
    final changed = _selected.length != before;
    if (changed) notifyListeners();
    return changed;
  }

  /// The selected notifications taken from [items], newest first.
  List<AppNotification> resolve(Iterable<AppNotification> items) {
    final result =
        items.where((n) => _selected.contains(refOf(n))).toList()
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return result;
  }

  /// True when every notification in [selected] is saved (so the bulk action
  /// should unsave them), false when any is not.
  static bool allSaved(Iterable<AppNotification> selected) =>
      selected.isNotEmpty && selected.every((n) => n.saved);
}

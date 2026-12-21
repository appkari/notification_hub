import 'dart:async' show FutureOr;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

/// One on/off setting kept in memory and remembered in the preferences. A
/// plain collaborator of the provider; it reports changes through [onChanged].
class PersistedFlag {
  PersistedFlag({
    required this.key,
    required this.label,
    required bool initial,
    required void Function() onChanged,
    void Function(bool value)? onStore,
    Future<SharedPreferences> Function()? loadPrefs,
  }) : _value = initial,
       _default = initial,
       _onChanged = onChanged,
       _onStore = onStore,
       _loadPrefs = loadPrefs ?? SharedPreferences.getInstance;

  /// The preferences key.
  final String key;

  /// Names the setting in the message logged when saving fails.
  final String label;
  final bool _default;
  final void Function() _onChanged;
  final void Function(bool value)? _onStore;
  final Future<SharedPreferences> Function() _loadPrefs;
  bool _value;

  bool get value => _value;

  void _store(bool value) {
    _value = value;
    _onStore?.call(value);
  }

  /// Takes the saved value, or the default when there is none.
  void read(SharedPreferences prefs) => _store(prefs.getBool(key) ?? _default);

  /// Sets the value, notifies, runs [afterNotify] (awaited, only when given)
  /// and then saves. A failed save is logged and does not undo the value.
  Future<void> set(bool value, {FutureOr<void> Function()? afterNotify}) async {
    _store(value);
    _onChanged();
    // Only a returned Future is awaited, so a plain call adds no extra turn.
    final pending = afterNotify?.call();
    if (pending is Future<void>) await pending;
    try {
      final prefs = await _loadPrefs();
      await prefs.setBool(key, value);
    } catch (e) {
      debugPrint('NotificationProvider: could not save $label: $e');
    }
  }
}

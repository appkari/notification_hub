import 'dart:convert' show jsonDecode, jsonEncode;

/// SharedPreferences key of the per-app history retention overrides.
const historyRetentionOverridesKey = 'historyRetentionOverrides';

/// Retention choices offered for one app, in days. 0 means keep forever.
const appRetentionChoices = <int>[1, 7, 30, 90, 0];

/// Reads the stored overrides: a JSON object of package name to days, where 0
/// means keep forever.
///
/// A missing value is an empty map. A value that cannot be read returns null,
/// so the caller can skip pruning instead of treating every app as "default"
/// and deleting history the user chose to keep longer.
Map<String, int>? parseRetentionOverrides(String? raw) {
  if (raw == null || raw.isEmpty) return <String, int>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final result = <String, int>{};
    for (final entry in decoded.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || key.isEmpty || value is! int || value < 0) {
        return null;
      }
      result[key] = value;
    }
    return result;
  } catch (_) {
    return null;
  }
}

String encodeRetentionOverrides(Map<String, int> overrides) =>
    jsonEncode(overrides);

/// Short text for a retention value, e.g. "90 days" or "Forever".
String retentionLabel(int days) {
  if (days == 0) return 'Forever';
  return days == 1 ? '1 day' : '$days days';
}

/// True when [newDays] keeps history for a shorter time than [currentDays].
/// 0 means forever, the longest possible.
bool isShorterRetention({required int currentDays, required int newDays}) {
  if (newDays == 0) return false;
  if (currentDays == 0) return true;
  return newDays < currentDays;
}

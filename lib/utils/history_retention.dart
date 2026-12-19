import 'dart:convert' show jsonDecode, jsonEncode;

/// SharedPreferences key of the per-app history retention overrides.
const historyRetentionOverridesKey = 'historyRetentionOverrides';

/// Retention choices offered for one app, in days. 0 means keep forever.
const appRetentionChoices = <int>[1, 7, 30, 90, 0];

/// Longest package name kept as an override key.
const maxRetentionKeyLength = 255;

/// Larger day counts are read as "forever": 100000 days is over 270 years.
const maxRetentionDays = 100000;

/// Days for one stored value, or null when it is no usable number.
int? _retentionDays(Object? value) {
  if (value is int) return value >= 0 ? value : null;
  // A whole-number double such as 7.0 is read as 7.
  if (value is double &&
      value.isFinite &&
      value >= 0 &&
      value == value.truncateToDouble() &&
      value <= maxRetentionDays) {
    return value.toInt();
  }
  return null;
}

/// Cleans a decoded package-to-days map, entry by entry.
///
/// An entry with a blank (or over-long) key is dropped. A value that is not a
/// non-negative whole number (negative, text, null, bool, 7.5) becomes 0, keep
/// forever: when a choice cannot be read, history is kept, never silently
/// handed to the default retention. Days above [maxRetentionDays] also become
/// 0. With [maxEntries], only the first that many kept entries are returned.
Map<String, int> sanitizeRetentionMap(
  Map<dynamic, dynamic> raw, {
  int? maxEntries,
}) {
  final result = <String, int>{};
  for (final entry in raw.entries) {
    if (maxEntries != null && result.length >= maxEntries) break;
    final key = entry.key;
    if (key is! String ||
        key.trim().isEmpty ||
        key.length > maxRetentionKeyLength) {
      continue;
    }
    final days = _retentionDays(entry.value);
    result[key] = days == null || days > maxRetentionDays ? 0 : days;
  }
  return result;
}

/// Reads the stored overrides: a JSON object of package name to days, where 0
/// means keep forever.
///
/// A missing value is an empty map. A value that is not valid JSON, or not a
/// JSON object, cannot be read and returns null, so the caller can skip
/// pruning instead of treating every app as "default" and deleting history the
/// user chose to keep longer. Inside a valid object each entry is read on its
/// own, see [sanitizeRetentionMap]: blank keys are dropped and a bad value
/// (negative, text, null, bool, 7.5) means 0, keep forever. A whole-number
/// double like 7.0 is read as 7.
Map<String, int>? parseRetentionOverrides(String? raw) {
  if (raw == null || raw.isEmpty) return <String, int>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    return sanitizeRetentionMap(decoded);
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

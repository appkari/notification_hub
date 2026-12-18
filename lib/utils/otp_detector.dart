// Finds a one-time code in a notification so it can be copied with one tap.
//
// A code is a run of 4 to 8 digits (or a 3+3 digit pair such as "123 456")
// in text that also has a word like "OTP", "code" or "verification". Digits
// that look like money, percentages, decimals or phone numbers are skipped.

final RegExp _keyword = RegExp(
  r'\b(otp|code|verification|verify|passcode|password|pin|one[- ]time|login|sign[- ]?in|authenticat\w*)\b',
  caseSensitive: false,
);

final RegExp _candidate = RegExp(
  r'(?<![\d.,+])(\d{3}[ -]\d{3}|\d{4,8})(?!\d|[.,]\d|%)',
);

final RegExp _moneyBefore = RegExp(
  r'(rs\.?|inr|usd|eur|rupees?|[₹$€£])\s*$',
  caseSensitive: false,
);

/// Returns the code with spaces and dashes removed, or null when the text
/// does not look like it carries one.
String? extractOtp(String title, String body) {
  final text = '$title\n$body';
  if (!_keyword.hasMatch(text)) return null;
  for (final match in _candidate.allMatches(text)) {
    final before = text.substring(
      match.start < 6 ? 0 : match.start - 6,
      match.start,
    );
    if (_moneyBefore.hasMatch(before)) continue;
    return match.group(1)!.replaceAll(RegExp(r'[ -]'), '');
  }
  return null;
}

// Finds a one-time code in a notification so it can be copied with one tap.
//
// A code is a run of 4 to 8 digits (or a 3+3 digit pair such as "123 456", or
// a prefixed one such as "G-123456") in text that also has a word like "OTP",
// "code", "login" or "password". The candidate closest to such a word wins.
// Digits that look like money, card endings, times, dates, percentages,
// decimals or phone numbers are skipped, and a bare year is only taken when it
// sits right next to a keyword.

const String _kw =
    r'(?:otp|one[- ]?time|verification|verify|verifying|security|passcode|'
    r'password|passwd|pin|code|2fa|mfa|authenticat\w*|authoris\w*|authoriz\w*|'
    r'confirmation|log[- ]?in|sign[- ]?in|signin|access|activation|reset)';

final RegExp _keyword = RegExp('\\b$_kw\\b', caseSensitive: false);

final RegExp _numeric = RegExp(
  r'(?<![\w.,+:/-])(?<!\d[ -])(?:[A-Za-z]-)?(\d{3}[ -]\d{3}|\d{4,8})'
  r'(?![\w/%]|[.,:]\d)',
);

// Uppercase letters mixed with digits, for example "A1B2C3". Only used when
// it follows a keyword closely, to keep plain words and ids out.
final RegExp _alnum = RegExp(
  r'(?<![\w-])(?=[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])([A-Z0-9]{6,8})(?!\w)',
);

final RegExp _notACode = RegExp(
  r'(rs\.?|inr|usd|eur|rupees?|amt|amount|bal|balance|ending|ending with|'
  r'a/c|acct?|account|card|xx+|[₹$€£])\s*[:.-]?\s*$',
  caseSensitive: false,
);

const int _near = 40;
final RegExp _codeWordBefore = RegExp(
  r'\b(otp|pin|code|passcode|password)\b[^\d\n]{0,12}$',
  caseSensitive: false,
);
final RegExp _year = RegExp(r'^(19|20)\d{2}$');

class _Hit {
  final String code;
  final int distance;
  final int start;
  const _Hit(this.code, this.distance, this.start);
}

/// Returns the code with spaces and dashes removed, or null when the text
/// does not look like it carries one.
String? extractOtp(String title, String body) {
  final text = '$title\n$body';
  final keywords = _keyword.allMatches(text).toList();
  if (keywords.isEmpty) return null;

  // Gap in characters between a keyword and a span, 0 when they touch.
  // [after] is true when the span comes after the keyword.
  int? gap(int start, int end, {required bool after}) {
    int? best;
    for (final k in keywords) {
      final d = after ? start - k.end : k.start - end;
      if (d < 0 || d > _near) continue;
      final between =
          after ? text.substring(k.end, start) : text.substring(end, k.start);
      if (between.contains('\n') && d > 0) continue;
      if (best == null || d < best) best = d;
    }
    return best;
  }

  final hits = <_Hit>[];

  for (final m in _numeric.allMatches(text)) {
    final before = text.substring(m.start < 10 ? 0 : m.start - 10, m.start);
    if (_notACode.hasMatch(before)) continue;
    final code = m.group(1)!.replaceAll(RegExp(r'[ -]'), '');
    if (_year.hasMatch(code) &&
        !_codeWordBefore.hasMatch(text.substring(0, m.start))) {
      continue;
    }
    final d =
        gap(m.start, m.end, after: true) ?? gap(m.start, m.end, after: false);
    if (d == null) {
      hits.add(_Hit(code, _near + 1, m.start));
    } else {
      hits.add(_Hit(code, d, m.start));
    }
  }

  for (final m in _alnum.allMatches(text)) {
    final d = gap(m.start, m.end, after: true);
    if (d == null || d > 25) continue;
    hits.add(_Hit(m.group(1)!, d, m.start));
  }

  if (hits.isEmpty) return null;
  hits.sort((a, b) {
    final c = a.distance.compareTo(b.distance);
    return c != 0 ? c : a.start.compareTo(b.start);
  });
  return hits.first.code;
}

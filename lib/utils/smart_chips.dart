// Finds things worth a one-tap action in a notification: links, tracking
// numbers, phone numbers and dates. One-time codes are handled separately by
// otp_detector.dart.
//
// Detection is deliberately conservative: a missed chip costs nothing, a wrong
// chip is noise. Rules:
//  - links: http and https only, trailing punctuation is not part of the link;
//  - tracking numbers: UPS (1Z...), Amazon (TBA...), India Post style (S10,
//    for example EE123456789IN) and 12 or 15 digit courier numbers, the last
//    two only when the text talks about tracking or a shipment;
//  - phone numbers: an international number that starts with "+", or an
//    Indian mobile number right after a word such as "call" or "helpline";
//  - dates: only formats with a named month or a year first (2026-01-05,
//    5 Jan 2026, January 5, 2026). Numeric day/month/year is ambiguous and
//    is skipped.

enum SmartChipKind { link, tracking, phone, date }

class SmartChip {
  final SmartChipKind kind;

  /// What the chip acts on: the URL, the "tel:" URI is built from [dial],
  /// or the text to copy.
  final String value;

  /// Short text shown on the chip.
  final String label;

  const SmartChip(this.kind, this.value, this.label);

  /// Links and phone numbers are opened, tracking numbers and dates copied.
  bool get opensExternally =>
      kind == SmartChipKind.link || kind == SmartChipKind.phone;

  /// The URI to hand to the system for chips that open something.
  String get uri => kind == SmartChipKind.phone ? 'tel:$dial' : value;

  /// Phone number with only digits and a leading plus.
  String get dial => value.replaceAll(RegExp(r'[^\d+]'), '');

  @override
  bool operator ==(Object other) =>
      other is SmartChip && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);

  @override
  String toString() => 'SmartChip($kind, $value)';
}

/// Most chips shown for one notification.
const int kMaxSmartChips = 3;

/// Only this many leading characters of title plus body are scanned.
const int kMaxScanChars = 4000;

final RegExp _url = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);

final RegExp _trackWord = RegExp(
  r'\b(?:track\w*|shipment|shipped|courier|awb|consignment|waybill|parcel|'
  r'package)\b',
  caseSensitive: false,
);

final RegExp _ups = RegExp(r'(?<![A-Za-z0-9])1Z[0-9A-Z]{16}(?![A-Za-z0-9])');
final RegExp _amazon = RegExp(r'(?<![A-Za-z0-9])TBA\d{9,12}(?![A-Za-z0-9])');
final RegExp _s10 = RegExp(
  r'(?<![A-Za-z0-9])([A-Z]{2})\d{9}([A-Z]{2})(?![A-Za-z0-9])',
);
final RegExp _courierDigits = RegExp(
  r'(?<![\w.,+-])(?:\d{12}|\d{15})(?![\w]|[.,]\d)',
);

// Words that, right before a number, say it is some other kind of id or an
// amount rather than a shipment.
final RegExp _notAShipment = RegExp(
  r'(order|ord|txn|transaction|trans|ref|reference|invoice|utr|rrn|upi|'
  r'a/c|acct?|account|card|policy|booking|id|rs\.?|inr|usd|₹|\$|€|£)'
  r'\s*(?:no\.?|number|id|#)?\s*[:.#-]?\s*$',
  caseSensitive: false,
);

final RegExp _intlPhone = RegExp(r'(?<![\w+])\+\d[\d ()\-]{7,16}\d(?![\w])');
final RegExp _phoneWord = RegExp(
  r'\b(?:call|phone|ph|tel|telephone|contact|helpline|mobile|mob|whatsapp|'
  r'dial|reach)\b[^\d\n+]{0,12}$',
  caseSensitive: false,
);
final RegExp _inMobile = RegExp(
  r'(?<![\w+.,-])(?:(?:\+?91|0)[ -]?)?([6-9]\d{4}[ -]?\d{5})(?![\w]|[.,]\d)',
);

const _months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};
const String _monthName =
    r'(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|'
    r'aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)';
final RegExp _isoDate = RegExp(r'(?<![\w-])(\d{4})-(\d{2})-(\d{2})(?![\w-]|:)');
final RegExp _dayMonthYear = RegExp(
  r'(?<![\w/-])(\d{1,2})(?:st|nd|rd|th)?[ -]' +
      _monthName +
      r',?[ -](\d{4})(?!\w)',
  caseSensitive: false,
);
final RegExp _monthDayYear = RegExp(
  r'(?<![\w/-])' + _monthName + r'\.? (\d{1,2})(?:st|nd|rd|th)?, (\d{4})(?!\w)',
  caseSensitive: false,
);

String _trimUrl(String raw) {
  var s = raw;
  // Count once and adjust while trimming: counting per step is quadratic.
  var openParen = _count(s, '(');
  var closeParen = _count(s, ')');
  var openBracket = _count(s, '[');
  var closeBracket = _count(s, ']');
  while (s.isNotEmpty) {
    final last = s[s.length - 1];
    if ('.,;:!?\'"*>'.contains(last)) {
      s = s.substring(0, s.length - 1);
    } else if (last == ')' && openParen < closeParen) {
      s = s.substring(0, s.length - 1);
      closeParen--;
    } else if (last == ']' && openBracket < closeBracket) {
      s = s.substring(0, s.length - 1);
      closeBracket--;
    } else {
      break;
    }
  }
  return s;
}

int _count(String s, String ch) => ch.allMatches(s).length;

String? _hostOf(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasAuthority) return null;
  final host = uri.host;
  if (!host.contains('.') || host.startsWith('.') || host.endsWith('.')) {
    return null;
  }
  return host.toLowerCase();
}

bool _validDate(int y, int m, int d) {
  if (y < 1900 || y > 2100 || m < 1 || m > 12 || d < 1) return false;
  final dt = DateTime.utc(y, m, d);
  return dt.month == m && dt.day == d;
}

/// Blanks [start, end) in [chars] so later detectors skip it.
void _blank(List<String> chars, int start, int end) {
  for (var i = start; i < end; i++) {
    chars[i] = ' ';
  }
}

/// Returns up to [kMaxSmartChips] chips for a notification, without
/// duplicates, ordered tracking, link, phone, date (and by position within a
/// kind).
List<SmartChip> extractSmartChips(String title, String body) {
  final full = '$title\n$body';
  // Bound the work per notification: this runs while rows build.
  final text =
      full.length > kMaxScanChars ? full.substring(0, kMaxScanChars) : full;
  final chars = text.split('');
  final hasTrackWord = _trackWord.hasMatch(text);

  final links = <SmartChip>[];
  final tracking = <SmartChip>[];
  final phones = <SmartChip>[];
  final dates = <SmartChip>[];

  String current() => chars.join();

  // Links first: their paths and ids must not be read as anything else.
  for (final m in _url.allMatches(text)) {
    final url = _trimUrl(m.group(0)!);
    final host = _hostOf(url);
    if (host == null) {
      _blank(chars, m.start, m.end);
      continue;
    }
    final label = host.startsWith('www.') ? host.substring(4) : host;
    links.add(SmartChip(SmartChipKind.link, url, label));
    _blank(chars, m.start, m.end);
  }

  // Tracking numbers.
  var t = current();
  void addTracking(RegExpMatch m, String value) {
    tracking.add(SmartChip(SmartChipKind.tracking, value, value));
    _blank(chars, m.start, m.end);
  }

  for (final m in _ups.allMatches(t)) {
    addTracking(m, m.group(0)!);
  }
  t = current();
  for (final m in _amazon.allMatches(t)) {
    addTracking(m, m.group(0)!);
  }
  t = current();
  for (final m in _s10.allMatches(t)) {
    if (m.group(2) == 'IN' || hasTrackWord) addTracking(m, m.group(0)!);
  }
  if (hasTrackWord) {
    t = current();
    for (final m in _courierDigits.allMatches(t)) {
      final before = t.substring(m.start < 24 ? 0 : m.start - 24, m.start);
      if (_notAShipment.hasMatch(before)) continue;
      addTracking(m, m.group(0)!);
    }
  }

  // Phone numbers.
  t = current();
  for (final m in _intlPhone.allMatches(t)) {
    final digits = m.group(0)!.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 10 || digits.length > 15) continue;
    phones.add(
      SmartChip(SmartChipKind.phone, m.group(0)!.trim(), m.group(0)!.trim()),
    );
    _blank(chars, m.start, m.end);
  }
  t = current();
  for (final m in _inMobile.allMatches(t)) {
    final before = t.substring(m.start < 24 ? 0 : m.start - 24, m.start);
    if (!_phoneWord.hasMatch(before)) continue;
    final shown = m.group(0)!.trim();
    phones.add(SmartChip(SmartChipKind.phone, shown, shown));
    _blank(chars, m.start, m.end);
  }

  // Dates.
  t = current();
  void addDate(RegExpMatch m, int y, int mo, int d) {
    if (!_validDate(y, mo, d)) return;
    final shown = m.group(0)!;
    dates.add(SmartChip(SmartChipKind.date, shown, shown));
    _blank(chars, m.start, m.end);
  }

  for (final m in _isoDate.allMatches(t)) {
    addDate(
      m,
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
    );
  }
  t = current();
  for (final m in _dayMonthYear.allMatches(t)) {
    addDate(
      m,
      int.parse(m.group(3)!),
      _months[m.group(2)!.substring(0, 3).toLowerCase()]!,
      int.parse(m.group(1)!),
    );
  }
  t = current();
  for (final m in _monthDayYear.allMatches(t)) {
    addDate(
      m,
      int.parse(m.group(3)!),
      _months[m.group(1)!.substring(0, 3).toLowerCase()]!,
      int.parse(m.group(2)!),
    );
  }

  final out = <SmartChip>[];
  for (final c in [...tracking, ...links, ...phones, ...dates]) {
    if (out.contains(c)) continue;
    out.add(c);
    if (out.length == kMaxSmartChips) break;
  }
  return out;
}

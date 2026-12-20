import 'dart:convert' show jsonEncode;

import '../models/notification_model.dart' show AppNotification;

/// One line on the home screen widget: the app name and the title.
class WidgetItem {
  const WidgetItem({required this.appName, required this.title});

  final String appName;
  final String title;

  Map<String, String> toJson() => {'app': appName, 'title': title};

  @override
  bool operator ==(Object other) =>
      other is WidgetItem && other.appName == appName && other.title == title;

  @override
  int get hashCode => Object.hash(appName, title);
}

/// What the Android home screen widget shows. Pure data, built from the
/// notifications the app already shows (so hidden ones never get here).
///
/// Privacy: the widget is visible on the lock and home screens and the app
/// stores OTPs and bank messages, so [items] stays empty unless the user
/// turned on "show latest items" in Settings.
class WidgetSummary {
  const WidgetSummary({
    required this.count,
    this.items = const [],
    this.showItems = false,
  });

  /// Most items the widget can show.
  static const maxItems = 3;

  /// Longest text kept for an app name or title.
  static const maxTextLength = 60;

  final int count;
  final List<WidgetItem> items;

  /// The opt-in as the user set it. The Android side draws and stores items
  /// only when this is true, so it does not depend on Dart to clear them.
  final bool showItems;

  /// Builds the summary from [visible], the notifications the inbox shows
  /// now (already without excluded and snoozed ones). Removed ones are
  /// skipped. [showItems] is the opt-in; when false only the count is kept.
  factory WidgetSummary.from(
    Iterable<AppNotification> visible, {
    required bool showItems,
    int limit = maxItems,
  }) {
    final live = visible.where((n) => !n.isRemoved).toList();
    if (!showItems || limit <= 0) return WidgetSummary(count: live.length);
    live.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return WidgetSummary(
      count: live.length,
      showItems: true,
      items: [
        for (final n in live.take(limit))
          WidgetItem(appName: _clip(n.appName), title: _clip(n.title)),
      ],
    );
  }

  static String _clip(String s) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length <= maxTextLength) return t;
    return '${t.substring(0, maxTextLength - 1)}\u2026';
  }

  Map<String, Object> toJson() => {
    'count': count,
    'showItems': showItems,
    'items': [for (final i in items) i.toJson()],
  };

  String encode() => jsonEncode(toJson());

  @override
  bool operator ==(Object other) =>
      other is WidgetSummary &&
      other.count == count &&
      other.showItems == showItems &&
      other.items.length == items.length &&
      [
        for (var i = 0; i < items.length; i++) items[i] == other.items[i],
      ].every((e) => e);

  @override
  int get hashCode => Object.hash(count, showItems, Object.hashAll(items));
}

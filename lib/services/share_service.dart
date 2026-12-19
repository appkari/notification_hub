import 'package:intl/intl.dart' show DateFormat;
import 'package:share_plus/share_plus.dart' show SharePlus, ShareParams;

import '../models/notification_model.dart' show AppNotification;

/// Opens the system share sheet. Replaceable so tests need no platform channel.
abstract class ShareDelegate {
  Future<void> shareText(String text, {String? subject});
}

class SharePlusDelegate implements ShareDelegate {
  const SharePlusDelegate();

  @override
  Future<void> shareText(String text, {String? subject}) async {
    await SharePlus.instance.share(ShareParams(text: text, subject: subject));
  }
}

class ShareService {
  ShareService._();

  /// Swap in a fake in tests.
  static ShareDelegate instance = const SharePlusDelegate();

  /// Readable text for one notification: app name, title, body and time.
  static String format(AppNotification n) {
    final time = DateFormat('MMM d, y - h:mm a').format(n.timestamp);
    return [
      n.appName,
      if (n.title.isNotEmpty) n.title,
      if (n.body.isNotEmpty) n.body,
      time,
    ].join('\n');
  }

  /// Several notifications as one text, separated by a blank line.
  static String formatMany(List<AppNotification> items) =>
      items.map(format).join('\n\n');

  /// One share call for all of [items].
  static Future<void> shareMany(List<AppNotification> items) {
    if (items.length == 1) return share(items.single);
    return instance.shareText(
      formatMany(items),
      subject: '${items.length} notifications',
    );
  }

  static Future<void> share(AppNotification n) => instance.shareText(
    format(n),
    subject: n.title.isNotEmpty ? n.title : n.appName,
  );
}

import 'dart:convert' show JsonEncoder, utf8;
import 'dart:typed_data' show Uint8List;

import 'package:share_plus/share_plus.dart' show SharePlus, ShareParams, XFile;

import '../models/notification_model.dart' show AppNotification;

enum ExportFormat {
  json('json', 'application/json'),
  csv('csv', 'text/csv');

  const ExportFormat(this.extension, this.mimeType);
  final String extension;
  final String mimeType;
}

/// Shares an exported file. Replaceable so tests need no platform channel.
abstract class ExportDelegate {
  Future<void> shareFile(
    List<int> bytes, {
    required String fileName,
    required String mimeType,
  });
}

class SharePlusExportDelegate implements ExportDelegate {
  const SharePlusExportDelegate();

  @override
  Future<void> shareFile(
    List<int> bytes, {
    required String fileName,
    required String mimeType,
  }) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
            mimeType: mimeType,
            name: fileName,
          ),
        ],
        fileNameOverrides: [fileName],
      ),
    );
  }
}

/// Turns notifications into JSON or CSV text. Icons are never included.
class ExportService {
  ExportService._();

  /// Swap in a fake in tests.
  static ExportDelegate instance = const SharePlusExportDelegate();

  static const csvHeader = [
    'package',
    'appName',
    'id',
    'title',
    'body',
    'timestamp',
    'channelId',
    'channelName',
    'saved',
  ];

  /// One entry per message, active entries first, newest first.
  ///
  /// A message is its package, id, title, text and time (to the second, as the
  /// database keeps it). The same id with other content is another message: an
  /// app that reuses an id leaves the older one in history while the new one is
  /// active, and both must be in an export or a backup.
  static List<AppNotification> merge(
    Iterable<AppNotification> active,
    Iterable<AppNotification> history,
  ) {
    final seen = <String>{};
    final result = <AppNotification>[];
    for (final n in [...active, ...history]) {
      final key =
          '${n.packageName}|${n.id}\u0000${n.title}\u0000${n.body}\u0000'
          '${n.timestamp.millisecondsSinceEpoch ~/ 1000}';
      if (seen.add(key)) result.add(n);
    }
    result.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return result;
  }

  static String toJson(List<AppNotification> items) {
    final list = [
      for (final n in items)
        {
          'package': n.packageName,
          'appName': n.appName,
          'id': n.id,
          'title': n.title,
          'body': n.body,
          'timestamp': n.timestamp.toUtc().toIso8601String(),
          'channelId': n.channelId,
          'channelName': n.channelName,
          'saved': n.saved,
        },
    ];
    return const JsonEncoder.withIndent('  ').convert(list);
  }

  static String toCsv(List<AppNotification> items) {
    final rows = <String>[
      csvHeader.join(','),
      for (final n in items)
        [
          n.packageName,
          n.appName,
          n.id,
          n.title,
          n.body,
          n.timestamp.toUtc().toIso8601String(),
          n.channelId ?? '',
          n.channelName ?? '',
          n.saved ? 'true' : 'false',
        ].map(_csvCell).join(','),
    ];
    return '${rows.join('\r\n')}\r\n';
  }

  /// Quotes per RFC 4180 and neutralises spreadsheet formulas by prefixing a
  /// single quote to cells that start with = + - @ tab or CR.
  static String _csvCell(String value) {
    var v = value;
    if (v.isNotEmpty && '=+-@\t\r'.contains(v[0])) v = "'$v";
    if (v.contains(RegExp(r'[",\r\n]'))) {
      v = '"${v.replaceAll('"', '""')}"';
    }
    return v;
  }

  static String fileName(ExportFormat format, DateTime now) {
    String two(int n) => n.toString().padLeft(2, '0');
    final d =
        '${now.year.toString().padLeft(4, '0')}${two(now.month)}'
        '${two(now.day)}';
    final t = '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    return 'notification_hub_export_${d}_$t.${format.extension}';
  }

  /// Builds the file for [items] and opens the share sheet.
  static Future<void> export(
    List<AppNotification> items,
    ExportFormat format, {
    DateTime? now,
  }) {
    final text = format == ExportFormat.json ? toJson(items) : toCsv(items);
    return instance.shareFile(
      utf8.encode(text),
      fileName: fileName(format, now ?? DateTime.now()),
      mimeType: format.mimeType,
    );
  }
}

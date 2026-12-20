import 'dart:convert' show JsonEncoder, jsonDecode, jsonEncode, utf8;
import 'dart:typed_data' show BytesBuilder, Uint8List;

import 'package:file_picker/file_picker.dart' show FilePicker, FileType;

import '../models/message_key.dart' show MessageKey;
import '../models/notification_model.dart' show AppNotification;
import '../utils/history_retention.dart' show sanitizeRetentionMap;
import 'rule_engine.dart' show StoredRule;
import 'rule_store.dart' show RuleStore;

/// The file is not a backup this app can read. [message] is safe to show.
class BackupFormatException implements Exception {
  const BackupFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// What a backup file holds after validation.
class BackupContents {
  const BackupContents({
    this.notifications = const [],
    this.rules = const [],
    this.retention = const {},
    this.skippedNotifications = 0,
    this.skippedRules = 0,
    this.duplicatesInFile = 0,
  });

  /// Valid, unique (see [MessageKey]) notifications. Icons are never read.
  final List<AppNotification> notifications;
  final List<StoredRule> rules;

  /// Per-app history retention in days (0 = forever), by package name. Empty
  /// for files without the "retention" key. Already cleaned and capped.
  final Map<String, int> retention;

  /// Entries that were malformed and dropped.
  final int skippedNotifications;
  final int skippedRules;

  /// Entries repeated inside the file (the first one wins).
  final int duplicatesInFile;
}

/// What an import changed on this phone.
class BackupImportResult {
  const BackupImportResult({
    this.imported = 0,
    this.alreadyPresent = 0,
    this.skipped = 0,
    this.bookmarksRestored = 0,
    this.rulesImported = 0,
    this.rulesAlreadyPresent = 0,
    this.rulesSkipped = 0,
    this.retentionApplied = 0,
    this.retentionUnreadable = false,
  });

  final int imported;
  final int alreadyPresent;

  /// Malformed entries, plus entries repeated inside the file.
  final int skipped;

  /// Notifications already here whose saved flag was switched on.
  final int bookmarksRestored;
  final int rulesImported;
  final int rulesAlreadyPresent;

  /// Malformed rules, and rules that did not fit under the limit.
  final int rulesSkipped;

  /// Per-app history settings added (apps without a setting on this phone).
  final int retentionApplied;

  /// The file had per-app history settings but the ones stored on this phone
  /// cannot be read, so none were added.
  final bool retentionUnreadable;

  int get totalSkipped =>
      skipped + alreadyPresent + rulesSkipped + rulesAlreadyPresent;

  String get summary {
    // A file with only settings says so, not "Imported 0 and 0 rules".
    final nothingToAdd =
        imported == 0 && rulesImported == 0 && totalSkipped == 0;
    final b = StringBuffer(
      nothingToAdd
          ? 'No notifications or rules in the file'
          : 'Imported $imported',
    );
    if (rulesImported > 0) {
      b.write(' and $rulesImported rule${rulesImported == 1 ? '' : 's'}');
    }
    if (!nothingToAdd) b.write(', skipped $totalSkipped');
    final parts = <String>[
      if (alreadyPresent + rulesAlreadyPresent > 0)
        '${alreadyPresent + rulesAlreadyPresent} already here',
      if (skipped + rulesSkipped > 0) '${skipped + rulesSkipped} invalid',
    ];
    if (parts.isNotEmpty) b.write(' (${parts.join(', ')})');
    if (bookmarksRestored > 0) {
      b.write(
        '. $bookmarksRestored bookmark'
        '${bookmarksRestored == 1 ? '' : 's'} restored',
      );
    }
    if (retentionApplied > 0) {
      b.write(
        '. $retentionApplied per-app history setting'
        '${retentionApplied == 1 ? '' : 's'} restored',
      );
    }
    if (retentionUnreadable) {
      b.write(
        '. Per-app history settings were not restored: '
        'the ones on this phone could not be read',
      );
    }
    return b.toString();
  }
}

/// A file chosen by the user, already read into memory (size capped).
class PickedBackupFile {
  const PickedBackupFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

/// Lets the user choose a file. Replaceable so tests need no platform channel.
abstract class ImportDelegate {
  /// Returns null when the user cancels. Throws [BackupFormatException] when
  /// the file is larger than [BackupService.maxFileBytes].
  Future<PickedBackupFile?> pickFile();
}

class FilePickerImportDelegate implements ImportDelegate {
  const FilePickerImportDelegate();

  @override
  Future<PickedBackupFile?> pickFile() async {
    final file = await FilePicker.pickFile(type: FileType.any);
    try {
      if (file == null) return null;
      final size = await file.length();
      if (size != null && size > BackupService.maxFileBytes) {
        throw const BackupFormatException(tooLargeMessage);
      }
      return PickedBackupFile(
        file.name,
        await BackupService.readCapped(file.readAsByteStream()),
      );
    } finally {
      // The picker copies the file to the app cache; it holds OTPs, so remove it.
      try {
        await FilePicker.clearTemporaryFiles();
      } catch (_) {}
    }
  }
}

const tooLargeMessage = 'That file is too large to be a backup';

/// Builds and validates backup files.
///
/// A backup is JSON: `{"app":"notification_hub","format":2,"notifications":[..],
/// "rules":[..],"retention":{..}}`. "retention" (package to days, 0 means
/// forever) is optional. Format 2 (schema 10) adds `"state"` to each
/// notification: `"active"` for a message that was in the notification list
/// when the backup was made, `"archived"` for history. Format 1 files (no
/// `state`) and the older "Export history" JSON (a bare list of notifications)
/// are still read. An import adds every message to history whatever its state
/// (a backup never brings notifications back into the active list). Icons,
/// snoozes and quiet-hours holds are never written or read.
class BackupService {
  BackupService._();

  /// Swap in a fake in tests.
  static ImportDelegate importer = const FilePickerImportDelegate();

  static const appId = 'notification_hub';
  static const currentFormat = 2;

  /// The oldest format [parse] still reads.
  static const oldestFormat = 1;

  static const maxFileBytes = 25 * 1024 * 1024;
  static const maxNotifications = 100000;
  static const maxRulesInFile = 1000;
  static const maxRetentionInFile = 1000;

  static const maxPackageLength = 255;
  static const maxIdLength = 512;
  static const maxNameLength = 255;
  static const maxTitleLength = 5000;
  static const maxBodyLength = 50000;

  static String fileName(DateTime now) {
    String two(int n) => n.toString().padLeft(2, '0');
    final d =
        '${now.year.toString().padLeft(4, '0')}${two(now.month)}'
        '${two(now.day)}';
    final t = '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    return 'notification_hub_backup_${d}_$t.json';
  }

  static String build({
    required List<AppNotification> notifications,
    required List<StoredRule> rules,
    Map<String, int> retention = const {},
    Set<String> activeKeys = const {},
    DateTime? now,
  }) {
    final map = {
      'app': appId,
      'format': currentFormat,
      'exportedAt': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'notifications': [
        for (final n in notifications)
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
            'state':
                activeKeys.contains(MessageKey.of(n).dedupeKey)
                    ? 'active'
                    : 'archived',
          },
      ],
      'rules': [for (final r in rules) r.toJson()],
      if (retention.isNotEmpty) 'retention': retention,
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// Reads at most [maxFileBytes] from [stream]; throws when there is more.
  static Future<Uint8List> readCapped(Stream<List<int>> stream) async {
    final out = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      out.add(chunk);
      if (out.length > maxFileBytes) {
        throw const BackupFormatException(tooLargeMessage);
      }
    }
    return out.takeBytes();
  }

  /// Validates [bytes] and returns what can be imported. Never throws anything
  /// but [BackupFormatException]. Malformed entries are counted, not imported.
  static BackupContents parse(Uint8List bytes, {DateTime? now}) {
    if (bytes.length > maxFileBytes) {
      throw const BackupFormatException(tooLargeMessage);
    }
    final Object? decoded;
    try {
      var text = utf8.decode(bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      decoded = jsonDecode(text);
    } catch (_) {
      throw const BackupFormatException('That file is not a valid backup');
    }

    final Object? rawNotifications;
    var checkState = false;
    Object? rawRules;
    Object? rawRetention;
    if (decoded is List) {
      // The "Export history" JSON.
      rawNotifications = decoded;
    } else if (decoded is Map) {
      if (decoded['app'] != appId) {
        throw const BackupFormatException(
          'That file is not a Notification Hub backup',
        );
      }
      final format = decoded['format'];
      if (format is! int || format < oldestFormat) {
        throw const BackupFormatException('Unknown backup format');
      }
      if (format > currentFormat) {
        throw const BackupFormatException(
          'This backup was made by a newer version of the app. '
          'Update the app to restore it',
        );
      }
      checkState = format >= 2;
      rawNotifications = decoded['notifications'];
      rawRules = decoded['rules'];
      rawRetention = decoded['retention'];
      if (rawNotifications != null && rawNotifications is! List ||
          rawRules != null && rawRules is! List) {
        throw const BackupFormatException('That file is not a valid backup');
      }
    } else {
      throw const BackupFormatException('That file is not a valid backup');
    }

    final clock = now ?? DateTime.now();
    final latest = clock.toUtc().add(const Duration(days: 1));
    final list = (rawNotifications as List?) ?? const [];
    if (list.length > maxNotifications) {
      throw const BackupFormatException(
        'That backup has too many notifications',
      );
    }

    final items = <AppNotification>[];
    // One row per message: the same app and id with other content is a
    // different message and is kept.
    final seen = <String>{};
    var skipped = 0;
    var dupes = 0;
    for (final e in list) {
      final n = _parseNotification(e, latest, checkState: checkState);
      if (n == null) {
        skipped++;
      } else if (!seen.add(MessageKey.of(n).dedupeKey)) {
        dupes++;
      } else {
        items.add(n);
      }
    }

    final rules = <StoredRule>[];
    var skippedRules = 0;
    final rawList = (rawRules as List?) ?? const [];
    for (var i = 0; i < rawList.length; i++) {
      final r = i < maxRulesInFile ? StoredRule.tryParse(rawList[i]) : null;
      if (r == null) {
        skippedRules++;
      } else {
        rules.add(r);
      }
    }

    // Not an object: ignored. Entries are cleaned one by one.
    final retention =
        rawRetention is Map
            ? sanitizeRetentionMap(rawRetention, maxEntries: maxRetentionInFile)
            : const <String, int>{};

    return BackupContents(
      notifications: items,
      rules: rules,
      retention: retention,
      skippedNotifications: skipped,
      skippedRules: skippedRules,
      duplicatesInFile: dupes,
    );
  }

  static String? _text(Object? v, int max, {bool required = false}) {
    if (v is! String) return null;
    if (v.length > max) return null;
    if (required && v.trim().isEmpty) return null;
    return v;
  }

  static AppNotification? _parseNotification(
    Object? e,
    DateTime latest, {
    bool checkState = false,
  }) {
    if (e is! Map) return null;
    final pkg = _text(e['package'], maxPackageLength, required: true);
    if (pkg == null) return null;
    final rawId = e['id'];
    final id = _text(
      rawId is int ? rawId.toString() : rawId,
      maxIdLength,
      required: true,
    );
    if (id == null) return null;

    String? optional(String key, int max) {
      final v = e[key];
      if (v == null) return '';
      return _text(v, max);
    }

    final title = optional('title', maxTitleLength);
    final body = optional('body', maxBodyLength);
    final appName = optional('appName', maxNameLength);
    if (title == null || body == null || appName == null) return null;

    final channelId = e['channelId'];
    final channelName = e['channelName'];
    if (channelId != null && _text(channelId, maxNameLength) == null) {
      return null;
    }
    if (channelName != null && _text(channelName, maxNameLength) == null) {
      return null;
    }

    final rawTime = e['timestamp'];
    if (rawTime is! String || rawTime.length > 40) return null;
    final time = DateTime.tryParse(rawTime);
    if (time == null) return null;
    final utc = time.toUtc();
    if (utc.year < 1970 || utc.isAfter(latest)) return null;

    final saved = e['saved'];
    if (saved != null && saved is! bool) return null;
    if (checkState) {
      final state = e['state'];
      if (state != null && state != 'active' && state != 'archived') {
        return null;
      }
    }

    return AppNotification(
      id: id,
      packageName: pkg,
      appName: appName.isEmpty ? pkg : appName,
      title: title,
      body: body,
      timestamp: utc,
      channelId: channelId as String?,
      channelName: channelName as String?,
      saved: saved == true,
    );
  }

  /// A rule's identity for duplicate checks: its content, not its id.
  static String ruleKey(StoredRule r) => jsonEncode(r.rule.toJson());

  static int get maxRules => RuleStore.maxRules;
}

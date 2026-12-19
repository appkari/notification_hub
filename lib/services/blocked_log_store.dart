import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:io' show Directory, File;

import 'package:path_provider/path_provider.dart'
    show getApplicationSupportDirectory;

import '../models/blocked_entry.dart' show BlockedEntry;

/// Keeps a short log of notifications that an ignore rule hid, in one JSON file
/// in the app support folder, newest first.
///
/// Privacy: the log holds message text. It stays on this device. It is not in
/// the database, in an export or backup file made by the app, or in any
/// network call, and the Android backup rules leave the file out of cloud
/// backup and device transfer. It keeps at most [maxEntries] entries of
/// [maxAge], text is cut short (see [BlockedEntry]), and the user can clear it
/// from the Blocked log screen.
class BlockedLogStore {
  /// [directory] says where the file lives; tests pass a temporary folder.
  BlockedLogStore({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  static const fileName = 'notihub_blocked_log.json';
  static const maxEntries = 200;
  static const maxAge = Duration(days: 7);

  final Future<Directory> Function() _directory;

  // Every change reads then writes the whole list, so changes run one after
  // another. One store is shared by the provider and the screen.
  Future<void> _queue = Future<void>.value();

  Future<T> _serial<T>(Future<T> Function() task) {
    final next = _queue.then((_) => task());
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  /// The entries, newest first, without the ones older than [maxAge].
  Future<List<BlockedEntry>> load({DateTime? now}) =>
      _serial(() => _read(now ?? DateTime.now()));

  /// Adds [entry] on top. An older entry for the same item is replaced, so a
  /// progress notification that updates many times takes one place.
  Future<void> add(BlockedEntry entry, {DateTime? now}) => _serial(() async {
    final list = await _read(now ?? DateTime.now());
    list.removeWhere((e) => e.identity == entry.identity);
    list.insert(0, entry);
    await _write(list.take(maxEntries).toList());
  });

  /// Removes every entry for which [test] is true. Returns how many.
  Future<int> removeWhere(
    bool Function(BlockedEntry entry) test, {
    DateTime? now,
  }) => _serial(() async {
    final list = await _read(now ?? DateTime.now());
    final before = list.length;
    list.removeWhere(test);
    if (list.length != before) await _write(list);
    return before - list.length;
  });

  Future<void> clear() => _serial(() async {
    final file = await _file();
    if (await file.exists()) await file.delete();
  });

  Future<File> _file() async {
    final dir = await _directory();
    return File('${dir.path}/$fileName');
  }

  /// A missing or corrupt file reads as an empty log. Any other read error
  /// (a transient I/O problem) is thrown, so a change never rewrites the file
  /// from an empty list and drops the entries on disk.
  Future<List<BlockedEntry>> _read(DateTime now) async {
    final file = await _file();
    if (!await file.exists()) return [];
    final Object? decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } on FormatException {
      return [];
    }
    if (decoded is! List) return [];
    final cutoff = now.subtract(maxAge);
    final list =
        decoded
            .map(BlockedEntry.tryParse)
            .whereType<BlockedEntry>()
            .where((e) => e.blockedAt.isAfter(cutoff))
            .toList();
    list.sort((a, b) => b.blockedAt.compareTo(a.blockedAt));
    return list;
  }

  /// Writes to a temporary file, then renames it over the log, so a crash
  /// never leaves a half-written log.
  Future<void> _write(List<BlockedEntry> list) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(list.map((e) => e.toJson()).toList()));
    await tmp.rename(file.path);
  }
}

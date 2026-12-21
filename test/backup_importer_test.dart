import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/services/backup_importer.dart';
import 'package:notihub/services/backup_service.dart';
import 'package:notihub/services/notification_store.dart';

AppNotification _n(
  String id, {
  String pkg = 'com.a',
  String title = 't',
  bool saved = false,
  int sec = 1000,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: 'App',
  title: title,
  body: 'b',
  timestamp: DateTime.fromMillisecondsSinceEpoch(sec * 1000, isUtc: true),
  saved: saved,
);

db.Notification _activeRow(AppNotification n, {bool saved = false}) =>
    db.Notification(
      rowId: 1,
      id: n.id,
      packageName: n.packageName,
      appName: n.appName,
      title: n.title,
      body: n.body,
      timestamp: n.timestamp,
      isRemoved: false,
      hasContentIntent: false,
      saved: saved,
    );

db.NotificationHistoryData _historyRow(
  AppNotification n, {
  bool saved = false,
}) => db.NotificationHistoryData(
  rowId: 2,
  id: n.id,
  packageName: n.packageName,
  appName: n.appName,
  title: n.title,
  body: n.body,
  timestamp: n.timestamp,
  isRemoved: false,
  hasContentIntent: false,
  saved: saved,
);

/// Records writes; every other store call is a test bug.
class _Store implements NotificationStore {
  _Store({this.active = const [], this.history = const []});
  final List<db.Notification> active;
  final List<db.NotificationHistoryData> history;
  final inserted = <db.NotificationHistoryCompanion>[];
  Object? readError;

  @override
  Future<List<db.Notification>> getAllNotifications() async {
    if (readError != null) throw readError!;
    return active;
  }

  @override
  Future<List<db.NotificationHistoryData>> getAllHistory() async => history;

  @override
  Future<void> insertHistory(db.NotificationHistoryCompanion entry) async =>
      inserted.add(entry);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A store that can also import in one transaction and says it added fewer.
class _BulkStore extends _Store implements HistoryImporter {
  _BulkStore({this.addedCount});
  final int? addedCount;
  List<db.NotificationHistoryCompanion>? bulk;

  @override
  Future<int> importHistory(List<db.NotificationHistoryCompanion> e) async {
    bulk = e;
    return addedCount ?? e.length;
  }
}

class _FailingInsertStore extends _Store {
  @override
  Future<void> insertHistory(db.NotificationHistoryCompanion entry) async =>
      throw StateError('disk full');
}

AppNotification _fromActive(db.Notification r) => AppNotification(
  id: r.id,
  packageName: r.packageName,
  appName: r.appName,
  title: r.title,
  body: r.body,
  timestamp: r.timestamp,
  saved: r.saved,
);

AppNotification _fromHistory(db.NotificationHistoryData r) => AppNotification(
  id: r.id,
  packageName: r.packageName,
  appName: r.appName,
  title: r.title,
  body: r.body,
  timestamp: r.timestamp,
  saved: r.saved,
);

db.NotificationHistoryCompanion _toHistory(AppNotification n) =>
    db.NotificationHistoryCompanion(
      id: Value(n.id),
      packageName: Value(n.packageName),
      appName: Value(n.appName),
      title: Value(n.title),
      body: Value(n.body),
      timestamp: Value(n.timestamp),
      saved: Value(n.saved),
    );

class _Run {
  _Run(this.store, {DateTime? now, this.failBookmarkFor}) {
    importer = BackupImporter(
      store: store,
      fromActiveRow: _fromActive,
      fromHistoryRow: _fromHistory,
      toHistoryRow: _toHistory,
      setStoredSaved: (n, saved) async {
        if (n.id == failBookmarkFor) throw StateError('disk full');
        bookmarked.add(n.id);
      },
      clock: now == null ? null : () => now,
    );
  }
  final _Store store;
  final String? failBookmarkFor;
  late final BackupImporter importer;
  final calls = <String>[];
  final bookmarked = <String>[];

  Future<BackupImportResult> run(
    BackupContents c, {
    RetentionMergeCounts retention = (applied: 0, unreadable: false),
    RuleMergeCounts rules = (added: 0, present: 0, skipped: 0),
  }) => importer.run(
    c,
    mergeRetention: (m) async {
      calls.add('retention:${m.length}');
      return retention;
    },
    mergeRules: (c) async {
      calls.add('rules');
      return rules;
    },
    reload: () async => calls.add('reload'),
  );
}

void main() {
  test('new messages go to history with archivedAt set to the clock', () async {
    final at = DateTime.utc(2030, 1, 2, 3);
    final r = _Run(_Store(), now: at);
    final result = await r.run(
      BackupContents(notifications: [_n('1'), _n('2', title: 'x')]),
    );
    expect(result.imported, 2);
    expect(result.alreadyPresent, 0);
    expect(r.store.inserted.map((e) => e.id.value), ['1', '2']);
    expect(r.store.inserted.every((e) => e.archivedAt.value == at), isTrue);
  });

  test('a message already stored (active or history) is not added', () async {
    final a = _n('1');
    final b = _n('2', title: 'other');
    final r = _Run(_Store(active: [_activeRow(a)], history: [_historyRow(b)]));
    final result = await r.run(
      BackupContents(notifications: [a, b, _n('3', title: 'new')]),
    );
    expect(result.imported, 1);
    expect(result.alreadyPresent, 2);
    expect(r.store.inserted.single.id.value, '3');
  });

  test(
    'same package and id with another text is a different message',
    () async {
      final r = _Run(_Store(active: [_activeRow(_n('1'))]));
      final result = await r.run(
        BackupContents(notifications: [_n('1', title: 'changed')]),
      );
      expect(result.imported, 1);
      expect(r.store.inserted.single.id.value, '1');
    },
  );

  test(
    'a store that imports in bulk gets one call; its count is used',
    () async {
      final store = _BulkStore(addedCount: 1);
      final r = _Run(store);
      final result = await r.run(
        BackupContents(notifications: [_n('1'), _n('2', title: 'x')]),
      );
      expect(store.bulk, hasLength(2));
      expect(store.inserted, isEmpty);
      // One was not added (the store saw it as present): counted as present.
      expect(result.imported, 1);
      expect(result.alreadyPresent, 1);
    },
  );

  test(
    'a bookmark in the file switches saved on for the stored copy',
    () async {
      final stored = _n('1');
      final r = _Run(_Store(history: [_historyRow(stored)]));
      final result = await r.run(
        BackupContents(notifications: [_n('1', saved: true)]),
      );
      expect(result.bookmarksRestored, 1);
      expect(r.bookmarked, ['1']);
      expect(r.store.inserted, isEmpty);
    },
  );

  test('no bookmark change when the stored copy is saved already', () async {
    final r = _Run(_Store(history: [_historyRow(_n('1'), saved: true)]));
    final result = await r.run(
      BackupContents(notifications: [_n('1', saved: true)]),
    );
    expect(result.bookmarksRestored, 0);
    expect(r.bookmarked, isEmpty);
  });

  test('a failing bookmark write is skipped and not counted', () async {
    final r = _Run(
      _Store(history: [_historyRow(_n('1')), _historyRow(_n('2', title: 'y'))]),
      failBookmarkFor: '1',
    );
    final result = await r.run(
      BackupContents(
        notifications: [_n('1', saved: true), _n('2', title: 'y', saved: true)],
      ),
    );
    expect(result.bookmarksRestored, 1);
    expect(r.bookmarked, ['2']);
  });

  test('retention runs only with settings, before any insert', () async {
    final r = _Run(_Store());
    await r.run(BackupContents(notifications: [_n('1')]));
    expect(r.calls, ['rules', 'reload']);

    final r2 = _Run(_Store());
    final result = await r2.run(
      BackupContents(retention: const {'com.a': 3}, notifications: [_n('1')]),
      retention: (applied: 2, unreadable: true),
    );
    expect(r2.calls, ['retention:1', 'rules', 'reload']);
    expect(result.retentionApplied, 2);
    expect(result.retentionUnreadable, isTrue);
  });

  test('rule counts and the file skips are folded into the result', () async {
    final r = _Run(_Store());
    final result = await r.run(
      const BackupContents(
        skippedNotifications: 2,
        duplicatesInFile: 3,
        skippedRules: 1,
      ),
      rules: (added: 4, present: 5, skipped: 6),
    );
    expect(result.skipped, 5);
    expect(result.rulesImported, 4);
    expect(result.rulesAlreadyPresent, 5);
    expect(result.rulesSkipped, 6);
  });

  test('an unreadable database throws before anything is written', () async {
    final store = _Store()..readError = StateError('locked');
    final r = _Run(store);
    await expectLater(
      r.run(const BackupContents(retention: {'com.a': 3})),
      throwsStateError,
    );
    expect(r.calls, isEmpty);
    expect(store.inserted, isEmpty);
  });

  test('a saved copy in either list means no bookmark is written', () async {
    // The active copy is not saved, the history copy is: one saved copy is
    // enough, whichever comes first.
    final r = _Run(
      _Store(
        active: [_activeRow(_n('1'))],
        history: [_historyRow(_n('1'), saved: true)],
      ),
    );
    final result = await r.run(
      BackupContents(notifications: [_n('1', saved: true)]),
    );
    expect(result.alreadyPresent, 1);
    expect(result.bookmarksRestored, 0);
    expect(r.bookmarked, isEmpty);
  });

  test(
    'a message twice in the file is added once and counted present',
    () async {
      final r = _Run(_Store());
      final result = await r.run(
        BackupContents(notifications: [_n('1'), _n('1', saved: true)]),
      );
      expect(result.imported, 1);
      expect(result.alreadyPresent, 1);
      expect(r.store.inserted, hasLength(1));
    },
  );

  test('a failing history insert throws and nothing after it runs', () async {
    final store = _FailingInsertStore();
    final r = _Run(store);
    await expectLater(
      r.run(
        BackupContents(retention: const {'com.a': 3}, notifications: [_n('1')]),
      ),
      throwsStateError,
    );
    // Retention already ran (before the insert); rules and reload did not.
    expect(r.calls, ['retention:1']);
  });

  test('a failing rule merge throws before the reload', () async {
    final r = _Run(_Store());
    await expectLater(
      r.importer.run(
        BackupContents(notifications: [_n('1')]),
        mergeRetention: (_) async => (applied: 0, unreadable: false),
        mergeRules: (_) async => throw StateError('rules'),
        reload: () async => r.calls.add('reload'),
      ),
      throwsStateError,
    );
    expect(r.calls, isEmpty);
    expect(r.store.inserted, hasLength(1));
  });
}

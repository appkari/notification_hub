import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/services/notification_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AppNotification.isSilent', () {
    test('defaults to false and round-trips through toMap/fromMap', () {
      expect(AppNotification.fromMap({'id': 'x'}).isSilent, false);

      final silent = AppNotification.fromMap({'id': 'x', 'isSilent': true});
      expect(silent.isSilent, true);
      expect(AppNotification.fromMap(silent.toMap()).isSilent, true);
    });

    test('copyWith keeps and overrides the flag', () {
      final silent = AppNotification.fromMap({'id': 'x', 'isSilent': true});
      expect(silent.copyWith(title: 't').isSilent, true);
      expect(silent.copyWith(isSilent: false).isSilent, false);
    });
  });

  group('hide silent notifications', () {
    late _MemoryStore store;
    late NotificationProvider provider;

    setUp(() async {
      store = _MemoryStore([
        _row('loud-1', 'com.chat', silent: false),
        _row('quiet-1', 'com.chat', silent: true),
        _row('quiet-2', 'com.news', silent: true),
        _row('loud-2', 'com.mail', silent: false),
      ]);
      provider = NotificationProvider(
        store: store,
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
      );
      await provider.loadNotifications();
    });

    tearDown(() => provider.dispose());

    int shown() =>
        provider.getNotificationsByApp().values.expand((l) => l).length;

    test('shows silent notifications by default', () {
      expect(provider.hideSilentNotifications, false);
      expect(shown(), 4);
      expect(provider.hiddenSilentCount, 0);
    });

    test('hides silent ones without removing or deleting them', () async {
      await provider.setHideSilentNotifications(true);

      final groups = provider.getNotificationsByApp();
      expect(groups.keys, unorderedEquals(['com.chat', 'com.mail']));
      expect(groups['com.chat']!.map((n) => n.id), ['loud-1']);
      expect(provider.hiddenSilentCount, 2);

      // Still held in memory and in the store.
      expect(provider.notifications, hasLength(4));
      expect(store.rows, hasLength(4));
    });

    test('showing them again restores the full list', () async {
      await provider.setHideSilentNotifications(true);
      await provider.setHideSilentNotifications(false);

      expect(shown(), 4);
      expect(provider.hiddenSilentCount, 0);
    });

    test('pagination counts only visible notifications', () async {
      await provider.setHideSilentNotifications(true);

      final page0 = provider.getNotificationsByApp(page: 0, pageSize: 1);
      final page1 = provider.getNotificationsByApp(page: 1, pageSize: 1);
      final page2 = provider.getNotificationsByApp(page: 2, pageSize: 1);

      expect(page0.values.expand((l) => l), hasLength(1));
      expect(page1.values.expand((l) => l), hasLength(1));
      expect(page2, isEmpty);
    });

    test('the setting is persisted', () async {
      await provider.setHideSilentNotifications(true);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('hideSilentNotifications'), true);
    });

    test('Clear All leaves hidden silent notifications untouched', () async {
      await provider.setHideSilentNotifications(true);

      final cleared = await provider.clearAllNotifications();

      expect(cleared.map((n) => n.id), unorderedEquals(['loud-1', 'loud-2']));
      expect(
        provider.notifications.map((n) => n.id),
        unorderedEquals(['quiet-1', 'quiet-2']),
      );
      expect(
        store.rows.map((r) => r.id),
        unorderedEquals(['quiet-1', 'quiet-2']),
      );
      expect(
        store.history.map((h) => h.id.value),
        unorderedEquals(['loud-1', 'loud-2']),
      );
    });

    test('Clear All clears everything when silent ones are shown', () async {
      final cleared = await provider.clearAllNotifications();

      expect(cleared, hasLength(4));
      expect(provider.notifications, isEmpty);
      expect(store.rows, isEmpty);
    });
  });
}

db.Notification _row(String id, String packageName, {required bool silent}) {
  return db.Notification(
    id: id,
    packageName: packageName,
    appName: packageName,
    title: id,
    body: 'Body',
    timestamp: DateTime.now(),
    isRemoved: false,
    hasContentIntent: false,
    isSilent: silent,
  );
}

class _MemoryStore implements NotificationStore {
  _MemoryStore(List<db.Notification> initial) : rows = List.of(initial);

  final List<db.Notification> rows;
  final List<db.NotificationHistoryCompanion> history = [];

  @override
  Future<List<db.Notification>> getAllNotifications() async => List.of(rows);

  @override
  Future<void> deleteNotification(String id) async =>
      rows.removeWhere((r) => r.id == id);

  @override
  Future<void> clearNotifications() async => rows.clear();

  @override
  Future<void> insertHistory(db.NotificationHistoryCompanion entry) async =>
      history.add(entry);

  @override
  Future<List<db.NotificationHistoryData>> getAllHistory() async => [];

  @override
  Future<void> insertNotification(db.NotificationsCompanion entry) async {}

  @override
  Future<void> deleteHistory(String id) async {}

  @override
  Future<void> clearHistory() async {}

  @override
  Future<void> deleteHistoryOlderThan(DateTime cutoff) async {}

  @override
  Future<List<db.Notification>> getPaginatedNotifications(
    int offset,
    int limit,
  ) async => [];

  @override
  Future<void> restoreFromHistory(
    List<db.NotificationsCompanion> entries,
    List<String> historyIds,
  ) async {}
}

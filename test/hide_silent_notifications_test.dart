import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/screens/silent_notifications_screen.dart';
import 'package:notihub/services/notification_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('TrayNotification.fromMap reads the silent flag', () {
    final n = TrayNotification.fromMap({
      'key': 'k',
      'packageName': 'com.a',
      'appName': 'A',
      'title': 't',
      'body': 'b',
      'isSilent': true,
    });
    expect(n.isSilent, true);
    expect(TrayNotification.fromMap({'key': 'k'}).isSilent, false);
  });

  group('hiding notifications by key', () {
    late _MemoryStore store;
    late NotificationProvider provider;

    setUp(() async {
      store = _MemoryStore([
        _row('1', 'com.chat', 'key-1'),
        _row('2', 'com.chat', 'key-2'),
        _row('3', 'com.news', 'key-3'),
      ]);
      provider = _newProvider(store);
      await provider.loadNotifications();
    });

    tearDown(() => provider.dispose());

    List<String> shownIds() =>
        provider
            .getNotificationsByApp()
            .values
            .expand((l) => l)
            .map((n) => n.id)
            .toList()
          ..sort();

    test('everything is shown by default', () {
      expect(shownIds(), ['1', '2', '3']);
      expect(provider.hiddenCount, 0);
    });

    test('hides only the chosen notification, and keeps it stored', () async {
      await provider.setNotificationsHidden(['key-2'], true);

      expect(shownIds(), ['1', '3']);
      expect(provider.hiddenCount, 1);
      expect(provider.isNotificationHidden('key-2'), true);
      expect(provider.notifications, hasLength(3));
      expect(store.rows, hasLength(3));
    });

    test('showing it again restores it', () async {
      await provider.setNotificationsHidden(['key-2'], true);
      await provider.setNotificationsHidden(['key-2'], false);

      expect(shownIds(), ['1', '2', '3']);
      expect(provider.hiddenCount, 0);
    });

    test('hidden keys are persisted and reloaded', () async {
      await provider.setNotificationsHidden(['key-1', 'key-3'], true);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList('hiddenNotificationKeys'),
        unorderedEquals(['key-1', 'key-3']),
      );

      final reloaded = _newProvider(store);
      addTearDown(reloaded.dispose);
      await reloaded.testInitialize();
      expect(reloaded.isNotificationHidden('key-1'), true);
      expect(reloaded.isNotificationHidden('key-2'), false);
    });

    test('Clear All leaves hidden notifications untouched', () async {
      await provider.setNotificationsHidden(['key-2'], true);

      final cleared = await provider.clearAllNotifications();

      expect(cleared.map((n) => n.id), unorderedEquals(['1', '3']));
      expect(provider.notifications.map((n) => n.id), ['2']);
      expect(store.rows.map((r) => r.id), ['2']);
    });

    test('Clear All clears everything when nothing is hidden', () async {
      final cleared = await provider.clearAllNotifications();

      expect(cleared, hasLength(3));
      expect(provider.notifications, isEmpty);
    });
  });

  testWidgets(
    'silent screen lists only silent notifications and toggles hide',
    (tester) async {
      const channel = MethodChannel('notification_capture');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'getTrayNotifications') {
          return [
            _active('quiet-key', 'Quiet app', 'Quiet title', silent: true),
            _active('loud-key', 'Loud app', 'Loud title', silent: false),
          ];
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      final provider = _ListeningProvider(_MemoryStore([]));
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: const MaterialApp(home: SilentNotificationsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Quiet title'), findsOneWidget);
      expect(find.text('Loud title'), findsNothing);
      expect(provider.isNotificationHidden('quiet-key'), false);

      await tester.tap(find.text('Quiet title'));
      await tester.pumpAndSettle();
      expect(provider.isNotificationHidden('quiet-key'), true);

      await tester.tap(find.text('Quiet title'));
      await tester.pumpAndSettle();
      expect(provider.isNotificationHidden('quiet-key'), false);
    },
  );
}

NotificationProvider _newProvider(_MemoryStore store) => NotificationProvider(
  store: store,
  autoInitialize: false,
  enableSummaryNotificationUpdates: false,
);

class _ListeningProvider extends NotificationProvider {
  _ListeningProvider(NotificationStore store)
    : super(
        store: store,
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
      );

  @override
  bool get isListening => true;
}

Map<String, Object?> _active(
  String key,
  String app,
  String title, {
  required bool silent,
}) => {
  'key': key,
  'packageName': 'com.$key',
  'appName': app,
  'title': title,
  'body': '',
  'isSilent': silent,
};

db.Notification _row(String id, String packageName, String key) {
  return db.Notification(
    id: id,
    packageName: packageName,
    appName: packageName,
    title: id,
    body: 'Body',
    timestamp: DateTime.now(),
    isRemoved: false,
    key: key,
    hasContentIntent: false,
  );
}

class _MemoryStore implements NotificationStore {
  _MemoryStore(List<db.Notification> initial) : rows = List.of(initial);

  final List<db.Notification> rows;

  @override
  Future<List<db.Notification>> getAllNotifications() async => List.of(rows);

  @override
  Future<void> deleteNotification(String id) async =>
      rows.removeWhere((r) => r.id == id);

  @override
  Future<void> clearNotifications() async => rows.clear();

  @override
  Future<void> insertHistory(db.NotificationHistoryCompanion entry) async {}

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

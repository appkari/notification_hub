import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/services/backup_service.dart';
import 'package:notihub/services/blocked_log_store.dart';
import 'package:notihub/services/export_service.dart' show ExportService;
import 'package:notihub/services/privacy_lock_service.dart';
import 'package:notihub/utils/message_masking.dart';
import 'package:notihub/widgets/home/notification_item_widget.dart';
import 'package:notihub/widgets/privacy/privacy_lock_gate.dart';
import 'package:provider/provider.dart';
import 'notification_provider_test.dart' show FakeNotificationProvider;
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore;

NotificationProvider _mk(MemStore store, {BlockedLogStore? log}) =>
    NotificationProvider(
      notificationService: FakeService(),
      iconCacheService: FakeIcons(),
      store: store,
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
      blockedLog: log,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('notification_capture'),
          (call) async => null,
        );
  });

  group('backup and export keep every distinct message', () {
    test(
      'a history row is not dropped because an active row shares its id',
      () async {
        // An app posts id 1, the user dismisses it (history), the app posts
        // id 1 again with new text (active). Both are real messages.
        final store = MemStore();
        final p = _mk(store);
        addTearDown(p.dispose);
        final base = DateTime.now().subtract(const Duration(hours: 3));
        final old = AppNotification(
          id: '1',
          packageName: 'com.a',
          appName: 'A',
          title: 'Old',
          body: 'old message',
          timestamp: base,
        );
        await store.insertHistory(
          db.NotificationHistoryCompanion.insert(
            id: old.id,
            packageName: old.packageName,
            appName: old.appName,
            title: old.title,
            body: old.body,
            timestamp: old.timestamp,
          ),
        );
        await p.debugIngest(
          old.copyWith(
            title: 'New',
            body: 'new message',
            timestamp: base.add(const Duration(hours: 1)),
          ),
        );
        await p.loadNotifications();
        await p.loadHistory();

        final all = p.exportableNotifications;
        expect(
          all.map((n) => n.body),
          containsAll(['old message', 'new message']),
        );

        // The backup built from it, read back, keeps both.
        final text = BackupService.build(notifications: all, rules: const []);
        final parsed = BackupService.parse(
          Uint8List.fromList(text.codeUnits),
          now: DateTime.now(),
        );
        expect(parsed.notifications.length, 2);
      },
    );

    test('the same message in both tables is still exported once', () {
      final a = AppNotification(
        id: '1',
        packageName: 'com.a',
        appName: 'A',
        title: 'T',
        body: 'same',
        timestamp: DateTime(2026, 1, 1, 10),
      );
      final b = a.copyWith(timestamp: DateTime(2026, 1, 1, 10, 0, 0, 400));
      expect(ExportService.merge([a], [b]).length, 1);
    });
  });

  group('blocked log', () {
    test(
      'a replayed post hidden by an hours rule is logged, judged at its own time',
      () async {
        final dir = Directory.systemTemp.createTempSync('sweep_dart');
        addTearDown(() => dir.deleteSync(recursive: true));
        final log = BlockedLogStore(directory: () async => dir);
        final p = _mk(MemStore(), log: log);
        addTearDown(p.dispose);
        final posted = DateTime.now().subtract(const Duration(hours: 12));
        final from = posted.hour;
        await p.addRule(
          Rule.tryParse({
            'name': 'Night promos',
            'action': 'ignore',
            'anyWords': ['sale'],
            'fromHour': from,
            'toHour': (from + 1) % 24,
          })!,
        );
        await p.debugIngest(
          AppNotification(
            id: '7',
            packageName: 'com.shop',
            appName: 'Shop',
            title: 'Deal',
            body: 'big sale',
            timestamp: posted,
            fromQueue: true,
          ),
        );
        expect(p.notifications, isEmpty);
        // The log is written in the background; wait for that write.
        await p.debugFlushEvents();
        expect((await log.load()).map((e) => e.id), ['7']);
      },
    );
  });

  group('hide message text', () {
    testWidgets('a new text under a revealed id is hidden again', (t) async {
      SharedPreferences.setMockInitialValues({
        PrivacyController.hideTextKey: true,
      });
      final c = PrivacyController(authenticator: _NoAuth());
      await c.load();
      AppNotification chat(String body) => AppNotification(
        id: '5',
        packageName: 'com.chat',
        appName: 'Chat',
        title: 'Anna',
        body: body,
        timestamp: DateTime(2026, 1, 1, 12),
      );
      Widget host(AppNotification n) =>
          ChangeNotifierProvider<NotificationProvider>.value(
            value: FakeNotificationProvider(isListening: false),
            child: MaterialApp(
              builder:
                  (context, app) => PrivacyLockGate(controller: c, child: app!),
              home: Scaffold(body: NotificationItemWidget(notification: n)),
            ),
          );

      await t.pumpWidget(host(chat('first secret')));
      await t.pump();
      await t.tap(find.text(kHiddenBodyPlaceholder));
      await t.pump();
      expect(find.text('first secret'), findsOneWidget);

      // The app updates the same notification in place with new text.
      await t.pumpWidget(host(chat('second secret')));
      await t.pump();
      expect(find.text('second secret'), findsNothing);
      expect(find.text(kHiddenBodyPlaceholder), findsOneWidget);
    });
  });
}

class _NoAuth implements LockAuthenticator {
  @override
  Future<bool> isSupported() async => false;
  @override
  Future<bool> authenticate(String reason) async => false;
}

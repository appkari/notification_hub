import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/services/privacy_lock_service.dart';
import 'package:notihub/utils/message_masking.dart';
import 'package:notihub/widgets/home/notification_bar_view.dart';
import 'package:notihub/widgets/privacy/privacy_lock_gate.dart';
import 'package:notihub/services/notification_service.dart';
import 'package:notihub/services/notification_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('TrayNotification', () {
    test('reads the fields the native side sends', () {
      final n = TrayNotification.fromMap({
        'key': 'k',
        'packageName': 'com.a',
        'appName': 'A',
        'title': 't',
        'body': 'b',
        'isSilent': true,
        'canRemove': false,
        'importance': 2,
        'channelId': 'c',
        'channelName': 'Chan',
      });
      expect(n.isSilent, true);
      expect(n.canRemove, false);
      expect(n.importanceLabel, 'Low');
      expect(n.channelName, 'Chan');
    });

    test('isOngoing is read from the native map, not taken from canRemove', () {
      final n = TrayNotification.fromMap({
        'key': 'k',
        'canRemove': false,
        'isOngoing': false,
      });
      expect(n.canRemove, false);
      expect(n.isOngoing, false);
    });

    test('isOngoing follows canRemove when the native side omits it', () {
      expect(
        TrayNotification.fromMap({'key': 'k', 'canRemove': false}).isOngoing,
        true,
      );
      expect(TrayNotification.fromMap({'key': 'k'}).isOngoing, false);
    });

    test('defaults: not silent, removable, unknown importance', () {
      final n = TrayNotification.fromMap({'key': 'k'});
      expect(n.isSilent, false);
      expect(n.canRemove, true);
      expect(n.importanceLabel, 'Unknown');
    });
  });

  test('Dart channel method names match the Kotlin handlers', () {
    final kotlin =
        File(
          'android/app/src/main/kotlin/in/appkari/notihub/MainActivity.kt',
        ).readAsStringSync();
    expect(kotlin, contains('"${NotificationService.getActiveMethod}" ->'));
    expect(kotlin, contains('"${NotificationService.moveActiveMethod}" ->'));
    expect(kotlin, contains('"${NotificationService.snoozeActiveMethod}" ->'));
  });

  group('silent notifications screen', () {
    const channel = MethodChannel('notification_capture');
    final calls = <MethodCall>[];
    var nativeState = 'ok';
    final snoozedKeys = <String>{};

    void mockNative(WidgetTester tester) {
      calls.clear();
      nativeState = 'ok';
      snoozedKeys.clear();
      SharedPreferences.setMockInitialValues({});
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        switch (call.method) {
          case NotificationService.getActiveMethod:
            if (nativeState == 'disconnected') {
              return {
                'connected': false,
                'error': 'The notification listener is not connected yet',
                'items': <Object?>[],
              };
            }
            if (nativeState == 'throws') {
              throw PlatformException(code: 'X', message: 'boom');
            }
            return {
              'connected': true,
              'error': null,
              'items':
                  <Object?>[
                        _tray(
                          'quiet-key',
                          'com.quiet',
                          'Quiet title',
                          silent: true,
                          body: 'Secret code 4242',
                        ),
                        _tray(
                          'loud-key',
                          'com.loud',
                          'Loud title',
                          silent: false,
                        ),
                        _tray(
                          'ongoing-key',
                          'com.ongoing',
                          'Ongoing title',
                          silent: true,
                          canRemove: false,
                        ),
                        _tray(
                          'fgs-key',
                          'org.mozilla.firefox',
                          'Download complete',
                          silent: true,
                          canRemove: false,
                          isOngoing: false,
                        ),
                        _tray(
                          'excluded-key',
                          'com.whatsapp',
                          'Excluded title',
                          silent: true,
                        ),
                      ]
                      .where((m) => !snoozedKeys.contains((m as Map)['key']))
                      .toList(),
            };
          case NotificationService.snoozeActiveMethod:
            final keys = List<String>.from(
              (call.arguments as Map)['keys'] as List,
            );
            snoozedKeys.addAll(keys);
            return keys;
          case NotificationService.moveActiveMethod:
            return List<String>.from((call.arguments as Map)['keys'] as List);
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
    }

    Future<void> pumpScreen(WidgetTester tester) async {
      mockNative(tester);
      final provider = _ListeningProvider();
      addTearDown(provider.dispose);
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: const MaterialApp(home: Scaffold(body: NotificationBarView())),
        ),
      );
      await tester.pumpAndSettle();
    }

    List<MethodCall> snoozes() =>
        calls
            .where((c) => c.method == NotificationService.snoozeActiveMethod)
            .toList();

    List<MethodCall> moves() =>
        calls
            .where((c) => c.method == NotificationService.moveActiveMethod)
            .toList();

    testWidgets(
      'a dismissable foreground-service notification is not Ongoing',
      (tester) async {
        await pumpScreen(tester);

        expect(find.text('Ongoing title'), findsOneWidget);
        expect(find.text('Download complete'), findsNothing);
      },
    );

    testWidgets('lists silent, then ongoing, with importance', (tester) async {
      await pumpScreen(tester);

      expect(find.text('Silent'), findsOneWidget);
      expect(find.text('Alerting (1)'), findsNothing);
      expect(find.text('Ongoing'), findsOneWidget);
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('Ongoing title'), greaterThan(top('Quiet title')));
      expect(find.text('Quiet title'), findsOneWidget);
      expect(find.textContaining('Importance: Low'), findsWidgets);
    });

    testWidgets('hides the body when hide message text is on', (tester) async {
      SharedPreferences.setMockInitialValues({
        PrivacyController.hideTextKey: true,
      });
      final privacy = PrivacyController(
        authenticator: _NoAuth(),
        uptime: () => Duration.zero,
        setSecureWindow: (_) async {},
      );
      await privacy.load();
      mockNative(tester);
      final provider = _ListeningProvider();
      addTearDown(provider.dispose);
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: MaterialApp(
            home: PrivacyScope(
              controller: privacy,
              child: const Scaffold(body: NotificationBarView()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Secret code 4242'), findsNothing);
      expect(find.text(kHiddenBodyPlaceholder), findsOneWidget);
      await tester.tap(find.text(kHiddenBodyPlaceholder));
      await tester.pumpAndSettle();
      expect(find.text('Secret code 4242'), findsOneWidget);
    });

    testWidgets('says so when the listener is not connected', (tester) async {
      mockNative(tester);
      nativeState = 'disconnected';
      final provider = _ListeningProvider();
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: const MaterialApp(home: Scaffold(body: NotificationBarView())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Cannot read the notification bar'),
        findsOneWidget,
      );
      expect(find.textContaining('not connected yet'), findsOneWidget);
    });

    testWidgets('says so when the native call fails', (tester) async {
      mockNative(tester);
      nativeState = 'throws';
      final provider = _ListeningProvider();
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: const MaterialApp(home: Scaffold(body: NotificationBarView())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Cannot read the notification bar'),
        findsOneWidget,
      );
      expect(find.textContaining('boom'), findsOneWidget);
    });

    testWidgets('tapping a notification moves it out of the bar', (
      tester,
    ) async {
      await pumpScreen(tester);

      await tester.tap(find.text('Quiet title'));
      await tester.pumpAndSettle();

      expect(moves(), hasLength(1));
      expect((moves().single.arguments as Map)['keys'], ['quiet-key']);
      expect(find.text('Quiet title'), findsNothing);
      expect(find.text('Silent'), findsOneWidget);
    });

    testWidgets('ongoing is snoozed and stays listed, excluded is not moved', (
      tester,
    ) async {
      await pumpScreen(tester);

      await tester.tap(find.text('Ongoing title'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 hour'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Excluded title'));
      await tester.pumpAndSettle();

      expect(snoozes(), hasLength(1));
      expect((snoozes().single.arguments as Map)['keys'], ['ongoing-key']);
      expect((snoozes().single.arguments as Map)['durationMs'], 3600000);
      expect(moves(), isEmpty);
      // The snoozed notification stays listed with its return time.
      expect(find.text('Ongoing title'), findsOneWidget);
      expect(find.textContaining('Snoozed till'), findsOneWidget);
      expect(find.text('Ongoing'), findsOneWidget);
      expect(find.text('Excluded title'), findsOneWidget);
    });

    testWidgets('remove-all moves only the movable silent ones', (
      tester,
    ) async {
      await pumpScreen(tester);

      await tester.tap(
        find.byTooltip('Remove all silent from the notification bar'),
      );
      await tester.pumpAndSettle();

      expect(moves(), hasLength(1));
      expect((moves().single.arguments as Map)['keys'], ['quiet-key']);
    });
  });
}

Map<String, Object?> _tray(
  String key,
  String package,
  String title, {
  required bool silent,
  bool canRemove = true,
  bool? isOngoing,
  String body = '',
}) => {
  'key': key,
  'packageName': package,
  'appName': package,
  'title': title,
  'body': body,
  'isSilent': silent,
  'canRemove': canRemove,
  if (isOngoing != null) 'isOngoing': isOngoing,
  'importance': silent ? 2 : 3,
};

class _ListeningProvider extends NotificationProvider {
  @override
  Future<bool> hasNotificationAccess() async => true;

  _ListeningProvider()
    : super(
        store: _EmptyStore(),
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
      );

  @override
  bool get isListening => true;
}

class _EmptyStore implements NotificationStore {
  @override
  Future<void> setSaved(String packageName, String id, bool saved) async {}

  @override
  Future<List<db.Notification>> getAllNotifications() async => [];
  @override
  Future<void> deleteNotificationRow(int rowId) async {}
  @override
  Future<void> clearNotifications() async {}
  @override
  Future<void> insertHistory(db.NotificationHistoryCompanion entry) async {}
  @override
  Future<List<db.NotificationHistoryData>> getAllHistory() async => [];
  @override
  Future<void> insertNotification(db.NotificationsCompanion entry) async {}
  @override
  Future<void> deleteHistory(String packageName, String id) async {}
  @override
  Future<void> clearHistory() async {}
  @override
  Future<void> deleteHistoryOlderThan(DateTime cutoff) async {}
  @override
  Future<void> pruneHistory({
    DateTime? defaultCutoff,
    Map<String, DateTime?> overrideCutoffs = const {},
  }) async {}
  @override
  Future<List<db.Notification>> getPaginatedNotifications(
    int offset,
    int limit,
  ) async => [];
  @override
  Future<void> restoreFromHistory(
    List<db.NotificationsCompanion> entries,
  ) async {}
}

class _NoAuth implements LockAuthenticator {
  @override
  Future<bool> isSupported() async => true;

  @override
  Future<bool> authenticate(String reason) async => false;
}

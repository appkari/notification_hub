import 'dart:convert' show jsonDecode, jsonEncode;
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
import 'package:notihub/widgets/section_header.dart';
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
        'canRemove': false,
        'importance': 2,
        'channelId': 'c',
        'channelName': 'Chan',
      });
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

    test('defaults: removable, unknown importance', () {
      final n = TrayNotification.fromMap({'key': 'k'});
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
    expect(kotlin, contains('"${NotificationService.snoozeActiveMethod}" ->'));
  });

  test('the native snapshot sends Android\'s own snoozed list', () {
    final service =
        File(
          'android/app/src/main/kotlin/in/appkari/notihub/NotiHubNotificationService.kt',
        ).readAsStringSync();
    expect(service, contains('"snoozed" to snoozedSnapshot()'));
    expect(service, contains('snoozedNotifications'));
  });

  group('notification bar screen', () {
    const channel = MethodChannel('notification_capture');
    final calls = <MethodCall>[];
    var nativeState = 'ok';
    var unsnoozeWorks = true;
    final snoozedKeys = <String>{};
    // What the mocked Android reports as snoozed; null is an older native side
    // that does not send the list.
    List<Object?>? Function()? androidSnoozed;

    void mockNative(WidgetTester tester) {
      calls.clear();
      nativeState = 'ok';
      snoozedKeys.clear();
      androidSnoozed = null;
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
            final reported = androidSnoozed?.call();
            return {
              'connected': true,
              'error': null,
              if (reported != null) 'snoozed': reported,
              'items':
                  <Object?>[
                        _tray(
                          'quiet-key',
                          'com.quiet',
                          'Quiet title',
                          silent: true,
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
                          body: 'Secret code 4242',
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
          case NotificationService.unsnoozeMethod:
            if (unsnoozeWorks) {
              snoozedKeys.remove((call.arguments as Map)['key']);
            }
            return true;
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

    testWidgets(
      'a dismissable foreground-service notification is not Ongoing',
      (tester) async {
        await pumpScreen(tester);

        expect(find.text('Ongoing title'), findsOneWidget);
        expect(find.text('Download complete'), findsNothing);
      },
    );

    Future<void> snoozeThenUnsnooze(WidgetTester tester) async {
      await tester.tap(find.text('Ongoing title'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 hour'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('Snoozed till'), findsOneWidget);
      await tester.tap(find.byTooltip('Unsnooze'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    testWidgets('unsnooze brings it back when Android does', (tester) async {
      await pumpScreen(tester);
      await snoozeThenUnsnooze(tester);

      expect(find.text('Unsnoozed'), findsOneWidget);
      expect(find.textContaining('Snoozed till'), findsNothing);
      expect(find.text('Ongoing title'), findsOneWidget);
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('unsnooze says so when Android ignores it', (tester) async {
      unsnoozeWorks = false;
      addTearDown(() => unsnoozeWorks = true);
      await pumpScreen(tester);
      await snoozeThenUnsnooze(tester);

      expect(find.textContaining('did not bring it back'), findsOneWidget);
      expect(find.textContaining('Snoozed till'), findsOneWidget);
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('unsnooze all brings every snoozed one back', (tester) async {
      await pumpScreen(tester);
      expect(find.text('Unsnooze all'), findsNothing);
      await tester.tap(find.text('Snooze all'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 hour'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final count = find.textContaining('Snoozed till').evaluate().length;
      expect(count, greaterThan(0));

      await tester.tap(find.text('Unsnooze all'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(
        calls.where((c) => c.method == NotificationService.unsnoozeMethod),
        hasLength(count),
      );
      expect(find.textContaining('Snoozed till'), findsNothing);
      expect(find.text('Unsnooze all'), findsNothing);
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('a section heading fits a narrow screen with large text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.6)),
                child: child!,
              ),
          home: Scaffold(
            body: SectionHeader(
              title: 'Snoozed',
              count: 12,
              trailing: OutlinedButton.icon(
                onPressed: () {},
                icon: const Icon(Icons.alarm_off_outlined),
                label: const Text('Unsnooze all'),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('lists only ongoing ones, with importance', (tester) async {
      await pumpScreen(tester);

      // A dismissable notification is not listed here, silent or not.
      expect(find.text('Silent'), findsNothing);
      expect(find.text('Quiet title'), findsNothing);
      expect(find.text('Loud title'), findsNothing);
      expect(find.text('Excluded title'), findsNothing);
      expect(find.text('Ongoing'), findsOneWidget);
      expect(find.text('Ongoing title'), findsOneWidget);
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

    String storedSnoozed(List<Map<String, Object?>> items) => jsonEncode(items);

    Map<String, Object?> record(String key, String title, DateTime until) => {
      'key': key,
      'packageName': 'com.$key',
      'appName': 'App $key',
      'title': title,
      'body': '',
      'until': until.millisecondsSinceEpoch,
    };

    Future<void> pumpWithStored(
      WidgetTester tester,
      List<Map<String, Object?>> stored,
      List<Object?>? Function()? android, {
      DateTime Function()? clock,
    }) async {
      mockNative(tester);
      SharedPreferences.setMockInitialValues({
        'snoozedOngoing': storedSnoozed(stored),
      });
      androidSnoozed = android;
      final provider = _ListeningProvider();
      addTearDown(provider.dispose);
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: MaterialApp(
            home: Scaffold(body: NotificationBarView(clock: clock)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<List<String>> savedKeys() async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('snoozedOngoing');
      if (raw == null) return [];
      return [
        for (final m in jsonDecode(raw) as List) (m as Map)['key'] as String,
      ];
    }

    final soon = DateTime.now().add(const Duration(hours: 5));

    testWidgets('snoozed list follows what Android really has snoozed', (
      tester,
    ) async {
      await pumpWithStored(
        tester,
        [
          record('kept', 'Kept title', soon),
          record('gone', 'Gone title', soon),
        ],
        () => [
          _tray('kept', 'com.kept', 'Kept title', silent: true),
          _tray('foreign', 'com.foreign', 'Foreign title', silent: true),
        ],
      );

      expect(find.text('Kept title'), findsOneWidget);
      expect(find.text('Foreign title'), findsOneWidget);
      expect(find.text('Gone title'), findsNothing);
      // The one the app snoozed has its return time, the other does not.
      expect(find.textContaining('Snoozed till'), findsOneWidget);
      expect(find.textContaining('Snoozed', findRichText: true), findsWidgets);
      // Not listed by Android: hidden, but its record stays until it expires.
      expect(await savedKeys(), ['kept', 'gone']);
    });

    testWidgets(
      'an empty list from Android hides entries but keeps the record',
      (tester) async {
        await pumpWithStored(tester, [record('a', 'A title', soon)], () => []);

        expect(find.text('A title'), findsNothing);
        expect(await savedKeys(), ['a']);
      },
    );

    testWidgets('an entry Android lists again later is shown again', (
      tester,
    ) async {
      await pumpWithStored(tester, [record('a', 'A title', soon)], () => []);
      expect(find.text('A title'), findsNothing);

      androidSnoozed = () => [_tray('a', 'com.a', 'A title', silent: true)];
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: _ListeningProvider(),
          child: const MaterialApp(home: Scaffold(body: NotificationBarView())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('A title'), findsOneWidget);
      expect(find.textContaining('Snoozed till'), findsOneWidget);
      expect(await savedKeys(), ['a']);
    });

    testWidgets('an expired entry is pruned, a live one is kept', (
      tester,
    ) async {
      await pumpWithStored(tester, [
        record(
          'old',
          'Old title',
          DateTime.now().subtract(const Duration(hours: 1)),
        ),
        record('live', 'Live title', soon),
      ], () => []);

      expect(await savedKeys(), ['live']);
    });

    testWidgets('an older native side keeps the app record', (tester) async {
      await pumpWithStored(tester, [record('a', 'A title', soon)], null);

      expect(find.text('A title'), findsOneWidget);
      expect(find.textContaining('Snoozed till'), findsOneWidget);
      expect(await savedKeys(), ['a']);
    });

    Future<void> snoozeOngoing(WidgetTester tester) async {
      await tester.tap(find.text('Ongoing title'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 hour'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }

    Future<Map<String, Object?>> savedRecord() async {
      final prefs = await SharedPreferences.getInstance();
      return ((jsonDecode(prefs.getString('snoozedOngoing')!) as List).single
              as Map)
          .cast<String, Object?>();
    }

    int loads() =>
        calls
            .where((c) => c.method == NotificationService.getActiveMethod)
            .length;

    testWidgets('a snooze Android has not listed stays visible, then hides', (
      tester,
    ) async {
      var fakeNow = DateTime.now();
      await pumpWithStored(tester, [], () => [], clock: () => fakeNow);

      await snoozeOngoing(tester);
      // Android lists nothing yet: the fresh snooze is still shown.
      expect(find.text('Ongoing title'), findsOneWidget);
      expect(find.textContaining('Snoozed till'), findsOneWidget);
      expect((await savedRecord())['snoozedAt'], isNotNull);

      // A delayed reload looks again, without any user action.
      final before = loads();
      await tester.pump(const Duration(seconds: 6));
      expect(loads(), greaterThan(before));
      expect(find.text('Ongoing title'), findsOneWidget);

      // After the grace period Android still lists nothing: hidden, but the
      // record is kept, and a second reload does this by itself.
      fakeNow = fakeNow.add(const Duration(minutes: 3));
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
      expect(find.text('Ongoing title'), findsNothing);
      expect((await savedRecord())['key'], 'ongoing-key');
    });

    testWidgets('a late listing by Android is picked up by the reload', (
      tester,
    ) async {
      var fakeNow = DateTime.now();
      var listed = false;
      await pumpWithStored(
        tester,
        [],
        () =>
            listed
                ? [
                  _tray(
                    'ongoing-key',
                    'com.ongoing',
                    'Ongoing title',
                    silent: true,
                  ),
                ]
                : [],
        clock: () => fakeNow,
      );
      await snoozeOngoing(tester);
      listed = true;
      fakeNow = fakeNow.add(const Duration(minutes: 3));
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
      // Listed by Android, so it stays after the grace period.
      expect(find.text('Ongoing title'), findsOneWidget);
      expect(find.textContaining('Snoozed till'), findsOneWidget);
    });

    testWidgets('a snooze survives a restart within the grace period', (
      tester,
    ) async {
      await pumpWithStored(tester, [], () => []);
      await snoozeOngoing(tester);
      expect((await savedRecord())['key'], 'ongoing-key');

      // The app restarts (a fresh view) right away; Android lists nothing yet.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: _ListeningProvider(),
          child: const MaterialApp(home: Scaffold(body: NotificationBarView())),
        ),
      );
      await tester.pumpAndSettle();
      expect((await savedRecord())['key'], 'ongoing-key');
      expect(find.text('Ongoing title'), findsOneWidget);
      expect(find.textContaining('Snoozed till'), findsOneWidget);
    });

    testWidgets('an entry back in the bar wins over a stale record', (
      tester,
    ) async {
      // 'ongoing-key' is active in the mocked bar and also in the record.
      await pumpWithStored(tester, [
        record('ongoing-key', 'Ongoing title', soon),
      ], () => []);
      expect(find.textContaining('Snoozed till'), findsNothing);
      expect(await savedKeys(), isEmpty);

      // Same with an older native side (no list from Android).
      await tester.pumpWidget(const SizedBox());
      await pumpWithStored(tester, [
        record('ongoing-key', 'Ongoing title', soon),
      ], null);
      expect(find.textContaining('Snoozed till'), findsNothing);
      expect(await savedKeys(), isEmpty);
    });

    testWidgets('ongoing is snoozed and stays listed', (tester) async {
      await pumpScreen(tester);

      await tester.tap(find.text('Ongoing title'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 hour'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(snoozes(), hasLength(1));
      expect((snoozes().single.arguments as Map)['keys'], ['ongoing-key']);
      expect((snoozes().single.arguments as Map)['durationMs'], 3600000);
      // The snoozed notification stays listed with its return time.
      expect(find.text('Ongoing title'), findsOneWidget);
      expect(find.textContaining('Snoozed till'), findsOneWidget);
      // It moved from the Ongoing section to the Snoozed one.
      expect(find.text('Ongoing'), findsNothing);
      expect(find.text('Snoozed'), findsOneWidget);
      // Let the delayed reloads run.
      await tester.pump(const Duration(minutes: 3));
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

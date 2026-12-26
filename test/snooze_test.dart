import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/subscription_provider.dart';
import 'package:notihub/screens/app_shell.dart';
import 'package:notihub/screens/home_screen.dart';
import 'package:notihub/services/new_apps_service.dart';
import 'package:notihub/services/notification_service.dart';
import 'package:notihub/services/shade_snoozes.dart';
import 'package:notihub/widgets/snooze_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show FakeIcons, FakeService, MemStore, note;

class _Service extends FakeService {
  final scheduled = <int, DateTime>{};
  final cancelled = <int>[];

  final _openTabs = ValueNotifier(0);

  @override
  ValueNotifier<int> get openTabRequests => _openTabs;

  String? launchTab;

  final shadeSnoozed = <String>[];
  final shadeUnsnoozed = <String>[];

  @override
  Future<Set<String>> snoozeActive(
    Iterable<String> keys, {
    Duration duration = const Duration(days: 7),
  }) async {
    shadeSnoozed.addAll(keys);
    return keys.toSet();
  }

  @override
  Future<bool> unsnooze(String key) async {
    shadeUnsnoozed.add(key);
    return true;
  }

  @override
  Future<TraySnapshot> getTraySnapshot() async => TraySnapshot(
    items: const [],
    connected: true,
    snoozed: [
      for (final key in shadeSnoozed)
        TrayNotification.fromMap({'key': key, 'packageName': 'com.a'}),
    ],
  );

  @override
  Future<List<SnoozedNotification>> loadSnoozed() async => [];

  @override
  Future<void> saveSnoozed(List<SnoozedNotification> items) async {}

  @override
  Future<String?> takeLaunchTab() async {
    final tab = launchTab;
    launchTab = null;
    return tab;
  }

  @override
  Future<void> scheduleSnoozeReminder(
    int id,
    DateTime at,
    String appName,
  ) async => scheduled[id] = at;

  @override
  Future<void> cancelSnoozeReminder(int id) async => cancelled.add(id);
}

NotificationProvider _provider(_Service service) => NotificationProvider(
  notificationService: service,
  iconCacheService: FakeIcons(),
  store: MemStore(),
  autoInitialize: false,
  enableSummaryNotificationUpdates: false,
);

class _Ready extends NotificationProvider {
  _Ready(this.service)
    : super(
        notificationService: service,
        iconCacheService: FakeIcons(),
        store: MemStore(),
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
      );

  final _Service service;

  @override
  bool get isInitialized => true;

  @override
  bool get isListening => true;

  @override
  Future<bool> hasNotificationAccess() async => true;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  DateTime later() => DateTime.now().add(const Duration(hours: 1));

  test(
    'a snooze hides the row, schedules a reminder and can be undone',
    () async {
      final service = _Service();
      final p = _provider(service);
      addTearDown(p.dispose);
      await p.debugIngest(note('1'));
      final n = p.notifications.single;

      final until = later();
      await p.snooze(n, until);
      expect(p.notifications, isEmpty);
      expect(p.snoozedNotifications.single.id, '1');
      expect(service.scheduled, {n.rowId: until});

      await p.unsnooze(n);
      await p.debugFlushEvents();
      expect(p.notifications, hasLength(1));
      expect(p.snoozedNotifications, isEmpty);
      expect(service.cancelled, [n.rowId]);
    },
  );

  test('a snooze takes a removable notification out of the shade', () async {
    final service = _Service();
    final p = _provider(service);
    addTearDown(p.dispose);
    await p.debugIngest(note('1').copyWith(key: 'k1'));
    service.savedTrayRemovals.clear();

    await p.snooze(p.notifications.single, later());

    expect(service.savedTrayRemovals, ['k1']);
    expect(service.shadeSnoozed, isEmpty);
  });

  test('one that cannot be removed is snoozed in the shade instead', () async {
    final service = _Service()..stuckKeys.add('k1');
    final p = _provider(service);
    addTearDown(p.dispose);
    await p.debugIngest(note('1').copyWith(key: 'k1'));
    final n = p.notifications.single;

    await p.snooze(n, later());
    expect(service.shadeSnoozed, ['k1']);

    await p.unsnooze(n);
    expect(service.shadeUnsnoozed, ['k1']);
  });

  test('clearing keeps snoozed rows and unsaved shade entries', () async {
    for (final clear in [
      (NotificationProvider p) => p.clearAppNotifications('com.a'),
      (NotificationProvider p) => p.clearAllNotifications(),
    ]) {
      final service = _Service();
      final p = _provider(service);
      addTearDown(p.dispose);
      await p.debugIngest(note('1').copyWith(key: 'k1'));
      await p.debugIngest(note('2').copyWith(key: 'k2'));
      await p.snooze(p.notifications.firstWhere((n) => n.id == '1'), later());
      service.trayRemovals.clear();

      await clear(p);

      expect(p.snoozedNotifications.single.id, '1');
      expect(service.trayRemovals, ['k2']);
    }
  });

  test('a snooze rule also snoozes what cannot be removed, once', () async {
    final gate = NotificationProvider.startupGateTimeout;
    NotificationProvider.startupGateTimeout = Duration.zero;
    addTearDown(() => NotificationProvider.startupGateTimeout = gate);
    final service = _Service()..stuckKeys.add('k1');
    final p = _provider(service);
    addTearDown(p.dispose);
    await p.addRule(
      Rule.tryParse({
        'id': 'r',
        'name': 'r',
        'action': 'snooze',
        'snoozeMinutes': 60,
        'anyWords': ['sync'],
      })!,
    );
    final post = note('1', title: 'sync', body: 'running').copyWith(key: 'k1');

    await p.debugReceive(post);
    expect(service.shadeSnoozed, ['k1']);
    expect(p.notifications, isEmpty);

    // The time is up and Android posts it again.
    await ShadeSnoozes().end('k1');
    await p.unsnooze(p.snoozedNotifications.single);
    service.shadeSnoozed.clear();
    await p.debugReceive(post);
    expect(p.notifications, hasLength(1));
    expect(service.shadeSnoozed, isEmpty);

    // New text is a new matter for the rule.
    await p.debugReceive(post.copyWith(body: 'failed'));
    expect(service.shadeSnoozed, ['k1']);
  });

  test('an ended snooze is back, unread until the tab is seen', () async {
    final p = _provider(_Service());
    addTearDown(p.dispose);
    await p.debugIngest(note('1'));

    await p.snooze(
      p.notifications.single,
      DateTime.now().subtract(const Duration(seconds: 1)),
    );
    expect(p.notifications, hasLength(1));
    expect(p.unreadSnoozeCount, 1);

    p.markSnoozesSeen();
    expect(p.unreadSnoozeCount, 0);
    expect(p.endedSnoozes, hasLength(1));
    p.forgetEndedSnooze(p.endedSnoozes.single.$2);
    expect(p.endedSnoozes, isEmpty);
  });

  test('the same post again keeps the snooze, new text ends it', () async {
    final service = _Service();
    final p = _provider(service);
    addTearDown(p.dispose);
    await p.debugIngest(note('1'));
    await p.snooze(p.notifications.single, later());

    await p.debugIngest(note('1'));
    expect(p.notifications, isEmpty);

    await p.debugIngest(note('1', title: 'changed'));
    await p.debugFlushEvents();
    expect(p.notifications.single.title, 'changed');
    expect(service.cancelled, hasLength(1));
  });

  test('the evening choice is offered only before 5 pm', () {
    List<String> labels(int hour) => [
      for (final c in snoozeChoices(DateTime(2026, 6, 1, hour))) c.$1,
    ];
    expect(labels(10), contains('This evening'));
    expect(labels(17), isNot(contains('This evening')));
  });

  testWidgets('tabs: save from a row, snooze badge and reminder tap', (
    tester,
  ) async {
    final service = _Service();
    final p = _Ready(service);
    // Both run in the test's own zone, so the provider's queue keeps moving.
    final ingest = p.debugIngest(note('1', title: 'Parcel'));
    await tester.pump(const Duration(seconds: 1));
    await ingest;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<NotificationProvider>.value(value: p),
          ChangeNotifierProvider<SubscriptionProvider>(
            create: (_) => SubscriptionProvider(),
          ),
        ],
        child: MaterialApp(
          home: AppShell(
            inbox: HomeScreen(
              newAppsService: NewAppsService(loadInstalled: () async => []),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved'));
    await tester.pumpAndSettle();
    expect(find.text('Parcel'), findsOneWidget);

    await tester.tap(find.text('Inbox'));
    await tester.pumpAndSettle();
    final snoozing = p.snooze(
      p.notifications.single,
      DateTime.now().subtract(const Duration(seconds: 1)),
    );
    await tester.pump(const Duration(seconds: 1));
    await snoozing;
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Badge), matching: find.text('1')),
      findsOneWidget,
    );

    service.launchTab = 'snoozed';
    service.openTabRequests.value++;
    await tester.pumpAndSettle();
    expect(find.text('Back now'), findsOneWidget);
    expect(p.unreadSnoozeCount, 0);

    await tester.pumpWidget(const SizedBox());
    p.dispose();
  });

  test('a microsecond row id reaches Android as a non-negative int', () async {
    const channel = MethodChannel('notification_capture');
    final ids = <int>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      ids.add((call.arguments as Map)['id'] as int);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    // Its low 32 bits read as a negative int.
    const rowId = (400000 << 32) | 0x80000005;
    final service = NotificationService();
    await service.scheduleSnoozeReminder(rowId, DateTime(2030), 'Chat');
    await service.cancelSnoozeReminder(rowId);

    expect(ids, [5, 5]);
  });
}

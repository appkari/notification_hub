import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/blocked_entry.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/screens/blocked_log_screen.dart';
import 'package:notihub/services/blocked_log_store.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/services/privacy_lock_service.dart';
import 'package:notihub/utils/message_masking.dart';
import 'package:notihub/widgets/privacy/privacy_lock_gate.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';

final DateTime _now = DateTime.now();

BlockedEntry entry(
  String id, {
  String pkg = 'com.shop',
  BlockedReason reason = BlockedReason.rule,
  DateTime? blockedAt,
  DateTime? notificationTime,
  String? ruleId = 'r1',
  String? channelId,
  String body = 'body',
}) => BlockedEntry(
  id: id,
  packageName: pkg,
  appName: 'Shop',
  title: 'title $id',
  body: body,
  notificationTime: notificationTime ?? _now.subtract(const Duration(hours: 1)),
  blockedAt: blockedAt ?? _now,
  reason: reason,
  ruleId: reason == BlockedReason.rule ? ruleId : null,
  ruleName: reason == BlockedReason.rule ? 'No promos' : null,
  channelId: channelId,
  channelName: channelId,
);

AppNotification note(
  String id, {
  String pkg = 'com.shop',
  String body = 'big sale today',
  String? channelId,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: 'Shop',
  title: 'Deal $id',
  body: body,
  timestamp: DateTime.now(),
  channelId: channelId,
  channelName: channelId,
);

class _Store implements NotificationStore {
  final saved = <String>[];

  @override
  Future<void> insertNotification(entry) async {
    saved.add(entry.id.value);
  }

  @override
  Future<void> setSaved(String packageName, String id, bool saved) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) async => null;
}

class _NoAuth implements LockAuthenticator {
  @override
  Future<bool> isSupported() async => false;

  @override
  Future<bool> authenticate(String reason) async => false;
}

class _ClearFails extends BlockedLogStore {
  _ClearFails(Directory dir) : super(directory: () async => dir);

  @override
  Future<void> clear() => Future<void>.error(StateError('disk full'));
}

/// A store whose writes fail, once synchronously and once with a failed future.
class _FailingLog extends BlockedLogStore {
  _FailingLog({required this.sync});
  final bool sync;
  int calls = 0;

  @override
  Future<void> add(BlockedEntry entry, {DateTime? now}) {
    calls++;
    if (sync) throw StateError('disk full');
    return Future<void>.error(StateError('disk full'));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late BlockedLogStore log;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('notification_capture'),
          (call) async => null,
        );
    dir = Directory.systemTemp.createTempSync('blocked_log_test');
    log = BlockedLogStore(directory: () async => dir);
  });
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  NotificationProvider newProvider({
    _Store? store,
    BlockedLogStore? blockedLog,
  }) {
    final provider = NotificationProvider(
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
      store: store ?? _Store(),
      blockedLog: blockedLog ?? log,
    );
    addTearDown(provider.dispose);
    return provider;
  }

  Future<void> addIgnoreRule(NotificationProvider p) => p.addRule(
    Rule.tryParse({
      'name': 'No promos',
      'action': 'ignore',
      'anyWords': ['sale'],
    })!,
  );

  group('BlockedLogStore', () {
    test('keeps newest first', () async {
      await log.add(
        entry('a', blockedAt: _now.subtract(const Duration(hours: 2))),
        now: _now,
      );
      await log.add(
        entry('b', blockedAt: _now.subtract(const Duration(hours: 1))),
        now: _now,
      );
      await log.add(entry('c'), now: _now);
      final list = await log.load(now: _now);
      expect(list.map((e) => e.id).toList(), ['c', 'b', 'a']);
    });

    test('keeps at most 200 entries and drops the oldest', () async {
      for (var i = 0; i < 205; i++) {
        await log.add(
          entry('n$i', blockedAt: _now.add(Duration(seconds: i))),
          now: _now.add(Duration(seconds: i)),
        );
      }
      final list = await log.load(now: _now.add(const Duration(minutes: 1)));
      expect(list, hasLength(BlockedLogStore.maxEntries));
      expect(list.first.id, 'n204');
      expect(list.last.id, 'n5');
    });

    test('prunes entries older than 7 days', () async {
      await log.add(
        entry('old', blockedAt: _now.subtract(const Duration(days: 8))),
        now: _now.subtract(const Duration(days: 8)),
      );
      await log.add(
        entry('fresh', blockedAt: _now.subtract(const Duration(days: 6))),
        now: _now.subtract(const Duration(days: 6)),
      );
      final list = await log.load(now: _now);
      expect(list.map((e) => e.id).toList(), ['fresh']);
    });

    test('replaces an older entry for the same item', () async {
      await log.add(entry('a', body: 'first'), now: _now);
      await log.add(entry('a', body: 'second'), now: _now);
      final list = await log.load(now: _now);
      expect(list, hasLength(1));
      expect(list.single.body, 'second');
    });

    test('ignores corrupt JSON and bad entries', () async {
      final file = File('${dir.path}/${BlockedLogStore.fileName}');
      file.writeAsStringSync('{not json');
      expect(await log.load(now: _now), isEmpty);
      file.writeAsStringSync('{"a":1}');
      expect(await log.load(now: _now), isEmpty);
      file.writeAsStringSync(
        jsonEncode([
          'junk',
          {'id': 'x'},
          {...entry('future').toJson(), 'reason': 'excluded_app'},
          entry('good').toJson(),
        ]),
      );
      final list = await log.load(now: _now);
      expect(list.map((e) => e.id).toList(), ['good']);
      // A write after corrupt data starts a clean list.
      file.writeAsStringSync('oops');
      await log.add(entry('n'), now: _now);
      expect(await log.load(now: _now), hasLength(1));
    });

    test('a transient read error does not drop the log', () async {
      await log.add(entry('a'), now: _now);
      await log.add(entry('b'), now: _now);
      final file = File('${dir.path}/${BlockedLogStore.fileName}');
      Process.runSync('chmod', ['000', file.path]);
      addTearDown(() => Process.runSync('chmod', ['644', file.path]));

      await expectLater(log.add(entry('c'), now: _now), throwsA(anything));
      await expectLater(log.load(now: _now), throwsA(anything));

      Process.runSync('chmod', ['644', file.path]);
      final list = await log.load(now: _now);
      expect(list.map((e) => e.id).toSet(), {'a', 'b'});
    });

    test('writes atomically and leaves no temporary file', () async {
      await log.add(entry('a'), now: _now);
      final names = dir.listSync().map((f) => f.uri.pathSegments.last);
      expect(names, [BlockedLogStore.fileName]);
    });

    test('truncates long text fields', () {
      final e = BlockedEntry.fromNotification(
        AppNotification(
          id: '1',
          packageName: 'com.shop',
          appName: 'a' * 500,
          title: 't' * 500,
          body: 'x' * 500,
          timestamp: _now,
          key: 'k' * 500,
          channelName: 'c' * 500,
        ),
        reason: BlockedReason.rule,
        blockedAt: _now,
        ruleName: 'r' * 500,
      );
      expect(e.body.length, BlockedEntry.maxBodyLength);
      for (final v in [e.appName, e.title, e.key, e.channelName, e.ruleName]) {
        expect(v!.length, BlockedEntry.maxFieldLength);
      }
    });

    test('removeWhere and clear', () async {
      await log.add(entry('a'), now: _now);
      await log.add(entry('b', pkg: 'com.other'), now: _now);
      expect(
        await log.removeWhere((e) => e.packageName == 'com.other', now: _now),
        1,
      );
      expect((await log.load(now: _now)).single.id, 'a');
      await log.clear();
      expect(await log.load(now: _now), isEmpty);
    });
  });

  group('logging', () {
    test('a notification hidden by an ignore rule is logged', () async {
      final provider = newProvider();
      await addIgnoreRule(provider);
      await provider.debugIngest(note('1'));
      await provider.debugIngest(note('2', body: 'your order shipped'));
      final list = await log.load();
      expect(list, hasLength(1));
      expect(list.single.reason, BlockedReason.rule);
      expect(list.single.ruleName, 'No promos');
      expect(list.single.ruleId, provider.rules.single.id);
      expect(provider.notifications.map((n) => n.id).toList(), ['2']);
    });

    test('snooze and important rules are not logged', () async {
      final provider = newProvider();
      for (final action in ['snooze', 'important']) {
        await provider.addRule(
          Rule.tryParse({
            'name': action,
            'action': action,
            if (action == 'snooze') 'snoozeMinutes': 30,
            'anyWords': ['sale'],
          })!,
        );
      }
      await provider.debugIngest(note('1'));
      expect(await log.load(), isEmpty);
    });

    test('an update of the same notification takes one place', () async {
      final provider = newProvider();
      await addIgnoreRule(provider);
      await provider.debugIngest(note('1', body: 'sale 10 percent'));
      await provider.debugIngest(note('1', body: 'sale 20 percent'));
      final list = await log.load();
      expect(list, hasLength(1));
      expect(list.single.body, 'sale 20 percent');
    });

    for (final sync in [true, false]) {
      test('a failed log write does not stop capture (sync: $sync)', () async {
        final failing = _FailingLog(sync: sync);
        final store = _Store();
        final provider = newProvider(store: store, blockedLog: failing);
        await addIgnoreRule(provider);
        await provider.debugIngest(note('1'));
        await provider.debugIngest(note('2', body: 'your order shipped'));
        expect(failing.calls, 1);
        expect(store.saved, ['2']);
        expect(provider.notifications.map((n) => n.id).toList(), ['2']);
      });
    }
  });

  group('actions', () {
    test('restore saves the notification and removes the log entry', () async {
      final store = _Store();
      final provider = newProvider(store: store);
      await addIgnoreRule(provider);
      await provider.debugIngest(note('1'));
      final blocked = (await log.load()).single;

      expect(await provider.restoreBlocked(blocked), RestoreResult.restored);

      // The rule that hid it does not hide it again.
      expect(provider.notifications.map((n) => n.id).toList(), ['1']);
      expect(store.saved, ['1']);
      expect(await log.load(), isEmpty);
    });

    test('restore does not overwrite a newer notification', () async {
      final store = _Store();
      final provider = newProvider(store: store);
      await provider.debugIngest(note('1', body: 'newer text'));
      final old = entry('1', ruleId: 'r1');
      await log.add(old);

      expect(await provider.restoreBlocked(old), RestoreResult.newerExists);

      expect(provider.notifications.single.body, 'newer text');
      expect(store.saved, ['1']);
      expect(await log.load(), hasLength(1));
    });

    test('turn off rule disables it and removes its entries', () async {
      final provider = newProvider();
      await addIgnoreRule(provider);
      await provider.debugIngest(note('1'));
      await provider.debugIngest(note('2'));
      await log.add(entry('3', ruleId: 'other-rule'));
      final first = (await log.load()).firstWhere(
        (e) => e.ruleId == provider.rules.single.id,
      );

      final r = await provider.turnOffRuleFor(first);

      expect(r.ruleFound, isTrue);
      expect(r.wasEnabled, isTrue);
      expect(r.othersStillMatch, isFalse);
      expect(r.removed, 2);
      // The rule is kept, so this can be undone in Rules.
      expect(provider.rules.single.enabled, isFalse);
      expect((await log.load()).map((e) => e.id).toList(), ['3']);
      await provider.debugIngest(note('4'));
      expect(provider.notifications.map((n) => n.id), contains('4'));
    });

    test('turn off rule reports another rule that still matches', () async {
      final provider = newProvider();
      await addIgnoreRule(provider);
      await provider.addRule(
        Rule.tryParse({
          'name': 'Also sale',
          'action': 'ignore',
          'anyWords': ['sale'],
        })!,
      );
      final first = provider.rules.last;
      await log.add(entry('1', ruleId: first.id, body: 'big sale today'));
      final r = await provider.turnOffRuleFor((await log.load()).single);
      expect(r.othersStillMatch, isTrue);
    });

    test('turn off rule says when the rule is gone', () async {
      final provider = newProvider();
      await log.add(entry('1', ruleId: 'deleted'));
      final r = await provider.turnOffRuleFor((await log.load()).single);
      expect(r.ruleFound, isFalse);
      expect(r.removed, 1);
      expect(await log.load(), isEmpty);
    });
  });

  group('BlockedLogScreen', () {
    Future<NotificationProvider> pump(
      WidgetTester tester,
      List<BlockedEntry> entries,
    ) async {
      final provider = newProvider();
      for (final e in entries) {
        await tester.runAsync(() => log.add(e));
      }
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: const MaterialApp(home: BlockedLogScreen()),
        ),
      );
      await settle(tester);
      return provider;
    }

    testWidgets('shows the empty state', (tester) async {
      await pump(tester, []);
      expect(find.text('Nothing blocked'), findsOneWidget);
      expect(find.textContaining('handled by Android'), findsOneWidget);
    });

    testWidgets('lists entries with reason chips', (tester) async {
      await pump(tester, [entry('1'), entry('2', pkg: 'com.x')]);
      expect(find.text('title 1'), findsOneWidget);
      expect(find.text('Rule: No promos'), findsNWidgets(2));
      expect(find.text('Restore'), findsNWidgets(2));
      expect(find.text('Turn off rule'), findsNWidgets(2));
    });

    testWidgets('restore removes the entry', (tester) async {
      final provider = await pump(tester, [entry('1')]);
      await tester.tap(find.text('Restore'));
      await settle(tester);
      expect(find.text('Nothing blocked'), findsOneWidget);
      expect(await tester.runAsync(log.load), isEmpty);
      expect(provider.notifications.single.id, '1');
    });

    testWidgets('turn off rule removes the entries and says so', (
      tester,
    ) async {
      final provider = newProvider();
      await tester.runAsync(() => addIgnoreRule(provider));
      await tester.runAsync(() => provider.debugIngest(note('1')));
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: const MaterialApp(home: BlockedLogScreen()),
        ),
      );
      await settle(tester);
      await tester.tap(find.text('Turn off rule'));
      await settle(tester);
      expect(find.text('Nothing blocked'), findsOneWidget);
      expect(find.textContaining('Rule turned off'), findsOneWidget);
      expect(provider.rules.single.enabled, isFalse);
    });

    Future<PrivacyController> privacy({required bool hide}) async {
      SharedPreferences.setMockInitialValues({
        PrivacyController.hideTextKey: hide,
      });
      final c = PrivacyController(
        authenticator: _NoAuth(),
        setSecureWindow: (_) async {},
      );
      await c.load();
      return c;
    }

    Future<void> pumpWithPrivacy(
      WidgetTester tester,
      PrivacyController c,
    ) async {
      final provider = newProvider();
      await tester.runAsync(() => log.add(entry('1', body: 'code 123456')));
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: MaterialApp(
            builder: (context, app) => PrivacyScope(controller: c, child: app!),
            home: const BlockedLogScreen(),
          ),
        ),
      );
      await settle(tester);
    }

    testWidgets('hidden message text is masked, tap reveals one', (
      tester,
    ) async {
      final c = await tester.runAsync(() => privacy(hide: true));
      await pumpWithPrivacy(tester, c!);
      expect(find.text('code 123456'), findsNothing);
      expect(find.text(kHiddenBodyPlaceholder), findsOneWidget);
      await tester.tap(find.text(kHiddenBodyPlaceholder));
      await tester.pump();
      expect(find.text('code 123456'), findsOneWidget);
    });

    testWidgets('message text shows when hiding is off', (tester) async {
      final c = await tester.runAsync(() => privacy(hide: false));
      await pumpWithPrivacy(tester, c!);
      expect(find.text('code 123456'), findsOneWidget);
      expect(find.text(kHiddenBodyPlaceholder), findsNothing);
    });

    testWidgets('shows an error when the log cannot be read', (tester) async {
      final provider = newProvider();
      await tester.runAsync(() => log.add(entry('1')));
      final file = File('${dir.path}/${BlockedLogStore.fileName}');
      Process.runSync('chmod', ['000', file.path]);
      addTearDown(() => Process.runSync('chmod', ['644', file.path]));
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: const MaterialApp(home: BlockedLogScreen()),
        ),
      );
      await settle(tester);
      expect(find.text('Could not load the log'), findsOneWidget);
    });

    testWidgets('a failed clear shows a message', (tester) async {
      final failing = _ClearFails(dir);
      final provider = newProvider(blockedLog: failing);
      await tester.runAsync(() => failing.add(entry('1')));
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: const MaterialApp(home: BlockedLogScreen()),
        ),
      );
      await settle(tester);
      await tester.tap(find.byTooltip('Clear log'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.widgetWithText(FilledButton, 'Clear log'));
      await settle(tester);
      expect(find.text('Something went wrong. Try again.'), findsOneWidget);
      expect(find.text('title 1'), findsOneWidget);
    });

    testWidgets('clear log asks first', (tester) async {
      await pump(tester, [entry('1')]);
      await tester.tap(find.byTooltip('Clear log'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('title 1'), findsOneWidget);

      await tester.tap(find.byTooltip('Clear log'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.widgetWithText(FilledButton, 'Clear log'));
      await settle(tester);
      expect(find.text('Nothing blocked'), findsOneWidget);
      expect(await tester.runAsync(log.load), isEmpty);
    });
  });
}

/// Lets real file I/O finish, then draws the frames after it. File work takes
/// several real event-loop turns, so this alternates a few times.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

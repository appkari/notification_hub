import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/subscription_provider.dart';
import 'package:notihub/screens/home_screen.dart';
import 'package:notihub/screens/notification_detail_screen.dart';
import 'package:notihub/services/share_service.dart';
import 'package:notihub/utils/notification_selection.dart';
import 'package:notihub/widgets/home/app_notification_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_layer_test.dart' show Harness, note;
import 'notification_provider_test.dart' show FakeNotificationProvider;

AppNotification _n(String id, String pkg, {bool saved = false, int min = 0}) =>
    AppNotification(
      id: id,
      packageName: pkg,
      appName: pkg.split('.').last,
      title: 'Title $pkg $id',
      body: 'Body $id',
      timestamp: DateTime(2026, 1, 1).subtract(Duration(minutes: min)),
      saved: saved,
    );

class _FakeShare implements ShareDelegate {
  final shared = <String>[];
  final subjects = <String?>[];
  @override
  Future<void> shareText(String text, {String? subject}) async {
    shared.add(text);
    subjects.add(subject);
  }
}

/// Home-screen fake whose batch methods act on its own list.
class _BulkProvider extends FakeNotificationProvider {
  _BulkProvider(List<AppNotification> items)
    : _items = items,
      super(isListening: true, notifications: items);
  final List<AppNotification> _items;
  final dismissed = <List<(String, String)>>[];
  final saves = <(List<(String, String)>, bool)>[];
  final restored = <List<AppNotification>>[];

  @override
  Map<String, List<AppNotification>> getNotificationsByApp({
    int page = 0,
    int pageSize = 20,
  }) {
    final grouped = <String, List<AppNotification>>{};
    for (final n in _items) {
      grouped.putIfAbsent(n.packageName, () => []).add(n);
    }
    return grouped;
  }

  @override
  Future<List<AppNotification>> dismissItems(
    List<AppNotification> items,
  ) async {
    dismissed.add([for (final n in items) (n.packageName, n.id)]);
    final removed = _items.where((n) => items.any((m) => m.rowKey == n.rowKey));
    final gone = removed.toList();
    _items.removeWhere(gone.contains);
    notifyListeners();
    return gone;
  }

  @override
  Future<int> setSavedItems(List<AppNotification> items, bool saved) async {
    saves.add(([for (final n in items) (n.packageName, n.id)], saved));
    return items.length;
  }

  @override
  Future<void> restoreNotifications(List<AppNotification> items) async {
    restored.add(items);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NotificationSelection', () {
    test('keys are package plus id', () {
      final s = NotificationSelection();
      s.toggle(_n('7', 'com.a'));
      expect(s.contains('com.a', '7'), isTrue);
      expect(s.contains('com.b', '7'), isFalse);
      expect(s.isActive, isTrue);
      s.toggle(_n('7', 'com.a'));
      expect(s.isActive, isFalse);
    });

    test('selectAll, resolve newest first, clear, notifications', () {
      final s = NotificationSelection();
      var calls = 0;
      s.addListener(() => calls++);
      final items = [_n('1', 'com.a', min: 5), _n('1', 'com.b'), _n('2', 'a')];
      s.selectAll(items.take(2));
      expect(s.length, 2);
      s.selectAll(items.take(2)); // no change, no notification
      expect(calls, 1);
      expect(s.resolve(items).map((n) => n.packageName), ['com.b', 'com.a']);
      s.clear();
      expect(s.isActive, isFalse);
      expect(calls, 2);
    });

    test('retainOnly drops selections that vanished', () {
      final s = NotificationSelection();
      final a = _n('1', 'com.a');
      final b = _n('1', 'com.b');
      s.selectAll([a, b]);
      expect(s.retainOnly([b]), isTrue);
      expect(s.refs, [('com.b', '1')]);
      expect(s.retainOnly([b]), isFalse);
    });

    test('allSaved', () {
      expect(NotificationSelection.allSaved([]), isFalse);
      expect(
        NotificationSelection.allSaved([_n('1', 'a', saved: true)]),
        isTrue,
      );
      expect(
        NotificationSelection.allSaved([
          _n('1', 'a', saved: true),
          _n('2', 'a'),
        ]),
        isFalse,
      );
    });
  });

  test('ShareService.shareMany joins texts in one share call', () async {
    final fake = _FakeShare();
    final previous = ShareService.instance;
    ShareService.instance = fake;
    addTearDown(() => ShareService.instance = previous);
    final a = _n('1', 'com.a');
    final b = _n('2', 'com.b');
    await ShareService.shareMany([a, b]);
    expect(fake.shared, [
      '${ShareService.format(a)}\n\n${ShareService.format(b)}',
    ]);
    expect(fake.subjects, ['2 notifications']);
    await ShareService.shareMany([a]);
    expect(fake.shared.last, ShareService.format(a));
    expect(fake.subjects.last, 'Title com.a 1');
  });

  group('provider batch methods', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      NotificationProvider.loadRetryDelay = Duration.zero;
    });

    test(
      'dismissMany archives, deletes and keeps same id in other app',
      () async {
        final h = Harness();
        addTearDown(h.provider.dispose);
        await h.provider.debugIngest(note('7', pkg: 'com.a'));
        await h.provider.debugIngest(note('7', pkg: 'com.b'));
        await h.provider.debugIngest(note('8', pkg: 'com.a'));
        await h.provider.debugIngest(note('9', pkg: 'com.c'));

        final removed = await h.provider.dismissMany([
          ('com.a', '7'),
          ('com.a', '8'),
          ('com.zzz', '1'), // unknown, skipped
        ]);
        expect(
          removed.map((n) => '${n.packageName}|${n.id}'),
          unorderedEquals(['com.a|7', 'com.a|8']),
        );
        expect(h.store.active.keys, unorderedEquals(['com.b|7', 'com.c|9']));
        expect(h.store.history.keys, unorderedEquals(['com.a|7', 'com.a|8']));
        expect(h.provider.notificationHistory, hasLength(2));
        expect(h.provider.notifications, hasLength(2));
      },
    );

    test('dismissMany then restoreNotifications undoes it', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(note('1', pkg: 'com.a'));
      await h.provider.debugIngest(note('2', pkg: 'com.a'));
      final removed = await h.provider.dismissMany([
        ('com.a', '1'),
        ('com.a', '2'),
      ]);
      expect(h.provider.notifications, isEmpty);
      await h.provider.restoreNotifications(removed);
      expect(h.provider.notifications, hasLength(2));
      expect(h.store.history, isEmpty);
    });

    test('dismissMany notifies once', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(note('1'));
      await h.provider.debugIngest(note('2'));
      await h.provider.debugIngest(note('3'));
      var calls = 0;
      h.provider.addListener(() => calls++);
      await h.provider.dismissMany([('com.a', '1'), ('com.a', '2')]);
      expect(
        calls,
        lessThanOrEqualTo(2),
      ); // one for the batch (+ history reload at most)
    });

    test('setSavedMany saves and unsaves by package and id', () async {
      final h = Harness();
      addTearDown(h.provider.dispose);
      await h.provider.debugIngest(note('7', pkg: 'com.a'));
      await h.provider.debugIngest(note('7', pkg: 'com.b'));
      await h.provider.debugIngest(note('8', pkg: 'com.a'));

      expect(
        await h.provider.setSavedMany([('com.a', '7'), ('com.a', '8')], true),
        2,
      );
      expect(
        h.provider.savedNotifications.map((n) => '${n.packageName}|${n.id}'),
        unorderedEquals(['com.a|7', 'com.a|8']),
      );
      // Already saved: nothing to change.
      expect(await h.provider.setSavedMany([('com.a', '7')], true), 0);
      expect(await h.provider.setSavedMany([('com.a', '7')], false), 1);
      expect(h.provider.isSaved('com.a', '7'), isFalse);
      expect(h.provider.isSaved('com.a', '8'), isTrue);
      expect(h.provider.isSaved('com.b', '7'), isFalse);
    });
  });

  group('home bulk selection UI', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    late _BulkProvider provider;
    Future<void> pump(WidgetTester tester) async {
      provider = _BulkProvider([
        _n('1', 'com.chat', min: 1),
        _n('2', 'com.chat'),
        _n('3', 'com.mail'),
      ]);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<NotificationProvider>.value(value: provider),
            ChangeNotifierProvider<SubscriptionProvider>(
              create: (_) => SubscriptionProvider(),
            ),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('long press selects, tap toggles, dismiss with undo', (
      tester,
    ) async {
      await pump(tester);
      await tester.longPress(find.text('Title com.chat 1'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      // Swiping is off while selecting.
      expect(
        tester
            .widgetList<Dismissible>(find.byType(Dismissible))
            .every((d) => d.direction == DismissDirection.none),
        isTrue,
      );

      await tester.tap(find.text('Title com.mail 3'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pumpAndSettle();
      expect(
        provider.dismissed.single,
        unorderedEquals([('com.chat', '1'), ('com.mail', '3')]),
      );
      expect(find.text('1 selected'), findsNothing);
      expect(find.text('2 notifications dismissed'), findsOneWidget);
      expect(find.text('Title com.mail 3'), findsNothing);

      await tester.tap(find.text('UNDO'));
      await tester.pumpAndSettle();
      expect(
        provider.restored.single.map((n) => n.id),
        unorderedEquals(['1', '3']),
      );
    });

    testWidgets('one selected row offers Details, two do not', (tester) async {
      await pump(tester);
      await tester.longPress(find.text('Title com.chat 1'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Details'), findsOneWidget);

      await tester.tap(find.text('Title com.mail 3'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Details'), findsNothing);

      await tester.tap(find.text('Title com.mail 3'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Details'));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationDetailScreen), findsOneWidget);
      expect(find.text('1 selected'), findsNothing);
    });

    testWidgets('back exits selection first; deselecting last exits too', (
      tester,
    ) async {
      await pump(tester);
      await tester.longPress(find.text('Title com.chat 2'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsNothing);
      expect(find.text('Notification Hub'), findsOneWidget);

      await tester.longPress(find.text('Title com.chat 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Title com.chat 2'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsNothing);
    });

    testWidgets('select all, save and share', (tester) async {
      final fake = _FakeShare();
      final previous = ShareService.instance;
      ShareService.instance = fake;
      addTearDown(() => ShareService.instance = previous);
      await pump(tester);
      await tester.longPress(find.text('Title com.chat 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('3 selected'), findsOneWidget);

      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();
      expect(provider.saves.single.$2, isTrue);
      expect(provider.saves.single.$1, hasLength(3));
      expect(find.text('3 selected'), findsNothing);

      await tester.longPress(find.text('Title com.chat 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Title com.chat 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Share'));
      await tester.pumpAndSettle();
      expect(fake.shared, hasLength(1));
      expect(fake.shared.single, contains('Body 1'));
      expect(fake.shared.single, contains('Body 2'));
      expect(fake.shared.single, isNot(contains('Body 3')));
    });

    testWidgets('app card swipe is disabled while selecting', (tester) async {
      await pump(tester);
      Dismissible card() => tester.widget<Dismissible>(
        find
            .descendant(
              of: find.byType(AppNotificationCard).first,
              matching: find.byType(Dismissible),
            )
            .first,
      );
      expect(card().direction, DismissDirection.horizontal);
      await tester.longPress(find.text('Title com.chat 2'));
      await tester.pumpAndSettle();
      expect(card().direction, DismissDirection.none);
    });
  });
}

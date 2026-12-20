import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/subscription_provider.dart';
import 'package:notihub/screens/home_screen.dart';
import 'package:notihub/utils/notification_search.dart';
import 'package:notihub/widgets/home/app_notification_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_provider_test.dart' show FakeNotificationProvider;

AppNotification _n(
  String id,
  String pkg,
  String app,
  String title,
  String body, {
  int minutesAgo = 0,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: app,
  title: title,
  body: body,
  timestamp: DateTime(2026, 1, 1).subtract(Duration(minutes: minutesAgo)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final all = <String, List<AppNotification>>{
    'com.chat': [
      _n('1', 'com.chat', 'Chat', 'Alice', 'Lunch at noon?'),
      _n('2', 'com.chat', 'Chat', 'Bob', 'Pizza tonight', minutesAgo: 1),
    ],
    'com.mail': [_n('3', 'com.mail', 'Mail', 'Invoice', 'Pay by Friday')],
  };

  group('filterGroupedNotifications', () {
    test('empty or blank query returns everything', () {
      expect(filterGroupedNotifications(all, ''), same(all));
      expect(filterGroupedNotifications(all, '   '), same(all));
    });

    test('matches title, body and app name case-insensitively', () {
      expect(filterGroupedNotifications(all, 'ALICE').keys, ['com.chat']);
      expect(filterGroupedNotifications(all, 'friday').keys, ['com.mail']);
      expect(filterGroupedNotifications(all, 'mail').keys, ['com.mail']);
    });

    test('trims and requires all words', () {
      expect(filterGroupedNotifications(all, '  pizza   tonight ').keys, [
        'com.chat',
      ]);
      expect(filterGroupedNotifications(all, 'pizza friday'), isEmpty);
    });

    test('drops non-matching notifications within a group', () {
      final r = filterGroupedNotifications(all, 'bob');
      expect(r['com.chat']!.map((n) => n.id), ['2']);
    });

    test('no match gives empty map', () {
      expect(filterGroupedNotifications(all, 'zzz'), isEmpty);
    });
  });

  group('home search UI', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Widget app() => MultiProvider(
      providers: [
        ChangeNotifierProvider<NotificationProvider>.value(
          value: FakeNotificationProvider(
            isListening: true,
            notifications: all.values.expand((e) => e).toList(),
          ),
        ),
        ChangeNotifierProvider<SubscriptionProvider>(
          create: (_) => SubscriptionProvider(),
        ),
      ],
      child: const MaterialApp(home: HomeScreen()),
    );

    testWidgets('filters, shows empty state and clears', (tester) async {
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('Lunch at noon?'), findsOneWidget);
      expect(find.text('Invoice'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'invoice');
      await tester.pumpAndSettle();
      expect(find.text('Invoice'), findsOneWidget);
      expect(find.text('Alice'), findsNothing);

      await tester.enterText(find.byType(TextField), 'nothinghere');
      await tester.pumpAndSettle();
      expect(find.text('No matches'), findsOneWidget);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('No matches'), findsNothing);
      expect(find.text('Invoice'), findsOneWidget);
    });

    testWidgets('app cards cannot be swiped away while a search is active', (
      tester,
    ) async {
      // Swiping a card clears the whole app, including notifications the
      // search is hiding, so the gesture is off while filtering.
      Dismissible cardSwipe() => tester.widget<Dismissible>(
        find
            .descendant(
              of: find.byType(AppNotificationCard).first,
              matching: find.byType(Dismissible),
            )
            .first,
      );

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(cardSwipe().direction, DismissDirection.horizontal);

      await tester.enterText(find.byType(TextField), 'invoice');
      await tester.pumpAndSettle();
      expect(cardSwipe().direction, DismissDirection.none);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(cardSwipe().direction, DismissDirection.horizontal);
    });
  });
}

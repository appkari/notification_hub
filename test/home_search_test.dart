import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/subscription_provider.dart';
import 'package:notihub/screens/home_screen.dart';
import 'package:notihub/services/privacy_lock_service.dart';
import 'package:notihub/widgets/privacy/privacy_lock_gate.dart'
    show PrivacyScope;
import 'package:notihub/utils/message_masking.dart' show revealKeyFor;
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

  group('search and hidden message text', () {
    final chat = all['com.chat']!.first; // Alice / Lunch at noon?

    test('does not match the body while it is masked', () {
      bool masked(AppNotification n) => true;
      expect(notificationMatches(chat, 'lunch'), isTrue);
      expect(notificationMatches(chat, 'lunch', bodyMasked: masked), isFalse);
      // A probe that mixes title and hidden body words fails too.
      expect(
        notificationMatches(chat, 'alice noon', bodyMasked: masked),
        isFalse,
      );
    });

    test('still matches title, app name and channel', () {
      bool masked(AppNotification n) => true;
      expect(notificationMatches(chat, 'alice', bodyMasked: masked), isTrue);
      expect(notificationMatches(chat, 'chat', bodyMasked: masked), isTrue);
    });

    test('matches the body again once it is revealed', () {
      final revealed = <String>{};
      bool isMasked(String k) => !revealed.contains(k);
      final masked = bodyMaskedWith(isMasked)!;
      expect(notificationMatches(chat, 'lunch', bodyMasked: masked), isFalse);
      revealed.add(revealKeyFor(chat.packageName, chat.id, chat.body));
      expect(notificationMatches(chat, 'lunch', bodyMasked: masked), isTrue);
      // The reveal belongs to this row only.
      final other = all['com.chat']![1];
      expect(notificationMatches(other, 'pizza', bodyMasked: masked), isFalse);
    });

    test('filterGroupedNotifications passes the check on', () {
      final r = filterGroupedNotifications(
        all,
        'pizza',
        bodyMasked: (_) => true,
      );
      expect(r, isEmpty);
    });

    testWidgets('home search cannot probe hidden text', (tester) async {
      SharedPreferences.setMockInitialValues({
        PrivacyController.hideTextKey: true,
      });
      final controller = PrivacyController(authenticator: _NoAuth());
      await controller.load();
      await tester.pumpWidget(
        MultiProvider(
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
          child: PrivacyScope(
            controller: controller,
            child: const MaterialApp(home: HomeScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'lunch');
      await tester.pumpAndSettle();
      expect(find.text('No matches'), findsOneWidget);
      // The title still finds it.
      await tester.enterText(find.byType(TextField), 'alice');
      await tester.pumpAndSettle();
      expect(find.text('No matches'), findsNothing);
      // Revealing the text makes it searchable.
      controller.reveal(revealKeyFor('com.chat', '1', 'Lunch at noon?'));
      await tester.enterText(find.byType(TextField), 'lunch');
      await tester.pumpAndSettle();
      expect(find.text('No matches'), findsNothing);
      controller.dispose();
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

class _NoAuth implements LockAuthenticator {
  @override
  Future<bool> isSupported() async => false;
  @override
  Future<bool> authenticate(String reason) async => false;
}

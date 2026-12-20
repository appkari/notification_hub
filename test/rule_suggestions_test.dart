import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/database/app_database.dart'
    show NotificationHistoryData;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/subscription_provider.dart';
import 'package:notihub/screens/rules_screen.dart';
import 'package:notihub/services/notification_service.dart';
import 'package:notihub/services/privacy_lock_service.dart';
import 'package:notihub/widgets/privacy/privacy_lock_gate.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/services/rule_engine.dart';
import 'package:notihub/services/rule_suggestions.dart';
import 'package:notihub/services/suggestion_store.dart';
import 'package:notihub/widgets/rule_suggestions_section.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final DateTime now = DateTime(2026, 3, 10, 12);

List<AppNotification> items(
  int count, {
  String pkg = 'in.swiggy.android',
  String app = 'Swiggy',
  String Function(int i)? title,
  String Function(int i)? body,
  String? channel,
  int daysAgo = 1,
  DateTime? base,
}) => [
  for (var i = 0; i < count; i++)
    AppNotification(
      id: '$pkg-$i-$daysAgo-$channel',
      packageName: pkg,
      appName: app,
      title: title?.call(i) ?? 'Offer $i today',
      body: body?.call(i) ?? 'Tap to open now',
      timestamp: (base ?? now).subtract(Duration(days: daysAgo, minutes: i)),
      channelName: channel,
    ),
];

StoredRule stored(Map<String, Object?> json, {bool enabled = true}) =>
    StoredRule(
      id: 'r',
      rule: Rule.tryParse({'name': 'r', ...json})!,
      enabled: enabled,
    );

List<RuleSuggestion> run(
  List<AppNotification> history, {
  List<StoredRule> rules = const [],
  Set<String> dismissed = const {},
  Set<String> excluded = const {},
  int limit = SuggestionEngine.maxSuggestions,
}) => SuggestionEngine.suggest(
  history: history,
  rules: rules,
  now: now,
  dismissedIds: dismissed,
  excludedPackages: excluded,
  limit: limit,
);

/// Words that differ per item so no single word dominates.
String varied(int i) => 'unique${String.fromCharCode(97 + i % 26)}${i}x$i';

class _Store implements NotificationStore {
  _Store([this.history = const []]);

  final List<AppNotification> history;

  @override
  Future<List<NotificationHistoryData>> getAllHistory() async => [
    for (final (i, n) in history.indexed)
      NotificationHistoryData(
        rowId: i + 1,
        id: n.id,
        packageName: n.packageName,
        appName: n.appName,
        title: n.title,
        body: n.body,
        timestamp: n.timestamp,
        isRemoved: false,
        hasContentIntent: false,
        channelName: n.channelName,
        saved: false,
      ),
  ];

  @override
  Future<void> deleteHistoryOlderThan(DateTime cutoff) async {}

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

class _FailingService implements NotificationService {
  @override
  Stream<Map<String, String>> get pendingEventSignals => const Stream.empty();

  @override
  Future<Set<String>> getExcludedApps() async => throw StateError('boom');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

NotificationProvider newProvider({
  List<AppNotification> history = const [],
  NotificationService? service,
  SuggestionStore? suggestionStore,
}) => NotificationProvider(
  autoInitialize: false,
  enableSummaryNotificationUpdates: false,
  store: _Store(history),
  notificationService: service,
  suggestionStore: suggestionStore,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('SuggestionEngine thresholds', () {
    test('14 items give nothing, 15 give a suggestion', () {
      expect(run(items(14)), isEmpty);
      expect(run(items(15)), hasLength(1));
    });

    test('items older than 7 days are ignored', () {
      expect(run(items(20, daysAgo: 8)), isEmpty);
      expect(run(items(10) + items(10, daysAgo: 9)), isEmpty);
    });

    test('future dated items are ignored', () {
      final future = [
        for (final n in items(20))
          AppNotification(
            id: n.id,
            packageName: n.packageName,
            appName: n.appName,
            title: n.title,
            body: n.body,
            timestamp: now.add(const Duration(days: 1)),
          ),
      ];
      expect(run(future), isEmpty);
    });
  });

  group('SuggestionEngine dominant word', () {
    test('suggests hiding the app plus the dominant word', () {
      final s = run(items(40)).single;
      expect(s.evidence, 40);
      expect(
        s.text,
        "You received 40 Swiggy notifications mentioning 'offer' this week. "
        'Hide them?',
      );
      expect(s.rule.action, RuleAction.ignore);
      expect(s.rule.packages, ['in.swiggy.android']);
      expect(s.rule.anyWords, ['offer']);
    });

    test('the text quotes only the dominant word, never a message body', () {
      final history = items(
        20,
        body: (i) => 'xylophone zebra ${1000 + i} password',
      );
      final s = run(history).single;
      expect(s.text, contains("'offer'"));
      expect(s.text, isNot(contains('xylophone')));
      expect(s.text, isNot(contains('password')));
      expect(s.rule.name, isNot(contains('xylophone')));
    });

    test('a very large history is capped and still gives a result', () {
      final s = run(items(SuggestionEngine.maxRows + 500)).single;
      expect(s.evidence, SuggestionEngine.maxRows);
    });

    test('Hindi words stay whole and are suggested', () {
      final s =
          run(
            items(20, title: (i) => 'बड़ी डिस्काउंट $i', body: (i) => ''),
          ).single;
      expect(s.rule.anyWords, ['डिस्काउंट']);
    });

    test('emoji and symbols are not words', () {
      final s = run(
        items(
          20,
          title: (i) => '\u{1F525}\u{1F525}\u{1F525} $i',
          body: (i) => '\u{1F525}',
        ),
      );
      expect(s, isEmpty);
    });

    test('tokens mixing letters and digits are skipped', () {
      final s =
          run(
            items(20, title: (i) => 'ab12cd34 $i', body: (i) => 'zzzz'),
          ).single;
      expect(s.rule.anyWords, ['zzzz']);
    });

    test('sensitive words are never suggested', () {
      for (final w in [
        'otp',
        'code',
        'pin',
        'password',
        'passcode',
        'cvv',
        'verification',
        'verify',
      ]) {
        final s = run(items(20, title: (i) => '$w $i', body: (i) => w));
        expect(s, isEmpty, reason: w);
      }
    });

    test('a code-heavy app gets no suggestion at all, not even a snooze', () {
      final history = items(40, title: (i) => 'otp $i', body: (i) => 'otp');
      expect(run(history), isEmpty);
      // A varied app with a few code messages is also kept out of snooze.
      final mixed = items(
        40,
        title: varied,
        body: (i) => i % 4 == 0 ? 'your code is $i' : varied(i + 100),
      );
      expect(run(mixed), isEmpty);
    });

    test('a varied app without code words still gets the snooze', () {
      expect(
        run(items(40, title: varied, body: (i) => varied(i + 100))),
        hasLength(1),
      );
    });

    test('denied words are dropped before counting, so a runner-up wins', () {
      final history = items(
        20,
        title: (i) => 'otp $i',
        body: (i) => i < 14 ? 'offer' : 'plain',
      );
      final s = run(history).single;
      expect(s.rule.anyWords, ['offer']);
    });

    test('a short app name is matched by exact package', () {
      final mi = items(20, pkg: 'com.mi.app', app: 'Mi');
      final other = items(20, pkg: 'com.other.mix', app: 'Xiaomi Mix');
      final s = run([...mi, ...other]);
      final forMi = s.firstWhere((x) => x.rule.packages.contains('com.mi.app'));
      expect(forMi.rule.appNames, isEmpty);
      expect(forMi.evidence, 20);
      expect(other.any((n) => forMi.rule.matches(n, now)), isFalse);
    });

    test('the masked rule name holds no message word', () {
      final s = run(items(20)).single;
      expect(s.rule.name, contains('offer'));
      expect(s.maskedText, isNot(contains('offer')));
      expect(s.maskedRule.name, 'Hide Swiggy repeats');
    });

    test('the rule matches the notifications it came from', () {
      final history = items(20);
      final s = run(history).single;
      expect(history.every((n) => s.rule.matches(n, now)), isTrue);
    });

    test('59 percent is too low, 60 percent is enough', () {
      List<AppNotification> mix(int withWord) => items(
        20,
        title: (i) => i < withWord ? 'cashback ${varied(i)}' : varied(i),
        body: (i) => 'x$i',
      );
      expect(run(mix(11)), isEmpty);
      expect(run(mix(12)).single.rule.anyWords, ['cashback']);
    });

    test('the app name, stop words, short words and digits are skipped', () {
      final history = items(
        20,
        title: (i) => 'Swiggy order your 1234 off ${varied(i)}',
        body: (i) => 'x$i',
      );
      expect(run(history), isEmpty);
    });

    test('ties pick the alphabetically first word', () {
      final history = items(
        20,
        title: (i) => 'sale offer ${varied(i)}',
        body: (i) => 'x$i',
      );
      expect(run(history).single.rule.anyWords, ['offer']);
    });

    test('a channel with a dominant word gets a channel rule', () {
      final history = [
        ...items(
          20,
          channel: 'Promotions',
          title: (i) => 'discount ${varied(i)}',
          body: (i) => 'x$i',
        ),
        ...items(
          40,
          channel: 'Orders',
          title: (i) => 'status ${varied(i + 100)}',
          body: (i) => 'x$i',
          daysAgo: 2,
        ),
      ];
      final s = run(history);
      final channel = s.firstWhere((e) => e.rule.channels.isNotEmpty);
      expect(channel.rule.channels, ['promotions']);
      expect(channel.rule.anyWords, ['discount']);
      expect(channel.text, contains('"Promotions"'));
    });

    test('a channel word already suggested for the app is not repeated', () {
      final s = run(items(20, channel: 'Promotions'));
      expect(s, hasLength(1));
      expect(s.single.rule.channels, isEmpty);
    });
  });

  group('SuggestionEngine snooze fallback', () {
    List<AppNotification> noisy(int n) =>
        items(n, title: varied, body: (i) => 'y$i');

    test('29 items with no word give nothing', () {
      expect(run(noisy(29)), isEmpty);
    });

    test('30 items with no word give a 60 minute snooze for the app', () {
      final s = run(noisy(30)).single;
      expect(s.rule.action, RuleAction.snooze);
      expect(s.rule.snoozeMinutes, 60);
      expect(s.rule.packages, ['in.swiggy.android']);
      expect(s.evidence, 30);
      expect(s.text, contains('Snooze them for 1 hour'));
    });

    test('a dominant word wins over snooze', () {
      expect(run(items(40)).single.rule.action, RuleAction.ignore);
    });
  });

  group('SuggestionEngine existing rules and exclusions', () {
    test('a rule that already hides the notifications covers it', () {
      final rules = [
        stored({
          'action': 'ignore',
          'appNames': ['swiggy'],
        }),
      ];
      expect(run(items(20), rules: rules), isEmpty);
    });

    test('a disabled rule does not cover it', () {
      final rules = [
        stored({
          'action': 'ignore',
          'appNames': ['swiggy'],
        }, enabled: false),
      ];
      expect(run(items(20), rules: rules), hasLength(1));
    });

    test('an unrelated rule does not cover it', () {
      final rules = [
        stored({
          'action': 'ignore',
          'appNames': ['zomato'],
        }),
      ];
      expect(run(items(20), rules: rules), hasLength(1));
    });

    test('an existing snooze of an hour covers the snooze suggestion', () {
      final noisy = items(30, title: varied, body: (i) => 'y$i');
      final rules = [
        stored({
          'action': 'snooze',
          'snoozeMinutes': 120,
          'appNames': ['swiggy'],
        }),
      ];
      expect(run(noisy, rules: rules), isEmpty);
      final short = [
        stored({
          'action': 'snooze',
          'snoozeMinutes': 10,
          'appNames': ['swiggy'],
        }),
      ];
      expect(run(noisy, rules: short), hasLength(1));
    });

    test('an excluded app is skipped', () {
      expect(run(items(40), excluded: {'in.swiggy.android'}), isEmpty);
    });
  });

  group('SuggestionEngine dismissal, ranking and cap', () {
    test('ids are stable and depend on the cause', () {
      final a = run(items(20)).single.id;
      expect(run(items(25)).single.id, a);
      expect(
        run(items(20, title: (i) => 'discount ${varied(i)}')).single.id,
        isNot(a),
      );
      expect(a, matches(RegExp(r'^[0-9a-f]{8}$')));
    });

    test('a dismissed suggestion is not returned', () {
      final id = run(items(20)).single.id;
      expect(run(items(20), dismissed: {id}), isEmpty);
    });

    test('ranks by evidence and shows at most 3', () {
      final history = [
        ...items(16, pkg: 'a.one', app: 'One'),
        ...items(40, pkg: 'b.two', app: 'Two'),
        ...items(22, pkg: 'c.three', app: 'Three'),
        ...items(18, pkg: 'd.four', app: 'Four'),
      ];
      final s = run(history);
      expect(s.map((e) => e.evidence), [40, 22, 18]);
      expect(run(history, limit: 10), hasLength(4));
      expect(run(history, limit: 0), isEmpty);
    });

    test('input order does not change the result', () {
      final history = [
        ...items(16, pkg: 'a.one', app: 'One'),
        ...items(16, pkg: 'b.two', app: 'Two'),
      ];
      expect(
        run(history).map((e) => e.id),
        run(history.reversed.toList()).map((e) => e.id),
      );
    });
  });

  group('SuggestionStore', () {
    test('keeps a dismissal for 30 days', () async {
      final store = SuggestionStore();
      await store.dismiss('abc', now);
      expect(await store.activeDismissed(now), {'abc'});
      expect(await store.activeDismissed(now.add(const Duration(days: 29))), {
        'abc',
      });
      expect(
        await store.activeDismissed(now.add(const Duration(days: 31))),
        isEmpty,
      );
    });

    test('ignores unreadable stored data', () async {
      SharedPreferences.setMockInitialValues({
        'dismissed_rule_suggestions_v1': 'not json',
      });
      expect(await SuggestionStore().activeDismissed(now), isEmpty);
    });
  });

  group('NotificationProvider.loadSuggestions', () {
    test('failure returns an empty list and keeps the rules', () async {
      final p = newProvider(service: _FailingService());
      addTearDown(p.dispose);
      await p.addRule(
        Rule.tryParse({
          'name': 'keep',
          'action': 'ignore',
          'appNames': ['x'],
        })!,
      );
      expect(await p.loadSuggestions(), isEmpty);
      expect(p.rules, hasLength(1));
    });

    test('works from loaded history and honours Not now', () async {
      final p = newProvider(history: items(20, daysAgo: 0));
      addTearDown(p.dispose);
      await p.loadHistory();
      final first = await p.loadSuggestions(now: now);
      expect(first, hasLength(1));
      await p.dismissSuggestion(first.single.id, now: now);
      expect(await p.loadSuggestions(now: now), isEmpty);
      expect(
        await p.loadSuggestions(now: now.add(const Duration(days: 31))),
        isEmpty,
        reason: 'older than the 7 day window by then',
      );
    });
  });

  group('RuleSuggestionsSection', () {
    Future<NotificationProvider> pump(
      WidgetTester tester, {
      bool requirePremium = false,
      int rulesFirst = 0,
      PrivacyController? privacy,
      double textScale = 1,
    }) async {
      final p = newProvider(
        history: items(20, daysAgo: 0, base: DateTime.now()),
      );
      addTearDown(p.dispose);
      await p.loadHistory();
      for (var i = 0; i < rulesFirst; i++) {
        await p.addRule(
          Rule.tryParse({
            'name': 'r$i',
            'action': 'ignore',
            'appNames': ['app$i'],
          })!,
        );
      }
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<NotificationProvider>.value(value: p),
            ChangeNotifierProvider<SubscriptionProvider>(
              create: (_) => SubscriptionProvider(),
            ),
          ],
          child: MaterialApp(
            builder:
                (context, app) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(textScale)),
                  child:
                      privacy == null
                          ? app!
                          : PrivacyScope(controller: privacy, child: app!),
                ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: RuleSuggestionsSection(requirePremium: requirePremium),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return p;
    }

    testWidgets('shows a card and Add rule saves the rule', (tester) async {
      final p = await pump(tester);
      expect(find.text('Suggestions'), findsOneWidget);
      expect(find.textContaining("mentioning 'offer'"), findsOneWidget);
      await tester.tap(find.text('Add rule'));
      await tester.pumpAndSettle();
      expect(p.rules, hasLength(1));
      expect(p.rules.single.rule.anyWords, ['offer']);
      expect(find.text('Suggestions'), findsNothing);
    });

    testWidgets('Not now hides the card and keeps it hidden', (tester) async {
      final p = await pump(tester);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Suggestions'), findsNothing);
      expect(p.rules, isEmpty);
      expect(await p.loadSuggestions(), isEmpty);
    });

    testWidgets('shows the limit message when 50 rules exist', (tester) async {
      final p = await pump(tester, rulesFirst: 50);
      await tester.tap(find.text('Add rule'));
      await tester.pumpAndSettle();
      expect(find.text('Rule limit reached. Delete a rule first.'), findsOne);
      expect(p.rules, hasLength(50));
    });

    testWidgets('double tap on Add rule saves one rule', (tester) async {
      final p = await pump(tester);
      final button = find.text('Add rule');
      await tester.tap(button);
      await tester.tap(button, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(p.rules, hasLength(1));
    });

    testWidgets('an equal existing rule is not added twice', (tester) async {
      final p = await pump(tester);
      final s = (await p.loadSuggestions()).single;
      await p.addRule(s.rule);
      await tester.tap(find.text('Add rule'));
      await tester.pumpAndSettle();
      expect(p.rules, hasLength(1));
    });

    Future<PrivacyController> hiding() async {
      SharedPreferences.setMockInitialValues({
        PrivacyController.hideTextKey: true,
      });
      final c = PrivacyController(
        authenticator: _NoAuth(),
        setSecureWindow: (_) async {},
      );
      await c.load();
      return c;
    }

    testWidgets('hide message text hides the word and names the rule plainly', (
      tester,
    ) async {
      final c = await hiding();
      final p = await pump(tester, privacy: c);
      expect(find.textContaining('offer'), findsNothing);
      expect(find.textContaining('look alike'), findsOneWidget);
      await tester.tap(find.text('Add rule'));
      await tester.pumpAndSettle();
      expect(p.rules.single.rule.name, isNot(contains('offer')));
      expect(p.rules.single.rule.anyWords, ['offer']);
    });

    testWidgets('Show word reveals the word on that card', (tester) async {
      final c = await hiding();
      await pump(tester, privacy: c);
      await tester.tap(find.text('Show word'));
      await tester.pumpAndSettle();
      expect(find.textContaining("'offer'"), findsOneWidget);
    });

    testWidgets('card fits 360dp wide at 2x font scale', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pump(tester, textScale: 2);
      expect(find.text('Add rule'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Rules screen shows the suggestions card', (tester) async {
      final p = newProvider(
        history: items(20, daysAgo: 0, base: DateTime.now()),
      );
      addTearDown(p.dispose);
      await p.loadHistory();
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: p,
          child: const MaterialApp(home: RulesScreen(requirePremium: false)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Suggestions'), findsOneWidget);
      await tester.tap(find.text('Add rule'));
      await tester.pumpAndSettle();
      expect(p.rules, hasLength(1));
    });

    Rule fixed({List<String> notWords = const []}) => Rule(
      name: 'x',
      action: RuleAction.ignore,
      packages: const ['in.swiggy.android'],
      anyWords: const ['offer'],
      notWords: notWords,
    );

    testWidgets('a narrower existing rule does not stop a new rule', (
      tester,
    ) async {
      final p = await pump(tester);
      await p.addRule(fixed(notWords: const ['pizza']));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add rule'));
      await tester.pumpAndSettle();
      expect(p.rules, hasLength(2));
    });

    testWidgets('an equal disabled rule is switched on', (tester) async {
      final p = await pump(tester);
      await p.addRule(fixed());
      await p.setRuleEnabled(p.rules.single.id, false);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add rule'));
      await tester.pumpAndSettle();
      expect(p.rules, hasLength(1));
      expect(p.rules.single.enabled, isTrue);
    });

    testWidgets('Rules screen with the gate on shows one upgrade banner', (
      tester,
    ) async {
      final p = newProvider(
        history: items(20, daysAgo: 0, base: DateTime.now()),
      );
      addTearDown(p.dispose);
      await p.loadHistory();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<NotificationProvider>.value(value: p),
            ChangeNotifierProvider<SubscriptionProvider>(
              create: (_) => SubscriptionProvider(),
            ),
          ],
          child: const MaterialApp(home: RulesScreen(requirePremium: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Premium Features Available'), findsOneWidget);
      expect(find.text('Add rule'), findsNothing);
    });

    testWidgets('Show word uses the privacy controller and clears on lock', (
      tester,
    ) async {
      final c = await hiding();
      await pump(tester, privacy: c);
      await tester.tap(find.text('Show word'));
      await tester.pumpAndSettle();
      expect(find.textContaining("'offer'"), findsOneWidget);
      SharedPreferences.setMockInitialValues({
        PrivacyController.hideTextKey: false,
      });
      await c.setHideText(false);
      await c.setHideText(true);
      await tester.pumpAndSettle();
      expect(find.textContaining("'offer'"), findsNothing);
    });

    testWidgets('locked teaser when the gate is on and user is free', (
      tester,
    ) async {
      await pump(tester, requirePremium: true);
      expect(find.text('Premium Features Available'), findsOneWidget);
      expect(find.text('Add rule'), findsNothing);
      expect(find.text('Suggestions'), findsNothing);
    });
  });
}

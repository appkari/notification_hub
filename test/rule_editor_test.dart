import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:installed_apps/app_category.dart' show AppCategory;
import 'package:installed_apps/app_info.dart' show AppInfo;
import 'package:installed_apps/platform_type.dart' show PlatformType;
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart' show AppNotification;
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/screens/rule_editor_screen.dart';
import 'package:notihub/screens/rules_screen.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/services/rule_draft.dart';
import 'package:notihub/services/rule_engine.dart';
import 'package:notihub/services/rule_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Store implements NotificationStore {
  @override
  dynamic noSuchMethod(Invocation invocation) async => null;
}

/// A rule store whose save can be made to fail or to wait.
class _FlakyRuleStore extends RuleStore {
  bool failing = false;

  /// When set, save waits for it.
  Completer<void>? gate;

  /// When set, load waits for it.
  Completer<void>? loadGate;

  @override
  Future<List<StoredRule>> load() async {
    final result = await super.load();
    await loadGate?.future;
    return result;
  }

  @override
  Future<void> save(List<StoredRule> rules) async {
    await gate?.future;
    if (failing) throw StateError('disk full');
    return super.save(rules);
  }
}

NotificationProvider newProvider({RuleStore? ruleStore}) =>
    NotificationProvider(
      autoInitialize: false,
      enableSummaryNotificationUpdates: false,
      store: _Store(),
      ruleStore: ruleStore,
    );

AppNotification note({String app = 'Swiggy', String title = 'Big sale'}) =>
    AppNotification(
      id: '1',
      packageName: 'in.swiggy.android',
      appName: app,
      title: title,
      body: 'today',
      timestamp: DateTime(2026, 1, 1),
    );

Rule simple(String name) =>
    Rule(name: name, action: RuleAction.ignore, anyWords: const ['sale']);

AppInfo app(String name, String pkg) => AppInfo(
  name: name,
  icon: null,
  packageName: pkg,
  versionName: '1',
  versionCode: 1,
  platformType: PlatformType.flutter,
  installedTimestamp: 0,
  isSystemApp: false,
  isLaunchableApp: true,
  category: AppCategory.undefined,
);

Future<List<AppInfo>> fakeApps({
  required bool excludeNonLaunchableApps,
  List<String>? packageNames,
}) async => [app('Swiggy', 'in.swiggy'), app('Gmail', 'com.google.gmail')];

Widget host(NotificationProvider p, Widget home) =>
    ChangeNotifierProvider<NotificationProvider>.value(
      value: p,
      child: MaterialApp(home: home),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('RuleDraft validation', () {
    test('needs a name', () {
      final d = RuleDraft(anyWords: ['sale']);
      expect(d.validate(), contains('name'));
      expect(d.build(), isNull);
    });

    test('needs a condition', () {
      final d = RuleDraft(name: 'x');
      expect(d.validate(), contains('condition'));
    });

    test('each kind of condition is enough', () {
      expect(RuleDraft(name: 'x', appNames: ['a']).validate(), isNull);
      expect(RuleDraft(name: 'x', channels: ['a']).validate(), isNull);
      expect(RuleDraft(name: 'x', anyWords: ['a']).validate(), isNull);
      expect(RuleDraft(name: 'x', allWords: ['a']).validate(), isNull);
      expect(RuleDraft(name: 'x', notWords: ['a']).validate(), isNull);
      expect(RuleDraft(name: 'x', useWindow: true).validate(), isNull);
    });

    test('snooze needs minutes from 1 to 1440', () {
      RuleDraft snooze(int? m) => RuleDraft(
        name: 'x',
        action: RuleAction.snooze,
        snoozeMinutes: m,
        appNames: ['a'],
      );
      expect(snooze(null).validate(), contains('minutes'));
      expect(snooze(0).validate(), contains('minutes'));
      expect(snooze(1441).validate(), contains('minutes'));
      expect(snooze(1).validate(), isNull);
      expect(snooze(1440).build()!.snoozeMinutes, 1440);
    });

    test('minutes are dropped for other actions', () {
      final r =
          RuleDraft(name: 'x', snoozeMinutes: 5, appNames: ['a']).build()!;
      expect(r.snoozeMinutes, isNull);
    });

    test('rejects a name over 80 characters and lists over 20', () {
      expect(
        RuleDraft(name: 'a' * 81, appNames: ['a']).validate(),
        contains('80'),
      );
      final many = [for (var i = 0; i < 21; i++) 'w$i'];
      expect(RuleDraft(name: 'x', anyWords: many).validate(), contains('20'));
    });

    test('window can wrap midnight but needs different hours', () {
      final wrap = RuleDraft(name: 'x', useWindow: true).build()!;
      expect(wrap.fromHour, 22);
      expect(wrap.toHour, 7);
      expect(
        RuleDraft(
          name: 'x',
          useWindow: true,
          fromHour: 5,
          toHour: 5,
        ).validate(),
        contains('different'),
      );
    });

    test('built rule is normalised and loads back through tryParse', () {
      final r =
          RuleDraft(
            name: '  Quiet  ',
            appNames: [' Swiggy ', 'swiggy'],
            anyWords: ['SALE'],
          ).build()!;
      expect(r.name, 'Quiet');
      expect(r.appNames, ['swiggy']);
      expect(r.anyWords, ['sale']);
      expect(Rule.tryParse(r.toJson()), isNotNull);
    });

    test('keeps a comma inside a loaded term', () {
      final loaded = Rule(
        name: 'r',
        action: RuleAction.ignore,
        anyWords: const ['50% off, today', 'sale'],
      );
      final back = RuleDraft.fromRule(loaded).build()!;
      expect(back.anyWords, ['50% off, today', 'sale']);
    });

    test('a draft rule matches through the real engine by app name', () {
      final draft = RuleDraft(
        name: 'Swiggy promos',
        appNames: const ['Swiggy'],
        anyWords: const ['sale'],
      );
      final stored = StoredRule(id: 'a', rule: draft.build()!);
      final hit = evaluateRules([stored], note(), DateTime(2026, 1, 1, 12));
      expect(hit.ignore, isTrue);
      final miss = evaluateRules(
        [stored],
        note(app: 'Gmail'),
        DateTime(2026, 1, 1, 12),
      );
      expect(miss.ignore, isFalse);
    });

    test('splitTerms splits on commas and drops empties and duplicates', () {
      expect(splitTerms(' A, b,,a , C'), ['a', 'b', 'c']);
    });
  });

  group('RuleDraft preview', () {
    test('describes the rule in one line', () {
      final d = RuleDraft(
        name: 'x',
        appNames: ['swiggy'],
        anyWords: ['off'],
        useWindow: true,
      );
      expect(
        d.preview,
        'Hide from swiggy, mentioning "off", between 22:00 and 07:00',
      );
    });

    test('says a condition is missing', () {
      expect(RuleDraft(name: 'x').preview, 'Hide (add a condition)');
    });

    test('snooze shows minutes, or none yet', () {
      expect(
        RuleDraft(
          action: RuleAction.snooze,
          snoozeMinutes: 15,
          appNames: ['a'],
        ).preview,
        'Snooze for 15 min from a',
      );
      expect(
        RuleDraft(action: RuleAction.snooze, appNames: ['a']).preview,
        'Snooze from a',
      );
    });
  });

  group('provider updateRule', () {
    test('keeps id, place and enabled switch', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      await p.addRule(simple('one'));
      await p.addRule(simple('two'));
      final target = p.rules[1];
      await p.setRuleEnabled(target.id, false);

      final ok = await p.updateRule(target.id, simple('renamed'));
      expect(ok, isTrue);
      expect(p.rules, hasLength(2));
      expect(p.rules[1].id, target.id);
      expect(p.rules[1].rule.name, 'renamed');
      expect(p.rules[1].enabled, isFalse);
      expect(p.rules[0].rule.name, 'two');
      final saved = await RuleStore().load();
      expect(saved[1].rule.name, 'renamed');
    });

    test('returns false for an unknown id', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      expect(await p.updateRule('nope', simple('a')), isFalse);
      expect(p.rules, isEmpty);
    });

    test('editing at the limit works, adding does not', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      for (var i = 0; i < RuleStore.maxRules; i++) {
        expect(await p.addRule(simple('r$i')), isTrue);
      }
      expect(await p.addRule(simple('extra')), isFalse);
      expect(await p.updateRule(p.rules.first.id, simple('edited')), isTrue);
      expect(p.rules, hasLength(RuleStore.maxRules));
      expect(p.rules.first.rule.name, 'edited');
    });
  });

  group('Rules screen delete', () {
    Future<void> pumpRules(WidgetTester tester, NotificationProvider p) =>
        tester.pumpWidget(
          ChangeNotifierProvider<NotificationProvider>.value(
            value: p,
            child: const MaterialApp(home: RulesScreen(requirePremium: false)),
          ),
        );

    testWidgets('a swipe during a slow save leaves no dismissed row', (
      tester,
    ) async {
      final store = _FlakyRuleStore();
      final p = newProvider(ruleStore: store);
      addTearDown(p.dispose);
      await p.addRule(simple('Gone'));
      await pumpRules(tester, p);
      store.gate = Completer<void>();
      await tester.drag(find.text('Gone'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Gone'), findsNothing);
      p.notifyListeners();
      await tester.pump();
      store.gate!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Gone'), findsNothing);
      expect(p.rules, isEmpty);
    });

    testWidgets('a failed delete brings the row back with a message', (
      tester,
    ) async {
      final store = _FlakyRuleStore();
      final p = newProvider(ruleStore: store);
      addTearDown(p.dispose);
      await p.addRule(simple('Stays'));
      await pumpRules(tester, p);
      store.failing = true;
      await tester.drag(find.text('Stays'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Could not delete the rule.'), findsOneWidget);
      expect(find.text('Stays'), findsOneWidget);
      expect(p.rules, hasLength(1));
    });
  });

  group('provider rule queue', () {
    test('a change racing the first load is not overwritten', () async {
      final store = _FlakyRuleStore()..loadGate = Completer<void>();
      final p = NotificationProvider(
        autoInitialize: false,
        enableSummaryNotificationUpdates: false,
        store: _Store(),
        ruleStore: store,
      );
      addTearDown(p.dispose);
      final load = p.loadRulesForTest();
      final add = p.addRule(simple('mid'));
      store.loadGate!.complete();
      await Future.wait([load, add]);
      expect(p.rules.map((r) => r.rule.name), ['mid']);
    });
    test('addRule then immediate removeRule keeps the removal', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      await p.addRule(simple('a'));
      final id = p.rules.single.id;
      final add = p.addRule(simple('b'));
      final remove = p.removeRule(id);
      await Future.wait([add, remove]);
      expect(p.rules.map((r) => r.rule.name), ['b']);
      final reloaded = await RuleStore().load();
      expect(reloaded.map((r) => r.rule.name), ['b']);
    });

    test('two concurrent addRule at 49 rules end at 50', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      for (var i = 0; i < RuleStore.maxRules - 1; i++) {
        await p.addRule(simple('r$i'));
      }
      final results = await Future.wait([
        p.addRule(simple('x')),
        p.addRule(simple('y')),
      ]);
      expect(results.where((r) => r), hasLength(1));
      expect(p.rules, hasLength(RuleStore.maxRules));
      expect(await RuleStore().load(), hasLength(RuleStore.maxRules));
    });

    test('a toggle during updateRule is preserved', () async {
      final p = newProvider();
      addTearDown(p.dispose);
      await p.addRule(simple('a'));
      final id = p.rules.single.id;
      final update = p.updateRule(id, simple('renamed'));
      final toggle = p.setRuleEnabled(id, false);
      await Future.wait([update, toggle]);
      expect(p.rules.single.rule.name, 'renamed');
      expect(p.rules.single.enabled, isFalse);
    });

    test('a failed save leaves memory unchanged and the queue works', () async {
      final store = _FlakyRuleStore();
      final p = newProvider(ruleStore: store);
      addTearDown(p.dispose);
      await p.addRule(simple('a'));
      store.failing = true;
      await expectLater(p.addRule(simple('b')), throwsStateError);
      await expectLater(p.removeRule(p.rules.single.id), throwsStateError);
      expect(p.rules.map((r) => r.rule.name), ['a']);
      store.failing = false;
      expect(await p.addRule(simple('c')), isTrue);
      expect(p.rules.map((r) => r.rule.name), ['c', 'a']);
    });
  });

  group('RuleEditorScreen', () {
    // The form is a lazy list, so use a tall screen to build every field.
    void tall(WidgetTester tester) {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    testWidgets('saves a new rule', (tester) async {
      tall(tester);
      final p = newProvider();
      addTearDown(p.dispose);
      await tester.pumpWidget(host(p, const RuleEditorScreen()));

      await tester.tap(find.text('Save rule'));
      await tester.pump();
      expect(find.byKey(const Key('rule-error')), findsOneWidget);
      expect(p.rules, isEmpty);

      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Promos');
      await tester.enterText(
        find.widgetWithText(TextField, 'Any of these words'),
        'sale, off',
      );
      await tester.pump();
      expect(find.byType(InputChip), findsNWidgets(2));
      await tester.enterText(find.widgetWithText(TextField, 'Apps'), 'Swiggy');
      await tester.tap(find.text('Save rule'));
      await tester.pumpAndSettle();

      expect(p.rules, hasLength(1));
      final r = p.rules.single.rule;
      expect(r.name, 'Promos');
      expect(r.anyWords, ['sale', 'off']);
      expect(r.appNames, ['swiggy']);
    });

    testWidgets('edit keeps the id and shows the preview', (tester) async {
      tall(tester);
      final p = newProvider();
      addTearDown(p.dispose);
      await p.addRule(simple('old'));
      final existing = p.rules.single;
      await tester.pumpWidget(host(p, RuleEditorScreen(existing: existing)));
      expect(find.text('Edit rule'), findsOneWidget);
      expect(find.text('Hide mentioning "sale"'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'new');
      await tester.tap(find.text('Save rule'));
      await tester.pumpAndSettle();

      expect(p.rules, hasLength(1));
      expect(p.rules.single.id, existing.id);
      expect(p.rules.single.rule.name, 'new');
    });

    testWidgets('shows the limit error when 50 rules exist', (tester) async {
      tall(tester);
      final p = newProvider();
      addTearDown(p.dispose);
      for (var i = 0; i < RuleStore.maxRules; i++) {
        await p.addRule(simple('r$i'));
      }
      await tester.pumpWidget(host(p, const RuleEditorScreen()));
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'more');
      await tester.enterText(
        find.widgetWithText(TextField, 'Any of these words'),
        'x',
      );
      await tester.tap(find.text('Save rule'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Rule limit reached'), findsOneWidget);
      expect(p.rules, hasLength(RuleStore.maxRules));
    });

    testWidgets('picks installed apps', (tester) async {
      final p = newProvider();
      addTearDown(p.dispose);
      await tester.pumpWidget(
        host(p, const RuleEditorScreen(appsLoader: fakeApps)),
      );
      await tester.tap(find.byTooltip('Pick installed apps'));
      await tester.pumpAndSettle();
      expect(find.text('Gmail'), findsOneWidget);
      await tester.tap(find.text('Swiggy'));
      await tester.pump();
      await tester.tap(find.text('Done (1)'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(InputChip, 'swiggy'), findsOneWidget);
    });

    testWidgets('a failed save keeps the form usable', (tester) async {
      tall(tester);
      final store = _FlakyRuleStore();
      final p = newProvider(ruleStore: store);
      addTearDown(p.dispose);
      await tester.pumpWidget(host(p, const RuleEditorScreen()));
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'n');
      await tester.enterText(find.widgetWithText(TextField, 'Apps'), 'a');
      store.failing = true;
      await tester.tap(find.text('Save rule'));
      await tester.pumpAndSettle();
      expect(find.text('Could not save. Try again.'), findsOneWidget);
      expect(p.rules, isEmpty);
      store.failing = false;
      await tester.tap(find.text('Save rule'));
      await tester.pumpAndSettle();
      expect(p.rules, hasLength(1));
    });

    testWidgets('asks before discarding a changed form', (tester) async {
      tall(tester);
      final p = newProvider();
      addTearDown(p.dispose);
      await tester.pumpWidget(
        host(
          p,
          Builder(
            builder:
                (context) => TextButton(
                  onPressed:
                      () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const RuleEditorScreen(),
                        ),
                      ),
                  child: const Text('open'),
                ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(RuleEditorScreen), findsNothing);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'x');
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byType(RuleEditorScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byType(RuleEditorScreen), findsNothing);
    });

    testWidgets('fits a 360dp phone at 2x font scale', (tester) async {
      tester.view.physicalSize = const Size(360, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final p = newProvider();
      addTearDown(p.dispose);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 3000),
            textScaler: TextScaler.linear(2.0),
          ),
          child: host(p, const RuleEditorScreen()),
        ),
      );
      await tester.tap(find.text('Snooze'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('snooze needs minutes', (tester) async {
      tall(tester);
      final p = newProvider();
      addTearDown(p.dispose);
      await tester.pumpWidget(host(p, const RuleEditorScreen()));
      await tester.tap(find.text('Snooze'));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'n');
      await tester.enterText(find.widgetWithText(TextField, 'Apps'), 'a');
      await tester.enterText(
        find.widgetWithText(TextField, 'Snooze minutes'),
        '0',
      );
      await tester.tap(find.text('Save rule'));
      await tester.pump();
      expect(find.textContaining('1 to 1440'), findsWidgets);
      expect(p.rules, isEmpty);
    });
  });

  testWidgets('Rules screen offers New rule with no network or premium', (
    tester,
  ) async {
    final p = newProvider();
    addTearDown(p.dispose);
    await p.addRule(simple('Existing'));
    await tester.pumpWidget(
      ChangeNotifierProvider<NotificationProvider>.value(
        value: p,
        child: MaterialApp(
          routes: {
            '/rules/edit':
                (context) => RuleEditorScreen(
                  existing:
                      ModalRoute.of(context)?.settings.arguments as StoredRule?,
                ),
          },
          home: const RulesScreen(requirePremium: true),
        ),
      ),
    );
    expect(find.text('New rule'), findsOneWidget);

    await tester.tap(find.text('New rule'));
    await tester.pumpAndSettle();
    expect(find.byType(RuleEditorScreen), findsOneWidget);
    expect(find.text('New rule'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(find.byType(RuleEditorScreen), findsNothing);
    expect(p.rules.single.enabled, isFalse);
    expect(find.bySemanticsLabel('Existing, off'), findsOneWidget);

    await tester.tap(find.text('Existing'));
    await tester.pumpAndSettle();
    expect(find.text('Edit rule'), findsOneWidget);
  });
}

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/blocked_entry.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/services/backup_service.dart' show BackupContents;
import 'package:notihub/services/blocked_log_store.dart';
import 'package:notihub/services/rule_engine.dart';
import 'package:notihub/services/rule_store.dart';
import 'package:notihub/services/rules_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Rule ignore(String name, {List<String> words = const []}) => Rule(
  name: name,
  action: RuleAction.ignore,
  packages: const ['com.shop'],
  anyWords: words,
);

AppNotification post(String id, {String body = 'big sale today'}) =>
    AppNotification(
      id: id,
      packageName: 'com.shop',
      appName: 'Shop',
      title: 'Deal $id',
      body: body,
      timestamp: DateTime.now(),
    );

/// A store whose save can be held back or made to fail.
class _SlowStore extends RuleStore {
  Completer<void>? gate;
  bool failSave = false;
  int saves = 0;

  @override
  Future<void> save(List<StoredRule> rules) async {
    saves++;
    if (gate != null) await gate!.future;
    if (failSave) throw StateError('disk full');
    return super.save(rules);
  }
}

void main() {
  late Directory dir;
  late _SlowStore store;
  late BlockedLogStore log;
  late RulesController c;
  late int changed;
  late List<Future<void>> tracked;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('rules_controller_test');
    store = _SlowStore();
    log = BlockedLogStore(directory: () async => dir);
    changed = 0;
    tracked = [];
    c = RulesController(
      ruleStore: store,
      blockedLog: log,
      clock: DateTime.now,
      onChanged: () => changed++,
      track: (task) {
        final f = task();
        tracked.add(f);
        return f;
      },
    );
  });

  tearDown(() => dir.deleteSync(recursive: true));

  group('mirror to the Android side', () {
    late List<List<String>> mirrored;
    late bool failMirror;
    late bool throwMirror;
    late int stale;
    late List<Duration> delays;

    RulesController withMirror() => RulesController(
      ruleStore: store,
      blockedLog: log,
      clock: DateTime.now,
      onChanged: () => changed++,
      track: (task) => task(),
      mirror: (rules) async {
        mirrored.add([for (final r in rules) '${r.rule.name}:${r.enabled}']);
        if (throwMirror) throw StateError('channel gone');
        return !failMirror;
      },
      markStale: () => stale++,
      mirrorRetryDelays: delays,
    );

    setUp(() {
      mirrored = [];
      failMirror = false;
      throwMirror = false;
      stale = 0;
      delays = const [Duration(milliseconds: 20), Duration(milliseconds: 20)];
      c = withMirror();
    });

    test(
      'load hands over the stored rules, even when there are none',
      () async {
        await c.load();
        expect(mirrored, [<String>[]]);
        await c.add(ignore('a'));
        mirrored.clear();
        final fresh = withMirror();
        await fresh.load();
        expect(mirrored, [
          ['a:true'],
        ]);
      },
    );

    test('every change hands over the new list', () async {
      await c.add(ignore('a'));
      await c.add(ignore('b'));
      final idA = c.rules.last.id;
      await c.setEnabled(idA, false);
      await c.update(idA, ignore('a2'));
      await c.remove(c.rules.first.id);
      expect(mirrored, [
        ['a:true'],
        ['b:true', 'a:true'],
        ['b:true', 'a:false'],
        ['b:true', 'a2:false'],
        ['a2:false'],
      ]);
    });

    test('a refused add hands nothing over', () async {
      for (var i = 0; i < RuleStore.maxRules; i++) {
        await c.add(ignore('r$i'));
      }
      mirrored.clear();
      expect(await c.add(ignore('extra')), isFalse);
      expect(mirrored, isEmpty);
    });

    test(
      'a failed save changes nothing, and only the old rules go over',
      () async {
        store.failSave = true;
        await expectLater(c.add(ignore('a')), throwsStateError);
        expect(mirrored, [<String>[]]);
        expect(c.rules, isEmpty);
      },
    );

    test('a failing hand-over neither throws nor undoes the change', () async {
      throwMirror = true;
      expect(await c.add(ignore('a')), isTrue);
      expect(c.rules.map((r) => r.rule.name), ['a']);
      expect((await RuleStore().load()).map((r) => r.rule.name), ['a']);
      expect(mirrored, hasLength(1));
    });

    test(
      'every change marks the native copy stale before it is saved',
      () async {
        store.gate = Completer<void>();
        final add = c.add(ignore('a'));
        await pumpEventQueue();
        expect(stale, 1);
        expect(mirrored, isEmpty);
        store.gate!.complete();
        await add;
        expect(mirrored, hasLength(1));
      },
    );

    test('a failed save hands the unchanged rules over again', () async {
      await c.add(ignore('a'));
      mirrored.clear();
      store.failSave = true;
      await expectLater(c.add(ignore('b')), throwsStateError);
      expect(stale, 2);
      expect(mirrored, [
        ['a:true'],
      ]);
    });

    test('a failed hand-over is retried until it succeeds', () async {
      failMirror = true;
      await c.add(ignore('a'));
      expect(c.mirrorDirty, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(mirrored.length, greaterThanOrEqualTo(2));
      failMirror = false;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(c.mirrorDirty, isFalse);
      final n = mirrored.length;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(mirrored.length, n, reason: 'no more retries once it worked');
      expect(mirrored.last, ['a:true']);
      c.dispose();
    });

    test('the automatic retries are bounded; a resume tries again', () async {
      failMirror = true;
      await c.add(ignore('a'));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      // The first hand-over plus one retry for each delay.
      expect(mirrored, hasLength(3));
      expect(c.mirrorDirty, isTrue);
      failMirror = false;
      c.retryMirror();
      await pumpEventQueue();
      expect(mirrored, hasLength(4));
      expect(c.mirrorDirty, isFalse);
      c.retryMirror();
      expect(mirrored, hasLength(4), reason: 'nothing to retry when clean');
      c.dispose();
    });

    test(
      'a late failure of an older hand-over does not undo a newer one',
      () async {
        final gates = <Completer<bool>>[];
        final c2 = RulesController(
          ruleStore: store,
          blockedLog: log,
          clock: DateTime.now,
          onChanged: () {},
          track: (task) => task(),
          mirror: (rules) {
            final g = Completer<bool>();
            gates.add(g);
            return g.future;
          },
          mirrorRetryDelays: const [],
        );
        await c2.add(ignore('a'));
        await c2.add(ignore('b'));
        expect(gates, hasLength(2));
        gates[1].complete(true);
        gates[0].complete(false);
        await pumpEventQueue();
        expect(c2.mirrorDirty, isFalse);
        c2.dispose();
      },
    );

    test(
      'a retry that fires while a change is being saved waits for it',
      () async {
        failMirror = true;
        await c.add(ignore('a'));
        expect(c.mirrorDirty, isTrue);
        failMirror = false;
        mirrored.clear();
        store.gate = Completer<void>();
        final add = c.add(ignore('b'));
        await pumpEventQueue();
        // Stale mark sent, save not finished: the old rules must not go over now.
        c.retryMirror();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(mirrored, isEmpty);
        store.gate!.complete();
        await add;
        await pumpEventQueue();
        expect(mirrored, [
          ['b:true', 'a:true'],
        ]);
        expect(c.mirrorDirty, isFalse);
        c.dispose();
      },
    );

    test('a backup import hands over the merged list', () async {
      await c.add(ignore('a'));
      mirrored.clear();
      final contents = BackupContents(
        rules: [StoredRule(id: 'x', rule: ignore('imported'))],
      );
      await c.mergeBackup(contents);
      expect(mirrored, [
        ['imported:true', 'a:true'],
      ]);
    });
  });

  test('add puts the new rule first, saves it and signals once', () async {
    expect(await c.add(ignore('a')), isTrue);
    expect(await c.add(ignore('b')), isTrue);
    expect(c.rules.map((r) => r.rule.name), ['b', 'a']);
    expect(changed, 2);
    final saved = await RuleStore().load();
    expect(saved.map((r) => r.rule.name), ['b', 'a']);
    expect(c.rules.every((r) => r.enabled), isTrue);
  });

  test('add refuses at the limit without saving or signalling', () async {
    for (var i = 0; i < RuleStore.maxRules; i++) {
      await c.add(ignore('r$i'));
    }
    final saves = store.saves;
    final signals = changed;
    expect(await c.add(ignore('extra')), isFalse);
    expect(c.rules.length, RuleStore.maxRules);
    expect(store.saves, saves);
    expect(changed, signals);
  });

  test('update keeps place and enabled switch; unknown id is false', () async {
    await c.add(ignore('a'));
    await c.add(ignore('b'));
    final idA = c.rules.last.id;
    await c.setEnabled(idA, false);
    final signals = changed;
    expect(await c.update(idA, ignore('a2')), isTrue);
    expect(c.rules.map((r) => r.rule.name), ['b', 'a2']);
    expect(c.rules.last.id, idA);
    expect(c.rules.last.enabled, isFalse);
    expect(await c.update('nope', ignore('x')), isFalse);
    expect(changed, signals + 1);
  });

  test('remove and setEnabled change only the named rule', () async {
    await c.add(ignore('a'));
    await c.add(ignore('b'));
    final idB = c.rules.first.id;
    await c.setEnabled(idB, false);
    expect(c.rules.map((r) => r.enabled), [false, true]);
    await c.remove(idB);
    expect(c.rules.map((r) => r.rule.name), ['a']);
    // Unknown ids still save and signal, as before.
    final signals = changed;
    await c.remove('nope');
    await c.setEnabled('nope', false);
    expect(changed, signals + 2);
    expect((await RuleStore().load()).map((r) => r.rule.name), ['a']);
  });

  test('changes run one at a time, so none is lost', () async {
    store.gate = Completer<void>();
    final first = c.add(ignore('a'));
    final second = c.add(ignore('b'));
    await pumpEventQueue();
    expect(store.saves, 1);
    store.gate!.complete();
    await Future.wait([first, second]);
    expect(c.rules.map((r) => r.rule.name), ['b', 'a']);
  });

  test('a failed save leaves memory alone and the queue working', () async {
    await c.add(ignore('a'));
    store.failSave = true;
    await expectLater(c.add(ignore('b')), throwsStateError);
    expect(c.rules.map((r) => r.rule.name), ['a']);
    final signals = changed;
    store.failSave = false;
    expect(await c.add(ignore('c')), isTrue);
    expect(c.rules.map((r) => r.rule.name), ['c', 'a']);
    expect(changed, signals + 1);
  });

  test('load replaces the list with what is saved', () async {
    await c.add(ignore('a'));
    final other = RulesController(
      ruleStore: RuleStore(),
      blockedLog: log,
      clock: DateTime.now,
      onChanged: () {},
      track: (t) => t(),
    );
    expect(other.rules, isEmpty);
    await other.load();
    expect(other.rules.map((r) => r.rule.name), ['a']);
  });

  test('logBlockedByRule writes an entry naming the matching rule', () async {
    await c.add(ignore('No promos', words: ['sale']));
    final id = c.rules.single.id;
    c.logBlockedByRule(post('n1'));
    expect(tracked.length, 1);
    await Future.wait(tracked);
    final entries = await log.load();
    expect(entries.single.id, 'n1');
    expect(entries.single.ruleId, id);
    expect(entries.single.ruleName, 'No promos');
    expect(entries.single.reason, BlockedReason.rule);
  });

  test('logBlockedByRule does nothing when no rule matches', () async {
    await c.add(ignore('No promos', words: ['sale']));
    c.logBlockedByRule(post('n2', body: 'hello'));
    expect(tracked, isEmpty);
    expect(await log.load(), isEmpty);
  });

  test(
    'logBlockedByRule never throws when the log cannot be written',
    () async {
      await c.add(ignore('No promos', words: ['sale']));
      final broken = RulesController(
        ruleStore: store,
        blockedLog: BlockedLogStore(
          directory: () async => throw StateError('no dir'),
        ),
        clock: DateTime.now,
        onChanged: () {},
        track: (t) {
          final f = t();
          tracked.add(f);
          return f;
        },
      );
      await broken.load();
      broken.logBlockedByRule(post('n3'));
      await Future.wait(tracked);
    },
  );

  Future<BlockedEntry> blockedBy(String ruleId) async {
    final e = BlockedEntry.fromNotification(
      post('x'),
      reason: BlockedReason.rule,
      blockedAt: DateTime.now(),
      ruleId: ruleId,
      ruleName: 'n',
    );
    await log.add(e);
    return e;
  }

  test('turnOffRuleFor switches the rule off and clears its log', () async {
    await c.add(ignore('No promos', words: ['sale']));
    final id = c.rules.single.id;
    final e = await blockedBy(id);
    final r = await c.turnOffRuleFor(e);
    expect(r.ruleFound, isTrue);
    expect(r.wasEnabled, isTrue);
    expect(r.othersStillMatch, isFalse);
    expect(r.removed, 1);
    expect(c.rules.single.enabled, isFalse);
    expect(await log.load(), isEmpty);
  });

  test(
    'turnOffRuleFor reports another enabled rule that still matches',
    () async {
      await c.add(ignore('Other', words: ['sale']));
      await c.add(ignore('No promos', words: ['sale']));
      final e = await blockedBy(c.rules.first.id);
      final r = await c.turnOffRuleFor(e);
      expect(r.othersStillMatch, isTrue);
    },
  );

  test('turnOffRuleFor on a rule already off does not save', () async {
    await c.add(ignore('No promos', words: ['sale']));
    final id = c.rules.single.id;
    await c.setEnabled(id, false);
    final saves = store.saves;
    final e = await blockedBy(id);
    final r = await c.turnOffRuleFor(e);
    expect(r.wasEnabled, isFalse);
    expect(r.ruleFound, isTrue);
    expect(store.saves, saves);
  });

  test('turnOffRuleFor for a deleted rule only clears the log', () async {
    final e = await blockedBy('gone');
    final signals = changed;
    final r = await c.turnOffRuleFor(e);
    expect(r.ruleFound, isFalse);
    expect(r.othersStillMatch, isFalse);
    expect(r.removed, 1);
    expect(changed, signals);
  });

  test('a task that fails does not stop the ones queued behind it', () async {
    final failing = c.enqueue<void>(() async => throw StateError('boom'));
    final next = c.enqueue(() async => 5);
    await expectLater(failing, throwsStateError);
    expect(await next, 5);
  });

  test('a failed update leaves memory and signals alone', () async {
    await c.add(ignore('a'));
    final id = c.rules.single.id;
    final signals = changed;
    store.failSave = true;
    await expectLater(c.update(id, ignore('a2')), throwsStateError);
    expect(c.rules.single.rule.name, 'a');
    expect(changed, signals);
    store.failSave = false;
    expect(await c.update(id, ignore('a3')), isTrue);
  });

  test(
    'turnOffRuleFor keeps the log when switching the rule off fails',
    () async {
      await c.add(ignore('No promos', words: ['sale']));
      final id = c.rules.single.id;
      final e = BlockedEntry.fromNotification(
        post('x'),
        reason: BlockedReason.rule,
        blockedAt: DateTime.now(),
        ruleId: id,
        ruleName: 'n',
      );
      await log.add(e);
      store.failSave = true;
      await expectLater(c.turnOffRuleFor(e), throwsStateError);
      expect(c.rules.single.enabled, isTrue);
      expect(await log.load(), hasLength(1));
    },
  );
}

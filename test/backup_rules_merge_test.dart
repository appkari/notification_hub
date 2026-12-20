import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/rule_model.dart';
import 'package:notihub/services/backup_service.dart' show BackupContents;
import 'package:notihub/services/blocked_log_store.dart';
import 'package:notihub/services/rule_engine.dart';
import 'package:notihub/services/rule_store.dart';
import 'package:notihub/services/rules_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Rule _rule(String name) =>
    Rule(name: name, action: RuleAction.ignore, packages: ['com.$name']);

StoredRule _stored(String id, String name, {bool enabled = true}) =>
    StoredRule(id: id, rule: _rule(name), enabled: enabled);

class _CountingStore extends RuleStore {
  int saves = 0;
  @override
  Future<void> save(List<StoredRule> rules) {
    saves++;
    return super.save(rules);
  }
}

void main() {
  late Directory dir;
  late _CountingStore store;
  late RulesController c;
  late int changed;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('backup_rules_merge_test');
    store = _CountingStore();
    changed = 0;
    c = RulesController(
      ruleStore: store,
      blockedLog: BlockedLogStore(directory: () async => dir),
      clock: DateTime.now,
      onChanged: () => changed++,
      track: (task) => task(),
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a backup without rules only reports what the file skipped', () async {
    final r = await c.mergeBackup(const BackupContents(skippedRules: 3));
    expect(r, (added: 0, present: 0, skipped: 3));
    expect(store.saves, 0);
    expect(changed, 0);
  });

  test('new rules go in front, in file order, with fresh ids', () async {
    await c.add(_rule('old'));
    final oldId = c.rules.single.id;
    changed = 0;
    final r = await c.mergeBackup(
      BackupContents(
        rules: [
          _stored(oldId, 'one'),
          _stored('x2', 'two', enabled: false),
          _stored('x3', 'three'),
        ],
      ),
    );
    expect(r, (added: 3, present: 0, skipped: 0));
    expect(c.rules.map((r) => r.rule.name), ['three', 'two', 'one', 'old']);
    expect(c.rules.map((r) => r.enabled), [true, false, true, true]);
    // The incoming ids (one clashes with ours) are never kept.
    expect(c.rules.map((r) => r.id).toSet(), hasLength(4));
    expect(c.rules.map((r) => r.id), isNot(contains('x2')));
    expect(c.rules.map((r) => r.id), isNot(contains('x3')));
    expect(c.rules.last.id, oldId);
    expect(store.saves, 2);
    expect(changed, 1);
    // And saved.
    expect((await RuleStore().load()).map((r) => r.rule.name), [
      'three',
      'two',
      'one',
      'old',
    ]);
  });

  test('identical rules count as present, also inside the file', () async {
    await c.add(_rule('a'));
    final r = await c.mergeBackup(
      BackupContents(
        rules: [_stored('1', 'a'), _stored('2', 'b'), _stored('3', 'b')],
        skippedRules: 1,
      ),
    );
    expect(r, (added: 1, present: 2, skipped: 1));
    expect(c.rules.map((r) => r.rule.name), ['b', 'a']);
  });

  test('only present rules change nothing and save nothing', () async {
    await c.add(_rule('a'));
    changed = 0;
    final saves = store.saves;
    final r = await c.mergeBackup(BackupContents(rules: [_stored('1', 'a')]));
    expect(r, (added: 0, present: 1, skipped: 0));
    expect(store.saves, saves);
    expect(changed, 0);
  });

  test('the rule limit skips the rest and keeps the file order', () async {
    for (var i = 0; i < RuleStore.maxRules - 2; i++) {
      await c.add(_rule('n$i'));
    }
    final r = await c.mergeBackup(
      BackupContents(
        rules: [
          _stored('1', 'a'),
          _stored('2', 'b'),
          _stored('3', 'c'),
          _stored('4', 'd'),
        ],
        skippedRules: 2,
      ),
    );
    expect(r, (added: 2, present: 0, skipped: 4));
    expect(c.rules.length, RuleStore.maxRules);
    expect(c.rules.take(2).map((r) => r.rule.name), ['b', 'a']);
  });

  test('runs inside the rule queue, after changes already waiting', () async {
    final first = c.add(_rule('first'));
    final merge = c.mergeBackup(BackupContents(rules: [_stored('1', 'm')]));
    await Future.wait([first, merge]);
    expect(c.rules.map((r) => r.rule.name), ['m', 'first']);
  });
}

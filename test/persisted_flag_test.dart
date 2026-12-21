import 'dart:async' show scheduleMicrotask, unawaited;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/persisted_flag.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Rig {
  _Rig({bool initial = true}) {
    flag = PersistedFlag(
      key: 'k',
      label: 'thing',
      initial: initial,
      onChanged: () => log.add('changed'),
      onStore: (v) => log.add('store $v'),
    );
  }

  final log = <String>[];
  late final PersistedFlag flag;
}

Future<bool?> stored() async =>
    (await SharedPreferences.getInstance()).getBool('k');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'starts at the initial value, which read keeps when nothing is saved',
    () async {
      final r = _Rig(initial: true);
      expect(r.flag.value, isTrue);
      r.flag.read(await SharedPreferences.getInstance());
      expect(r.flag.value, isTrue);
      final off = _Rig(initial: false);
      off.flag.read(await SharedPreferences.getInstance());
      expect(off.flag.value, isFalse);
    },
  );

  test('read takes the saved value and reports it to onStore', () async {
    SharedPreferences.setMockInitialValues({'k': false});
    final r = _Rig(initial: true);
    r.flag.read(await SharedPreferences.getInstance());
    expect(r.flag.value, isFalse);
    expect(r.log, ['store false']);
  });

  test('set stores, notifies, then saves under the key', () async {
    final r = _Rig(initial: false);
    final f = r.flag.set(true);
    expect(r.flag.value, isTrue);
    expect(r.log, ['store true', 'changed']);
    await f;
    expect(await stored(), isTrue);
  });

  test('afterNotify runs after the notification and before the save', () async {
    final r = _Rig();
    var savedWhenRun = 'unset';
    await r.flag.set(
      false,
      afterNotify: () async {
        r.log.add('after');
        savedWhenRun = '${await stored()}';
      },
    );
    expect(r.log, ['store false', 'changed', 'after']);
    expect(savedWhenRun, 'null');
    expect(await stored(), isFalse);
  });

  test('a failed save is logged with the label and the value stays', () async {
    final printed = <String?>[];
    final old = debugPrint;
    debugPrint = (m, {wrapWidth}) => printed.add(m);
    addTearDown(() {
      debugPrint = old;
      SharedPreferences.setMockInitialValues({});
    });
    final r = PersistedFlag(
      key: 'k',
      label: 'thing',
      initial: false,
      onChanged: () {},
      loadPrefs: () async => throw StateError('disk'),
    );
    await r.set(true);
    expect(r.value, isTrue);
    expect(printed, hasLength(1));
    expect(
      printed.single,
      'NotificationProvider: could not save thing: Bad state: disk',
    );
  });

  test('a synchronous afterNotify adds no microtask turn', () async {
    Future<int> turns(Future<void> Function(PersistedFlag f) run) async {
      final f = PersistedFlag(
        key: 'k',
        label: 'thing',
        initial: false,
        onChanged: () {},
      );
      var done = false;
      unawaited(run(f).then((_) => done = true));
      // Count microtask turns, not timer turns: the prefs lookup is a timer-free
      // future in the mock, and an extra await shows up as one more turn.
      var n = 0;
      void tick() {
        if (done || n >= 1000) return;
        n++;
        scheduleMicrotask(tick);
      }

      tick();
      while (!done && n < 1000) {
        await Future<void>.delayed(Duration.zero);
      }
      return n;
    }

    await turns((f) => f.set(true)); // warm the prefs instance
    final plain = await turns((f) => f.set(true));
    final sync = await turns((f) => f.set(true, afterNotify: () => null));
    expect(sync, plain);
  });
}

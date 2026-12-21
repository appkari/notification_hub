import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/work_queue.dart';

void main() {
  test('tasks run one after another in the order given', () async {
    final q = WorkQueue();
    final log = <String>[];
    final gate = Completer<void>();
    final a = q.serial(() async {
      log.add('a start');
      await gate.future;
      log.add('a end');
      return 1;
    });
    final b = q.serial(() async {
      log.add('b');
      return 2;
    });
    await pumpEventQueue();
    expect(log, ['a start']);
    gate.complete();
    expect(await a, 1);
    expect(await b, 2);
    expect(log, ['a start', 'a end', 'b']);
  });

  test('an error goes to its caller and the queue keeps working', () async {
    final q = WorkQueue();
    final bad = q.serial<void>(() async => throw StateError('x'));
    final good = q.serial(() async => 'ok');
    await expectLater(bad, throwsStateError);
    expect(await good, 'ok');
  });

  test('a synchronous throw is also delivered to the caller', () async {
    final q = WorkQueue();
    final bad = q.serial<int>(() => throw StateError('sync'));
    await expectLater(bad, throwsStateError);
    expect(await q.serial(() async => 3), 3);
  });

  test('flush waits for queued tasks', () async {
    final q = WorkQueue();
    final gate = Completer<void>();
    var done = false;
    unawaited(
      q.serial(() async {
        await gate.future;
        done = true;
      }),
    );
    var flushed = false;
    final f = q.flush().then((_) => flushed = true);
    await pumpEventQueue();
    expect(flushed, isFalse);
    gate.complete();
    await f;
    expect(done, isTrue);
  });

  test(
    'flush waits for tracked background work, even work added later',
    () async {
      final q = WorkQueue();
      final g1 = Completer<void>();
      final g2 = Completer<void>();
      var finished = 0;
      unawaited(
        q.tracked(() async {
          await g1.future;
          finished++;
          unawaited(
            q.tracked(() async {
              await g2.future;
              finished++;
            }),
          );
        }),
      );
      var flushed = false;
      final f = q.flush().then((_) => flushed = true);
      await pumpEventQueue();
      expect(flushed, isFalse);
      g1.complete();
      await pumpEventQueue();
      expect(flushed, isFalse);
      g2.complete();
      await f;
      expect(finished, 2);
    },
  );

  test('flush also waits for a task queued while it waits', () async {
    final q = WorkQueue();
    final g = Completer<void>();
    unawaited(q.serial(() => g.future));
    var late = false;
    final f = q.flush();
    await pumpEventQueue();
    unawaited(q.serial(() async => late = true));
    g.complete();
    await f;
    expect(late, isTrue);
  });

  test(
    'tracked returns the task result and forgets it when it fails',
    () async {
      final q = WorkQueue();
      await expectLater(
        q.tracked(() async => throw StateError('w')),
        throwsStateError,
      );
      await q.flush();
    },
  );
}

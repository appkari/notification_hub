import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/utils/async_lock.dart';

void main() {
  test('tasks run one at a time in the order queued', () async {
    final lock = AsyncLock();
    final log = <String>[];
    final a = lock.run(() async {
      log.add('a start');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      log.add('a end');
    });
    final b = lock.run(() async {
      log.add('b start');
      log.add('b end');
    });
    await Future.wait([a, b]);
    expect(log, ['a start', 'a end', 'b start', 'b end']);
  });

  test('a failing task does not block the next one', () async {
    final lock = AsyncLock();
    final failing = lock.run<void>(() async => throw StateError('x'));
    final next = lock.run(() async => 5);
    await expectLater(failing, throwsStateError);
    expect(await next, 5);
  });

  test('a read-modify-write under the lock loses no update', () async {
    final lock = AsyncLock();
    var record = <String>[];
    Future<void> add(String k) => lock.run(() async {
      final read = [...record];
      await Future<void>.delayed(const Duration(milliseconds: 5));
      record = [...read, k];
    });
    await Future.wait([add('a'), add('b'), add('c')]);
    expect(record, ['a', 'b', 'c']);
  });
}

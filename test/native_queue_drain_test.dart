import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/native_queue_drain.dart';
import 'package:notihub/services/notification_service.dart' show PendingDrain;

import 'support/recording_service.dart';

class _Rig {
  _Rig({Duration flushTimeout = const Duration(seconds: 5)}) {
    service = RecordingService(log);
    drain = NativeQueueDrain(
      service: service,
      serial: (task) async {
        log.add('serial');
        await serialGate?.future;
        await task();
      },
      isDisposed: () => disposed,
      flushTimeout: () => flushTimeout,
    );
  }

  final log = <String>[];
  late final RecordingService service;
  late final NativeQueueDrain drain;
  bool disposed = false;
  Completer<void>? serialGate;
}

void main() {
  test('drains round after round until the native side is ready', () async {
    final r = _Rig();
    r.service.drains.addAll([
      const PendingDrain(upToSeq: 3, ready: false),
      const PendingDrain(upToSeq: 7),
    ]);
    await r.drain.drainNativeQueue();
    expect(r.log, [
      'service.drain force=false',
      'serial',
      'service.ack 3',
      'service.drain force=false',
      'serial',
      'service.ack 7',
    ]);
  });

  test('without events nothing is flushed or acknowledged', () async {
    final r = _Rig();
    await r.drain.drainNativeQueue();
    expect(r.log, ['service.drain force=false']);
  });

  test('only the tenth round forces, and the drain then stops', () async {
    final r = _Rig();
    r.service.drains.addAll(
      List.generate(20, (_) => const PendingDrain(ready: false)),
    );
    await r.drain.drainNativeQueue();
    expect(r.service.forceArgs, [...List.filled(9, false), true]);
  });

  test('the first drain runs once only', () async {
    final r = _Rig();
    await r.drain.drainNativeQueue();
    await r.drain.drainNativeQueue();
    expect(r.service.forceArgs, [false]);
  });

  test('a drain that never finished flushing is not acknowledged', () async {
    final r = _Rig(flushTimeout: const Duration(milliseconds: 20));
    r.serialGate = Completer<void>();
    r.service.drains.add(const PendingDrain(upToSeq: 4));
    await r.drain.drainNativeQueue();
    expect(r.log, ['service.drain force=false', 'serial']);
  });

  test('a provider disposed during the flush acknowledges nothing', () async {
    final r = _Rig();
    r.serialGate = Completer<void>();
    r.service.drains.add(const PendingDrain(upToSeq: 4));
    final run = r.drain.drainNativeQueue();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    r.disposed = true;
    r.serialGate!.complete();
    await run;
    expect(r.log, ['service.drain force=false', 'serial']);
  });

  test('a failing drain is swallowed and the drain can run again', () async {
    final r = _Rig();
    r.service.drainError = StateError('native down');
    await r.drain.drainNativeQueue();
    expect(r.log, ['service.drain force=false']);
    r.service.drainError = null;
    r.drain.onPendingSignal({});
    await Future<void>.delayed(Duration.zero);
    expect(r.service.forceArgs, [false, false]);
  });

  test('a disposed provider does not drain at all', () async {
    final r = _Rig()..disposed = true;
    await r.drain.drainNativeQueue();
    expect(r.log, isEmpty);
  });

  group('signals', () {
    test('before the first drain only remember the icons', () async {
      final r = _Rig();
      r.drain.onPendingSignal({'a': '1'});
      r.drain.onPendingSignal({'b': '2', 'a': '3'});
      await Future<void>.delayed(Duration.zero);
      expect(r.log, isEmpty);
      expect(r.drain.liveIcons, {'a': '3', 'b': '2'});
    });

    test('after the first drain a signal starts another', () async {
      final r = _Rig();
      await r.drain.drainNativeQueue();
      r.drain.onPendingSignal({});
      await Future<void>.delayed(Duration.zero);
      expect(r.service.forceArgs, [false, false]);
    });

    test('signals during a drain are coalesced into one more pass', () async {
      final r = _Rig();
      final gate = Completer<void>();
      var held = true;
      r.service.drainGate = () async {
        if (held) {
          held = false;
          await gate.future;
        }
      };
      final first = r.drain.drainNativeQueue();
      await Future<void>.delayed(Duration.zero);
      r.drain.onPendingSignal({});
      r.drain.onPendingSignal({});
      r.drain.onPendingSignal({});
      expect(r.service.forceArgs, [false]);
      gate.complete();
      await first;
      expect(r.service.forceArgs, [false, false]);
    });

    test('a disposed provider ignores signals and their icons', () async {
      final r = _Rig();
      await r.drain.drainNativeQueue();
      r.disposed = true;
      r.drain.onPendingSignal({'a': '1'});
      await Future<void>.delayed(Duration.zero);
      expect(r.service.forceArgs, [false]);
      expect(r.drain.liveIcons, isEmpty);
    });
  });
}

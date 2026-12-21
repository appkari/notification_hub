import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/native_queue_drain.dart';
import 'package:notihub/services/notification_service.dart' show PendingDrain;

import 'support/recording_service.dart';

class _Rig {
  _Rig({
    Duration flushTimeout = const Duration(seconds: 5),
    Duration retryDelay = const Duration(hours: 1),
  }) {
    service = RecordingService(log);
    drain = NativeQueueDrain(
      service: service,
      serial: (task) async {
        log.add('serial');
        await serialGate?.future;
        beforeSerial?.call();
        await task();
      },
      isDisposed: () => disposed,
      flushTimeout: () => flushTimeout,
      retryDelay: retryDelay,
    );
  }

  final log = <String>[];
  late final RecordingService service;
  late final NativeQueueDrain drain;
  bool disposed = false;
  Completer<void>? serialGate;
  void Function()? beforeSerial;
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

  group('failed events', () {
    // The rig's serial task stands in for the provider handling the events:
    // [outcome] runs inside it, as the provider records results there.
    test('a failure stops the ack before the failed event', () async {
      final r = _Rig();
      r.service.drains.add(const PendingDrain(upToSeq: 9));
      r.beforeSerial = () {
        r.drain.eventHandled(5);
        r.drain.eventFailed(6);
        r.drain.eventHandled(7);
      };
      await r.drain.drainNativeQueue();
      expect(r.log, ['service.drain force=false', 'serial', 'service.ack 5']);
    });

    test('a failure of the first event acknowledges nothing', () async {
      final r = _Rig();
      r.service.drains.add(const PendingDrain(upToSeq: 9));
      r.beforeSerial = () => r.drain.eventFailed(1);
      await r.drain.drainNativeQueue();
      expect(r.log, ['service.drain force=false', 'serial']);
    });

    test('the next drain asks for the failed events again', () async {
      final r = _Rig();
      r.service.drains.addAll([
        const PendingDrain(upToSeq: 9, seqs: [4, 9]),
        const PendingDrain(upToSeq: 9, seqs: [4, 9]),
      ]);
      r.beforeSerial = () => r.drain.eventFailed(4);
      await r.drain.drainNativeQueue();
      r.beforeSerial = () => r.drain.eventHandled(4);
      r.drain.onPendingSignal({});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(r.log, [
        'service.drain force=false',
        'serial',
        'service.ack 3',
        'service.ack 0 redeliver',
        'service.drain force=false',
        'serial',
        'service.ack 9',
      ]);
    });

    test('a failed event the native side replaced stops blocking the ack and '
        'no retry stays armed', () async {
      final r = _Rig(retryDelay: const Duration(milliseconds: 5));
      r.service.drains.addAll([
        const PendingDrain(upToSeq: 5, seqs: [5]),
        // Seq 5 was replaced by a newer post of the same tray key.
        const PendingDrain(upToSeq: 9, seqs: [9]),
      ]);
      r.beforeSerial = () => r.drain.eventFailed(5);
      await r.drain.drainNativeQueue();
      expect(r.drain.retryArmed, isTrue);
      r.beforeSerial = () => r.drain.eventHandled(9);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(r.log, [
        'service.drain force=false',
        'serial',
        'service.ack 4',
        'service.ack 0 redeliver',
        'service.drain force=false',
        'serial',
        'service.ack 9',
      ]);
      expect(r.drain.retryArmed, isFalse);
      // Nothing is drained again by a timer.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(r.service.forceArgs, hasLength(2));
    });

    test(
      'a failed event that is gone and not replaced clears the retry',
      () async {
        final r = _Rig(retryDelay: const Duration(milliseconds: 5));
        r.service.drains.addAll([
          const PendingDrain(upToSeq: 5, seqs: [5]),
          const PendingDrain(),
        ]);
        r.beforeSerial = () => r.drain.eventFailed(5);
        await r.drain.drainNativeQueue();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(r.drain.retryArmed, isFalse);
        expect(r.drain.isRetry(5), isFalse);
        expect(r.service.forceArgs, hasLength(2));
      },
    );

    test('dispose stops the retry timer', () async {
      final r = _Rig(retryDelay: const Duration(milliseconds: 5));
      r.service.drains.add(const PendingDrain(upToSeq: 5, seqs: [5]));
      r.beforeSerial = () => r.drain.eventFailed(5);
      await r.drain.drainNativeQueue();
      r.drain.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(r.service.forceArgs, hasLength(1));
    });

    test('handled events are skipped when sent again', () async {
      final r = _Rig();
      expect(r.drain.shouldSkip(5), isFalse);
      r.drain.eventHandled(5);
      expect(r.drain.shouldSkip(5), isTrue);
      expect(r.drain.shouldSkip(null), isFalse);
    });

    test('an event is given up after maxAttempts failures', () async {
      final r = _Rig();
      r.service.drains.addAll(
        List.generate(5, (_) => const PendingDrain(upToSeq: 8, seqs: [8])),
      );
      r.beforeSerial = () => r.drain.eventFailed(8);
      await r.drain.drainNativeQueue();
      for (var i = 1; i < NativeQueueDrain.maxAttempts; i++) {
        r.drain.onPendingSignal({});
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(r.log.where((l) => l.startsWith('service.ack 8')), hasLength(1));
      expect(r.drain.shouldSkip(8), isFalse);
    });
  });

  group('giving up a marked event', () {
    Future<List<String>> giveUp(Map<int, String> marked) async {
      final printed = <String>[];
      final original = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) => printed.add(m ?? '');
      try {
        final r = _Rig();
        r.service.drains.addAll(
          List.generate(
            5,
            (_) => PendingDrain(upToSeq: 8, seqs: const [8], marked: marked),
          ),
        );
        r.beforeSerial = () => r.drain.eventFailed(8);
        await r.drain.drainNativeQueue();
        for (var i = 1; i < NativeQueueDrain.maxAttempts; i++) {
          r.drain.onPendingSignal({});
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        // Later events are still acknowledged: nothing is kept back.
        expect(r.log.where((l) => l.startsWith('service.ack 8')), hasLength(1));
      } finally {
        debugPrint = original;
      }
      return printed;
    }

    test('is logged loudly with package and seq, and no text', () async {
      final printed = await giveUp({8: 'com.bank'});
      final lost = printed.where((l) => l.contains('LOST'));
      expect(lost, hasLength(1));
      expect(lost.single, allOf(contains('8'), contains('com.bank')));
    });

    test('an unmarked event gives no loss message', () async {
      final printed = await giveUp(const {});
      expect(printed.where((l) => l.contains('LOST')), isEmpty);
    });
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

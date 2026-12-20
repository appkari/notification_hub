import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show debugPrint;

import 'notification_service.dart' show NotificationService;

/// Replays the notifications the Android side queued while the app was closed,
/// and keeps draining as the native side signals new ones. A plain
/// collaborator of the provider; the events themselves go through the
/// provider's serial queue, reached by the [serial] callback.
class NativeQueueDrain {
  NativeQueueDrain({
    required NotificationService service,
    required Future<void> Function(Future<void> Function() task) serial,
    required bool Function() isDisposed,
    required Duration Function() flushTimeout,
  }) : _service = service,
       _serial = serial,
       _isDisposed = isDisposed,
       _flushTimeout = flushTimeout;

  final NotificationService _service;
  final Future<void> Function(Future<void> Function() task) _serial;
  final bool Function() _isDisposed;
  final Duration Function() _flushTimeout;

  bool _nativeQueueDrained = false;
  bool _draining = false;
  bool _drainAgain = false;

  final Map<String, String> _liveIcons = {};

  /// App icons the native side sent with its signals. The queue keeps no icons,
  /// so an event without one gets the icon its app sent earlier in this session.
  Map<String, String> get liveIcons => _liveIcons;

  /// Replays notifications queued natively. Needs the subscription made at the
  /// start of initialization; runs once per provider at start. Events are
  /// acknowledged only after the serial queue has processed them, and the
  /// drain repeats until the native side reports it has caught up. After that
  /// the native side signals every new event and [onPendingSignal] drains again.
  Future<void> drainNativeQueue() async {
    if (_nativeQueueDrained || _isDisposed()) return;
    _nativeQueueDrained = true;
    await _runDrain();
  }

  /// A live event was queued natively. Signals that come while a drain runs, or
  /// before the first drain has started, are covered by another pass.
  void onPendingSignal(Map<String, String> icons) {
    if (_isDisposed()) return;
    _liveIcons.addAll(icons);
    if (!_nativeQueueDrained) return;
    if (_draining) {
      _drainAgain = true;
      return;
    }
    unawaited(_runDrain());
  }

  Future<void> _runDrain() async {
    _draining = true;
    try {
      do {
        _drainAgain = false;
        await _drainRounds();
      } while (_drainAgain && !_isDisposed());
    } finally {
      _draining = false;
    }
  }

  Future<void> _drainRounds() async {
    try {
      const maxRounds = 10;
      for (var round = 0; round < maxRounds && !_isDisposed(); round++) {
        // The last round makes the native side switch to live events.
        final drain = await _service.drainPendingEvents(
          force: round == maxRounds - 1,
        );
        final upTo = drain.upToSeq;
        if (upTo != null) {
          // The stream delivers in a microtask: let every replayed event reach
          // the serial queue, then wait until they are stored.
          await Future<void>.delayed(Duration.zero);
          var flushed = false;
          await _serial(() async {
            flushed = true;
          }).timeout(_flushTimeout(), onTimeout: () {});
          // Without a finished flush the events may be unprocessed: keep them.
          // A disposed provider dropped them unstored, so keep those too.
          if (flushed && !_isDisposed()) {
            await _service.ackPendingEvents(upTo);
          }
        }
        if (drain.ready) break;
      }
    } catch (e, stack) {
      debugPrint(
        'NotificationProvider: Draining queued events failed: $e\n$stack',
      );
    }
  }
}

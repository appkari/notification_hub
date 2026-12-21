import 'dart:async' show Timer, unawaited;

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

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
    Duration retryDelay = const Duration(seconds: 30),
  }) : _service = service,
       _serial = serial,
       _isDisposed = isDisposed,
       _flushTimeout = flushTimeout,
       _retryDelay = retryDelay;

  /// How often handling one event may fail before it is given up: the event is
  /// then logged and acknowledged, so one event that can never be saved does not
  /// keep the events behind it from being acknowledged. The count is kept per
  /// app start, so a restart tries such an event again.
  static const int maxAttempts = 3;

  final NotificationService _service;
  final Future<void> Function(Future<void> Function() task) _serial;
  final bool Function() _isDisposed;
  final Duration Function() _flushTimeout;
  final Duration _retryDelay;

  bool _nativeQueueDrained = false;
  bool _draining = false;
  bool _drainAgain = false;

  final Map<String, String> _liveIcons = {};

  // Sequence numbers of events handled successfully and not yet acknowledged.
  // The native side may send them again after a failed event; they are not
  // handled twice.
  final Set<int> _handled = {};
  // Failed attempts per sequence number, for events not yet saved or given up.
  final Map<int, int> _failures = {};
  // Events given up after [maxAttempts]; they no longer hold back the ack.
  final Set<int> _givenUp = {};
  // Events the listener already removed from the shade (seq to package), for the
  // log when one of them is given up.
  final Map<int, String> _marked = {};
  bool _redeliver = false;
  Timer? _retryTimer;

  /// App icons the native side sent with its signals. The queue keeps no icons,
  /// so an event without one gets the icon its app sent earlier in this session.
  Map<String, String> get liveIcons => _liveIcons;

  /// True when the event with [seq] was already handled (or given up) and must
  /// not run again. Always false without a seq.
  bool shouldSkip(int? seq) =>
      seq != null && (_handled.contains(seq) || _givenUp.contains(seq));

  /// True when the event with [seq] failed before and is now being retried. A
  /// retry may carry older content than a row saved since, so the provider
  /// treats it as a replay (the stale-replay check of the ingest decision).
  bool isRetry(int? seq) => seq != null && _failures.containsKey(seq);

  /// True while a retry of a failed event is waiting. For tests.
  @visibleForTesting
  bool get retryArmed => _retryTimer != null;

  /// Stops the retry timer.
  void dispose() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  /// Handling the event with [seq] worked: it was saved, or dropped on purpose
  /// by a rule or an exclusion.
  void eventHandled(int? seq) {
    if (seq == null) return;
    _failures.remove(seq);
    _handled.add(seq);
  }

  /// Handling the event with [seq] threw. It is not acknowledged, and neither is
  /// any later event, so it stays in the native file and is tried again by a
  /// later drain, up to [maxAttempts] times.
  void eventFailed(int? seq) {
    if (seq == null) return;
    _failures[seq] = (_failures[seq] ?? 0) + 1;
  }

  /// Replays notifications queued natively. Needs the subscription made at the
  /// start of initialization; runs once per provider at start. Events are
  /// acknowledged only after the serial queue has handled them successfully
  /// (an event whose handling threw stays queued and is retried, see
  /// [maxAttempts]). The drain repeats until the native side reports it has
  /// caught up. After that the native side signals every new event and
  /// [onPendingSignal] drains again.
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
      // The first round after a redelivery request gets every event still in
      // the native file, so a failed event missing from it is gone for good.
      var resent = false;
      if (_redeliver) {
        // Events that failed are still in the native file but were handed out
        // once already: ask for them again. Nothing is acknowledged by this.
        _redeliver = false;
        resent = true;
        await _service.ackPendingEvents(0, redeliver: true);
      }
      for (var round = 0; round < maxRounds && !_isDisposed(); round++) {
        // The last round makes the native side switch to live events.
        final drain = await _service.drainPendingEvents(
          force: round == maxRounds - 1,
        );
        _marked.addAll(drain.marked);
        if (resent && round == 0) _forgetGone(drain.seqs.toSet());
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
          if (flushed && !_isDisposed()) await _ack(upTo);
        }
        if (drain.ready) break;
      }
    } catch (e, stack) {
      debugPrint(
        'NotificationProvider: Draining queued events failed: $e\n$stack',
      );
    }
  }

  /// Drops what is known about events that the native side no longer has: a
  /// newer post of the same tray key replaces a queued one, and old events
  /// expire. Such an event is never sent again, so it must neither hold back
  /// the ack nor keep the retry timer running.
  void _forgetGone(Set<int> present) {
    _failures.removeWhere((seq, _) => !present.contains(seq));
    _handled.removeWhere((seq) => !present.contains(seq));
    _givenUp.removeWhere((seq) => !present.contains(seq));
    _marked.removeWhere((seq, _) => !present.contains(seq));
    if (_failures.isEmpty) dispose();
  }

  /// Acknowledges up to [upTo], but stops before the first event that failed
  /// and is not given up: acks are by sequence number, so acknowledging a later
  /// event would delete the failed one too.
  Future<void> _ack(int upTo) async {
    int? blocking;
    for (final entry in _failures.entries.toList()) {
      final seq = entry.key;
      if (seq > upTo) continue;
      if (entry.value >= maxAttempts) {
        debugPrint(
          'NotificationProvider: Giving up queued event $seq after '
          '$maxAttempts failed attempts; it is dropped.',
        );
        _failures.remove(seq);
        _givenUp.add(seq);
        final package = _marked[seq];
        if (package != null) {
          // The notification is already gone from the shade, so its text is lost
          // with this event. Acks are by sequence number, so keeping just this
          // line would block every later ack; it is only logged (no text).
          debugPrint(
            'NotificationProvider: LOST the text of queued event $seq from '
            '$package: it was removed from the shade before the app stored it '
            'and could not be stored after $maxAttempts attempts.',
          );
        }
        continue;
      }
      if (blocking == null || seq < blocking) blocking = seq;
    }
    final ackTo = blocking == null ? upTo : blocking - 1;
    if (blocking != null) {
      _redeliver = true;
      _scheduleRetry();
    }
    if (ackTo > 0) await _service.ackPendingEvents(ackTo);
    _handled.removeWhere((seq) => seq <= ackTo);
    _givenUp.removeWhere((seq) => seq <= ackTo);
    _marked.removeWhere((seq, _) => seq <= ackTo);
  }

  /// A failed event is tried again after a pause, not at once, and not only
  /// when the next notification arrives. Each try counts towards [maxAttempts],
  /// so this cannot loop for ever.
  void _scheduleRetry() {
    _retryTimer?.cancel();
    _retryTimer = Timer(_retryDelay, () {
      _retryTimer = null;
      onPendingSignal(const {});
    });
  }
}

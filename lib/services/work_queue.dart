import 'dart:async' show Completer;

/// Runs changes one after another, and tracks writes nobody waits for. A plain
/// collaborator of the provider.
class WorkQueue {
  Future<void> _queue = Future<void>.value();

  /// Writes started without anyone waiting for them (saved lists, the blocked
  /// log). Tracked so a test can wait for them; see [flush].
  final Set<Future<void>> _background = {};

  Future<void> tracked(Future<void> Function() task) {
    late final Future<void> f;
    f = task().whenComplete(() => _background.remove(f));
    _background.add(f);
    return f;
  }

  /// Waits until everything queued so far has run and every background write
  /// has finished.
  Future<void> flush() async {
    while (true) {
      final queue = _queue;
      await queue;
      if (_background.isNotEmpty) await Future.wait(_background.toList());
      if (identical(queue, _queue) && _background.isEmpty) return;
    }
  }

  /// Runs [task] after everything queued before it. The result or error goes to
  /// the caller; the queue itself never breaks. Tasks must not wait on another
  /// queued task.
  Future<T> serial<T>(Future<T> Function() task) {
    final done = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        done.complete(await task());
      } catch (e, stack) {
        done.completeError(e, stack);
      }
    });
    return done.future;
  }
}

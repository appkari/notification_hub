import 'dart:async' show Timer;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MethodChannel;

import '../utils/widget_summary.dart' show WidgetSummary;

/// Sends the home screen widget summary to Android, debounced and only when
/// it changed. No Dart package: the existing MethodChannel is used, and the
/// native side stores the JSON and redraws the widget.
class HomeWidgetSync {
  HomeWidgetSync({
    Future<void> Function(String json)? send,
    this.delay = const Duration(seconds: 2),
    this.maxRetries = 3,
  }) : _send = send ?? _sendOverChannel;

  /// SharedPreferences key of the opt-in "show latest items" setting.
  static const showItemsKey = 'widgetShowItems';

  static const _channel = MethodChannel('notification_capture');

  final Future<void> Function(String json) _send;
  final Duration delay;

  /// How many times in a row a failed send is retried by itself, each wait
  /// twice as long as the one before. After that the summary is only kept and
  /// goes out with the next [schedule] or [flush].
  final int maxRetries;
  int _failures = 0;

  /// Counts [schedule] calls. A send that fails after a newer summary was
  /// scheduled must not bring its older summary back.
  int _generation = 0;
  bool _disposed = false;
  Timer? _timer;
  String? _pending;
  String? _lastSent;

  static Future<void> _sendOverChannel(String json) =>
      _channel.invokeMethod<void>('updateWidget', {'summary': json});

  /// Queues [summary]. The last one queued within [delay] is sent, and only
  /// if it differs from what was sent before.
  void schedule(WidgetSummary summary) {
    if (_disposed) return;
    _pending = summary.encode();
    _generation++;
    _failures = 0;
    _timer?.cancel();
    _timer = Timer(delay, flush);
  }

  /// Sends the queued summary now.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_disposed) return;
    final json = _pending;
    _pending = null;
    final generation = _generation;
    if (json == null || json == _lastSent) return;
    try {
      await _send(json);
      if (generation == _generation) {
        _lastSent = json;
        _failures = 0;
      }
    } catch (e) {
      // Widget is best effort: not available on tests or if the call fails.
      // The summary is kept (unless a newer one came in meanwhile), so it is
      // not lost: stale items must not stay in the widget.
      debugPrint('HomeWidgetSync: could not update widget: $e');
      // A newer summary, or a dispose, makes this one obsolete.
      if (_disposed || generation != _generation) return;
      _pending = json;
      if (_failures < maxRetries && _timer == null) {
        _timer = Timer(delay * (1 << _failures), flush);
      }
      _failures++;
    }
  }

  void dispose() {
    _disposed = true;
    _pending = null;
    _timer?.cancel();
    _timer = null;
  }
}

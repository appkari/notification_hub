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
  }) : _send = send ?? _sendOverChannel;

  /// SharedPreferences key of the opt-in "show latest items" setting.
  static const showItemsKey = 'widgetShowItems';

  static const _channel = MethodChannel('notification_capture');

  final Future<void> Function(String json) _send;
  final Duration delay;
  Timer? _timer;
  String? _pending;
  String? _lastSent;

  static Future<void> _sendOverChannel(String json) =>
      _channel.invokeMethod<void>('updateWidget', {'summary': json});

  /// Queues [summary]. The last one queued within [delay] is sent, and only
  /// if it differs from what was sent before.
  void schedule(WidgetSummary summary) {
    _pending = summary.encode();
    _timer?.cancel();
    _timer = Timer(delay, flush);
  }

  /// Sends the queued summary now.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    final json = _pending;
    _pending = null;
    if (json == null || json == _lastSent) return;
    try {
      await _send(json);
      _lastSent = json;
    } catch (e) {
      // Widget is best effort: not available on tests or if the call fails.
      debugPrint('HomeWidgetSync: could not update widget: $e');
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

import 'dart:ui' show AppLifecycleState;

import 'package:flutter/widgets.dart' show AppLifecycleListener;

/// Listens for the app coming back to the foreground. A plain collaborator of
/// the provider: [start] subscribes once (never after [isDisposed]) and
/// [onResumed] runs on every resume.
class AppLifecycleWatcher {
  AppLifecycleWatcher({
    required bool Function() isDisposed,
    required void Function() onResumed,
  }) : _isDisposed = isDisposed,
       _onResumed = onResumed;

  final bool Function() _isDisposed;
  final void Function() _onResumed;
  AppLifecycleListener? _listener;

  void start() {
    if (_isDisposed() || _listener != null) return;
    _listener = AppLifecycleListener(onStateChange: _onStateChange);
  }

  void _onStateChange(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _onResumed();
  }

  void dispose() => _listener?.dispose();
}

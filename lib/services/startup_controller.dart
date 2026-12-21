import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

import 'capture_control.dart' show CaptureControl;
import 'notification_service.dart' show NotificationService;

/// The start of the app: the order of the steps (subscribe, read settings,
/// start the native side, first load, lifecycle), whether it worked, and the
/// replay of the native queue afterwards. A plain collaborator of the
/// provider; what each step does stays with the provider, reached by callbacks.
class StartupController {
  StartupController({
    required NotificationService service,
    required CaptureControl capture,
    required bool Function() isDisposed,
    required void Function() subscribe,
    required void Function(SharedPreferences prefs) readSettings,
    required Future<void> Function(SharedPreferences prefs) loadQuietHours,
    required Future<void> Function() loadRules,
    required Future<void> Function() loadNotifications,
    required Future<void> Function() loadHistory,
    required void Function() setupLifecycle,
    required void Function() openGate,
    required void Function() onChanged,
    required Future<void> Function() drainNativeQueue,
  }) : _service = service,
       _capture = capture,
       _isDisposed = isDisposed,
       _subscribe = subscribe,
       _readSettings = readSettings,
       _loadQuietHours = loadQuietHours,
       _loadRules = loadRules,
       _loadNotifications = loadNotifications,
       _loadHistory = loadHistory,
       _setupLifecycle = setupLifecycle,
       _openGate = openGate,
       _onChanged = onChanged,
       _drainNativeQueue = drainNativeQueue;

  final NotificationService _service;
  final CaptureControl _capture;
  final bool Function() _isDisposed;
  final void Function() _subscribe;
  final void Function(SharedPreferences prefs) _readSettings;
  final Future<void> Function(SharedPreferences prefs) _loadQuietHours;
  final Future<void> Function() _loadRules;
  final Future<void> Function() _loadNotifications;
  final Future<void> Function() _loadHistory;
  final void Function() _setupLifecycle;
  final void Function() _openGate;
  final void Function() _onChanged;
  final Future<void> Function() _drainNativeQueue;

  bool isInitialized = false;
  String? initError;

  /// Forgets a failed start, before another try.
  void clearError() => initError = null;

  Future<void> initialize() async {
    if (_isDisposed()) return;
    debugPrint('NotificationProvider: Initializing...');
    // Subscribe first, so nothing posted while the rest starts is missed.
    // Events wait in the queue until the first load is done.
    _subscribe();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_isDisposed()) return;
      _readSettings(prefs);
      await _loadQuietHours(prefs);
      await _loadRules();
      if (_isDisposed()) return;
      await _service.initialize();
      if (_isDisposed()) return;
      final hasPermission = await _service.isPermissionGranted();
      if (_isDisposed()) return;
      if (hasPermission && !await _capture.isUserPaused()) {
        await _service.startListening();
      }
      if (_isDisposed()) return;
      await _loadNotifications();
      await _loadHistory();
      if (_isDisposed()) return;
      _setupLifecycle();
      isInitialized = true;
      initError = null;
      debugPrint(
        'NotificationProvider: Initialization complete. isInitialized: $isInitialized',
      );
    } catch (e, stack) {
      debugPrint('NotificationProvider: Initialization failed: $e\n$stack');
      if (_isDisposed()) return;
      isInitialized = true; // Unblock the UI so it doesn't spin forever
      initError = e.toString();
    } finally {
      // The first load is done (or failed): events may be processed now.
      _openGate();
    }
    _onChanged();
    // Replay what the Android side queued while the app was closed, even
    // after a failed start, so the native side learns that Dart is ready.
    // This runs after the gate opened, so the UI is not kept waiting.
    if (!_isDisposed()) await _drainNativeQueue();
  }
}

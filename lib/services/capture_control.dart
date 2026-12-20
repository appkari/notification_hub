import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

import 'notification_service.dart' show NotificationService;

/// Whether capture runs: the user's pause switch, the Android access
/// permission, and starting or stopping the native listener. A plain
/// collaborator of the provider; it reports changes through [onChanged].
class CaptureControl {
  CaptureControl({
    required NotificationService service,
    required bool Function() isDisposed,
    required void Function() onChanged,
  }) : _service = service,
       _isDisposed = isDisposed,
       _onChanged = onChanged;

  final NotificationService _service;
  final bool Function() _isDisposed;
  final void Function() _onChanged;

  /// Set when the user switches capture off in Settings; the app then never
  /// starts listening by itself (launch or resume) until they switch it on.
  static const userPausedKey = 'captureUserPaused';

  Future<bool> isUserPaused() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(userPausedKey) ?? false;
    } catch (e) {
      debugPrint('NotificationProvider: could not read paused flag: $e');
      return false;
    }
  }

  Future<void> setUserPaused(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(userPausedKey, value);
    } catch (e) {
      debugPrint('NotificationProvider: could not save paused flag: $e');
    }
  }

  /// Whether Android currently lets this app read notifications.
  Future<bool> hasNotificationAccess() => _service.isPermissionGranted();

  Future<void> openNotificationSettings() async {
    await _service.openNotificationSettings();
  }

  Future<bool> requestPermission() async {
    final permissionGranted = await _service.requestPermission();
    if (permissionGranted) {
      // Granting access starts capture, so the user's earlier pause is over.
      await setUserPaused(false);
      await _service.startListening();
      _onChanged();
    }
    return permissionGranted;
  }

  Future<void> startListening() async {
    await setUserPaused(false);
    await _service.startListening();
    _onChanged();
  }

  Future<void> stopListening() async {
    await setUserPaused(true);
    await _service.stopListening();
    _onChanged();
  }

  /// Starts the listener when access was granted while the app was away, and
  /// stops it when access was taken away.
  Future<void> recheckPermissionOnResume() async {
    final hasPermission = await _service.isPermissionGranted();
    if (_isDisposed()) return;
    if (hasPermission && !_service.isListening && !await isUserPaused()) {
      debugPrint(
        'NotificationProvider: Permission granted on resume, starting listener.',
      );
      await _service.startListening();
      _onChanged();
    } else if (!hasPermission && _service.isListening) {
      debugPrint(
        'NotificationProvider: Permission revoked on resume, stopping listener.',
      );
      await _service.stopListening();
      _onChanged();
    }
  }
}

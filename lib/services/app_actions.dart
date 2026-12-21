import 'package:flutter/foundation.dart' show debugPrint;

import 'notification_service.dart' show NotificationService;

/// Calls that hand the user to another app or screen, and the test
/// notification. A plain collaborator of the provider.
class AppActions {
  AppActions({
    required NotificationService service,
    required Future<void> Function() unpauseCapture,
  }) : _service = service,
       _unpauseCapture = unpauseCapture;

  final NotificationService _service;
  final Future<void> Function() _unpauseCapture;

  Future<bool> launchApp(String packageName) async {
    return await _service.launchApp(packageName);
  }

  Future<bool> openAppInfo(String packageName) async {
    return await _service.openAppInfo(packageName);
  }

  Future<bool> openAppNotificationSettings(String packageName) async {
    return await _service.openAppNotificationSettings(packageName);
  }

  Future<bool> openChannelNotificationSettings({
    required String packageName,
    required String channelId,
  }) async {
    return await _service.openChannelNotificationSettings(
      packageName: packageName,
      channelId: channelId,
    );
  }

  Future<bool> executeNotificationAction(String? key) async {
    return await _service.executeNotificationAction(key);
  }

  /// Un-pauses capture, starts listening and posts a test notification.
  Future<void> sendTestNotification({
    required String title,
    required String body,
  }) async {
    debugPrint('NotificationProvider: Sending test notification...');
    try {
      await _unpauseCapture();
      await _service.startListening();
      await _service.sendTestNotification(title: title, body: body);
      debugPrint('NotificationProvider: Test notification sent successfully.');
    } catch (e) {
      debugPrint('NotificationProvider: Error sending test notification: $e');
      rethrow;
    }
  }
}

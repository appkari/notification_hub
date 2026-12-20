import 'package:notihub/services/notification_service.dart'
    show NotificationService;

/// A [NotificationService] that logs the calls the collaborator tests use.
/// Anything else throws.
class LoggingService implements NotificationService {
  LoggingService(this.log);

  final List<String> log;
  Set<String> apps = {'a.app'};
  Set<String> channelKeys = {'a.app|c1'};
  Object? startError;

  @override
  Future<Set<String>> getExcludedApps() async {
    log.add('getExcludedApps');
    return apps;
  }

  @override
  Future<bool> isAppExcluded(String packageName) async {
    log.add('isAppExcluded $packageName');
    return apps.contains(packageName);
  }

  @override
  Future<void> includeApp(String packageName) async {
    log.add('includeApp $packageName');
  }

  @override
  Future<Set<String>> getExcludedChannelKeys() async {
    log.add('getExcludedChannelKeys');
    return channelKeys;
  }

  @override
  Future<bool> isChannelExcluded(String packageName, String channelId) async {
    log.add('isChannelExcluded $packageName $channelId');
    return channelKeys.contains('$packageName|$channelId');
  }

  @override
  Future<void> includeChannel(String packageName, String channelId) async {
    log.add('includeChannel $packageName $channelId');
  }

  @override
  Future<void> excludeChannel(String packageName, String channelId) async {
    log.add('excludeChannel $packageName $channelId');
  }

  @override
  void setRemoveIfSourceAppRemoves(bool value) {
    log.add('setRemoveIfSourceAppRemoves $value');
  }

  @override
  Future<bool> launchApp(String packageName) async {
    log.add('launchApp $packageName');
    return true;
  }

  @override
  Future<bool> openAppInfo(String packageName) async {
    log.add('openAppInfo $packageName');
    return false;
  }

  @override
  Future<bool> openAppNotificationSettings(String packageName) async {
    log.add('openAppNotificationSettings $packageName');
    return true;
  }

  @override
  Future<bool> openChannelNotificationSettings({
    required String packageName,
    required String channelId,
  }) async {
    log.add('openChannelNotificationSettings $packageName $channelId');
    return false;
  }

  @override
  Future<bool> executeNotificationAction(String? key) async {
    log.add('executeNotificationAction $key');
    return key != null;
  }

  @override
  Future<void> startListening() async {
    log.add('startListening');
    if (startError != null) throw startError!;
  }

  @override
  Future<void> sendTestNotification({
    String title = 'Test Notification',
    String body = 'This is a test notification',
  }) async {
    log.add('sendTest $title|$body');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

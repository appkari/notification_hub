import 'notification_service.dart' show NotificationService;

/// Which apps and channels are left out of capture, and the source-app
/// removal switch. A plain collaborator of the provider; it reports changes
/// through [onChanged] and clears a channel's rows through [clearChannel].
class ExclusionControl {
  ExclusionControl({
    required NotificationService service,
    required Future<void> Function({
      required String packageName,
      required String channelId,
    })
    clearChannel,
    required void Function() onChanged,
  }) : _service = service,
       _clearChannel = clearChannel,
       _onChanged = onChanged;

  final NotificationService _service;
  final Future<void> Function({
    required String packageName,
    required String channelId,
  })
  _clearChannel;
  final void Function() _onChanged;

  Future<Set<String>> excludedApps() async {
    return await _service.getExcludedApps();
  }

  Future<bool> isAppExcluded(String packageName) async {
    return await _service.isAppExcluded(packageName);
  }

  Future<void> includeApp(String packageName) async {
    await _service.includeApp(packageName);
    _onChanged();
  }

  Future<Set<String>> excludedChannelKeys() async {
    return await _service.getExcludedChannelKeys();
  }

  Future<bool> isChannelExcluded(String packageName, String channelId) async {
    return await _service.isChannelExcluded(packageName, channelId);
  }

  /// Turning a channel off also clears its rows.
  Future<void> setChannelEnabled({
    required String packageName,
    required String channelId,
    required bool enabled,
  }) async {
    if (enabled) {
      await _service.includeChannel(packageName, channelId);
    } else {
      await _service.excludeChannel(packageName, channelId);
      await _clearChannel(packageName: packageName, channelId: channelId);
    }
    _onChanged();
  }

  void setRemoveIfSourceAppRemoves(bool value) {
    _service.setRemoveIfSourceAppRemoves(value);
    _onChanged();
  }
}

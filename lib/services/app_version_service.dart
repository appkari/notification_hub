import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart' show debugPrint;

/// The installed app's version name and build number.
class AppVersion {
  final String name;
  final int code;

  const AppVersion(this.name, this.code);

  /// For example "1.4.8 (25)".
  String get display => '$name ($code)';
}

/// Reads the raw version map from the platform. Tests replace it.
typedef AppVersionReader = Future<Map<Object?, Object?>?> Function();

const MethodChannel _versionChannel = MethodChannel('notification_capture');

Future<Map<Object?, Object?>?> _nativeVersionReader() =>
    _versionChannel.invokeMethod<Map<Object?, Object?>>('getAppVersion');

/// Asks the Android side for versionName and versionCode, so no plugin is
/// needed. Any failure gives null and the caller shows no version.
class AppVersionService {
  final AppVersionReader _reader;

  AppVersionService({AppVersionReader? reader})
    : _reader = reader ?? _nativeVersionReader;

  static final AppVersionService instance = AppVersionService();

  Future<AppVersion?> read() async {
    try {
      final map = await _reader();
      final name = map?['versionName'];
      final code = map?['versionCode'];
      if (name is! String || name.isEmpty || code is! num) return null;
      return AppVersion(name, code.toInt());
    } catch (e) {
      debugPrint('Could not read the app version: $e');
      return null;
    }
  }
}

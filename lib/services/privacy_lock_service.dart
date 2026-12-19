import 'dart:async';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:local_auth/local_auth.dart' show LocalAuthentication;
import 'package:material_ui/material_ui.dart' show ChangeNotifier, debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

/// The part of `local_auth` the app uses, so tests can fake it.
abstract class LockAuthenticator {
  /// True when the device has a secure lock screen or biometrics at all.
  Future<bool> isSupported();

  /// True only when the user proved who they are. False when they cancelled.
  /// May throw; callers treat that as "not authenticated".
  Future<bool> authenticate(String reason);
}

/// Biometrics with the device PIN/pattern/password as fallback.
class LocalAuthAuthenticator implements LockAuthenticator {
  final LocalAuthentication _auth;

  LocalAuthAuthenticator([LocalAuthentication? auth])
    : _auth = auth ?? LocalAuthentication();

  @override
  Future<bool> isSupported() => _auth.isDeviceSupported();

  @override
  Future<bool> authenticate(String reason) =>
      _auth.authenticate(localizedReason: reason, biometricOnly: false);
}

/// Turns Android's FLAG_SECURE on or off for the window.
typedef SecureWindowSetter = Future<void> Function(bool secure);

const MethodChannel _windowChannel = MethodChannel('notification_capture');

Future<void> setSecureWindowNative(bool secure) async {
  try {
    await _windowChannel.invokeMethod<void>('setSecureWindow', {
      'secure': secure,
    });
  } catch (e) {
    // Not fatal: the in-app lock still works without the recents blanking.
    debugPrint('PrivacyController: could not set secure window: $e');
  }
}

enum LockToggleResult { enabled, disabled, unsupported, authFailed, saveFailed }

/// Biometric app lock and "hide message text", with their settings.
///
/// Fail safe by design: the unlocked state lives only in memory, so a new
/// process always starts locked. A failed or erroring authentication leaves
/// the app locked, and nothing here unlocks without a successful result.
class PrivacyController extends ChangeNotifier {
  static const lockEnabledKey = 'privacy_lock_enabled';
  static const graceSecondsKey = 'privacy_lock_grace_seconds';
  static const hideTextKey = 'privacy_hide_message_text';

  /// Grace periods offered in Settings, in seconds.
  static const graceOptions = [0, 60, 300];
  static const defaultGraceSeconds = 60;

  final LockAuthenticator _authenticator;
  final SecureWindowSetter _setSecure;
  final Duration Function() _uptime;

  bool _ready = false;
  bool _locked = true;
  bool _lockEnabled = false;
  bool _hideText = false;
  int _graceSeconds = defaultGraceSeconds;
  bool _authenticating = false;
  bool _lastAuthFailed = false;
  int _lockEpoch = 0;
  Duration? _pausedAt;
  final Set<String> _revealed = {};

  PrivacyController({
    required LockAuthenticator authenticator,
    SecureWindowSetter? setSecureWindow,
    Duration Function()? uptime,
    Future<SharedPreferences> Function()? preferences,
  }) : _authenticator = authenticator,
       _setSecure = setSecureWindow ?? setSecureWindowNative,
       _uptime = uptime ?? _defaultUptime(),
       _preferences = preferences ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _preferences;

  static Duration Function() _defaultUptime() {
    // A Stopwatch is monotonic and may not advance while the device sleeps,
    // so also measure wall-clock time and use whichever is larger. That can
    // only make the app lock sooner, never later.
    final watch = Stopwatch()..start();
    final started = DateTime.now();
    return () {
      final wall = DateTime.now().difference(started);
      return wall > watch.elapsed ? wall : watch.elapsed;
    };
  }

  /// False until the settings were read; the app shows nothing before that.
  bool get ready => _ready;
  bool get locked => _locked;
  bool get lockEnabled => _lockEnabled;
  bool get hideText => _hideText;
  int get graceSeconds => _graceSeconds;
  bool get authenticating => _authenticating;

  /// The last unlock attempt did not succeed (cancelled or errored).
  bool get lastAuthFailed => _lastAuthFailed;

  /// Increases each time the app locks, so the UI prompts once per lock.
  int get lockEpoch => _lockEpoch;

  Future<void> load() async {
    try {
      final prefs = await _preferences();
      _lockEnabled = prefs.getBool(lockEnabledKey) ?? false;
      _hideText = prefs.getBool(hideTextKey) ?? false;
      final grace = prefs.getInt(graceSecondsKey);
      _graceSeconds =
          graceOptions.contains(grace) ? grace! : defaultGraceSeconds;
    } catch (e) {
      // Cannot tell whether the user wanted a lock: assume yes.
      debugPrint('PrivacyController: could not read settings: $e');
      _lockEnabled = true;
    }
    _locked = _lockEnabled;
    _lockEpoch++;
    _ready = true;
    notifyListeners();
    unawaited(_setSecure(_lockEnabled));
  }

  /// True when the value was stored.
  Future<bool> _put(Future<bool> Function(SharedPreferences p) write) async {
    try {
      return await write(await _preferences());
    } catch (e) {
      debugPrint('PrivacyController: could not save setting: $e');
      return false;
    }
  }

  /// Turns the lock on or off. Turning it on needs a device lock screen and a
  /// successful authentication, so the user cannot lock themselves out.
  Future<LockToggleResult> setLockEnabled(bool enable) async {
    if (!enable) {
      _lockEnabled = false;
      _locked = false;
      _pausedAt = null;
      await _put((p) => p.setBool(lockEnabledKey, false));
      unawaited(_setSecure(false));
      notifyListeners();
      return LockToggleResult.disabled;
    }
    bool supported;
    try {
      supported = await _authenticator.isSupported();
    } catch (_) {
      supported = false;
    }
    if (!supported) return LockToggleResult.unsupported;
    if (!await _runAuth('Confirm it is you to turn on the app lock')) {
      return LockToggleResult.authFailed;
    }
    // If the choice cannot be stored the next start would be unlocked while
    // the switch said "on", so it stays off and the user is told.
    if (!await _put((p) => p.setBool(lockEnabledKey, true))) {
      return LockToggleResult.saveFailed;
    }
    _lockEnabled = true;
    _locked = false;
    unawaited(_setSecure(true));
    notifyListeners();
    return LockToggleResult.enabled;
  }

  Future<void> setGraceSeconds(int seconds) async {
    if (!graceOptions.contains(seconds)) return;
    _graceSeconds = seconds;
    await _put((p) => p.setInt(graceSecondsKey, seconds));
    notifyListeners();
  }

  Future<void> setHideText(bool hide) async {
    _hideText = hide;
    _revealed.clear();
    await _put((p) => p.setBool(hideTextKey, hide));
    notifyListeners();
  }

  /// Runs the authenticator; any exception counts as not authenticated.
  Future<bool> _runAuth(String reason) async {
    if (_authenticating) return false;
    _authenticating = true;
    notifyListeners(); // lets the lock screen show that a prompt is up
    var ok = false;
    try {
      ok = await _authenticator.authenticate(reason) == true;
    } catch (e) {
      debugPrint('PrivacyController: authentication error: $e');
    } finally {
      _authenticating = false;
    }
    _lastAuthFailed = !ok;
    return ok;
  }

  /// Asks the user to authenticate; unlocks only on success.
  Future<void> unlock() async {
    if (!_locked || _authenticating) return;
    final ok = await _runAuth('Unlock Notification Hub');
    if (ok && _lockEnabled) _locked = false;
    notifyListeners();
  }

  void _lock() {
    if (!_lockEnabled || _locked) return;
    _locked = true;
    _lastAuthFailed = false;
    _lockEpoch++;
    _revealed.clear();
    notifyListeners();
  }

  /// The app went to the background (or is being closed).
  void onPaused() {
    if (_authenticating) return; // the system prompt pauses us too
    _pausedAt ??= _uptime();
    if (_lockEnabled && _graceSeconds == 0) _lock();
  }

  /// The app came back to the foreground.
  void onResumed() {
    final since = _pausedAt;
    _pausedAt = null;
    if (_authenticating || since == null || !_lockEnabled) return;
    if (_uptime() - since >= Duration(seconds: _graceSeconds)) _lock();
  }

  bool isMasked(String key) => _hideText && !_revealed.contains(key);

  void reveal(String key) {
    if (_revealed.add(key)) notifyListeners();
  }
}

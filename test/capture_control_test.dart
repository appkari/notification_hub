import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/capture_control.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/recording_service.dart';

class _Rig {
  _Rig() {
    service = RecordingService(log);
    control = CaptureControl(
      service: service,
      isDisposed: () => disposed,
      onChanged: () => log.add('changed'),
    );
  }

  final log = <String>[];
  late final RecordingService service;
  late final CaptureControl control;
  bool disposed = false;
}

Future<bool?> storedPause() async =>
    (await SharedPreferences.getInstance()).getBool('captureUserPaused');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'the pause flag defaults to false and round-trips under its key',
    () async {
      final r = _Rig();
      expect(await r.control.isUserPaused(), isFalse);
      await r.control.setUserPaused(true);
      expect(await storedPause(), isTrue);
      expect(await r.control.isUserPaused(), isTrue);
      await r.control.setUserPaused(false);
      expect(await r.control.isUserPaused(), isFalse);
    },
  );

  test('access check and settings pass straight to the service', () async {
    final r = _Rig();
    r.service.granted = false;
    expect(await r.control.hasNotificationAccess(), isFalse);
    await r.control.openNotificationSettings();
    expect(r.log, [
      'service.isPermissionGranted',
      'service.openNotificationSettings',
    ]);
  });

  test('startListening clears the pause, starts, then notifies', () async {
    SharedPreferences.setMockInitialValues({'captureUserPaused': true});
    final r = _Rig();
    await r.control.startListening();
    expect(await storedPause(), isFalse);
    expect(r.log, ['service.startListening', 'changed']);
  });

  test('stopListening sets the pause, stops, then notifies', () async {
    final r = _Rig();
    r.service.listening = true;
    await r.control.stopListening();
    expect(await storedPause(), isTrue);
    expect(r.log, ['service.stopListening', 'changed']);
  });

  test('a granted request ends the pause, starts and notifies', () async {
    SharedPreferences.setMockInitialValues({'captureUserPaused': true});
    final r = _Rig();
    expect(await r.control.requestPermission(), isTrue);
    expect(await storedPause(), isFalse);
    expect(r.log, [
      'service.requestPermission',
      'service.startListening',
      'changed',
    ]);
  });

  test('a refused request changes nothing', () async {
    SharedPreferences.setMockInitialValues({'captureUserPaused': true});
    final r = _Rig()..service.permissionResult = false;
    expect(await r.control.requestPermission(), isFalse);
    expect(await storedPause(), isTrue);
    expect(r.log, ['service.requestPermission']);
  });

  group('resume recheck', () {
    test('starts the listener when access came back', () async {
      final r = _Rig();
      await r.control.recheckPermissionOnResume();
      expect(r.log, [
        'service.isPermissionGranted',
        'service.startListening',
        'changed',
      ]);
    });

    test('does not start when the user paused capture', () async {
      SharedPreferences.setMockInitialValues({'captureUserPaused': true});
      final r = _Rig();
      await r.control.recheckPermissionOnResume();
      expect(r.log, ['service.isPermissionGranted']);
    });

    test('does nothing when already listening with access', () async {
      final r = _Rig()..service.listening = true;
      await r.control.recheckPermissionOnResume();
      expect(r.log, ['service.isPermissionGranted']);
    });

    test('stops the listener when access was revoked', () async {
      final r =
          _Rig()
            ..service.granted = false
            ..service.listening = true;
      await r.control.recheckPermissionOnResume();
      expect(r.log, [
        'service.isPermissionGranted',
        'service.stopListening',
        'changed',
      ]);
    });

    test('does nothing without access and without a listener', () async {
      final r = _Rig()..service.granted = false;
      await r.control.recheckPermissionOnResume();
      expect(r.log, ['service.isPermissionGranted']);
    });

    test('does nothing when disposed during the permission check', () async {
      final r = _Rig()..service.granted = false;
      r.service.listening = true;
      final run = r.control.recheckPermissionOnResume();
      r.disposed = true;
      await run;
      expect(r.log, ['service.isPermissionGranted']);
    });
  });
}

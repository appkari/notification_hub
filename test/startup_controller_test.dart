import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/capture_control.dart';
import 'package:notihub/services/startup_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/recording_service.dart';

class _Rig {
  _Rig() {
    service = RecordingService(log);
    final capture = CaptureControl(
      service: service,
      isDisposed: () => disposed,
      onChanged: () => log.add('capture.changed'),
    );
    startup = StartupController(
      service: service,
      capture: capture,
      isDisposed: () => disposed,
      subscribe: () => log.add('subscribe'),
      readSettings: (prefs) {
        log.add('readSettings');
        seenPrefs = prefs;
        if (disposeAfterSettings) disposed = true;
      },
      loadQuietHours: (prefs) async {
        log.add('quiet');
        if (identical(prefs, seenPrefs) == false) log.add('quiet: other prefs');
      },
      loadRules: () async => log.add('rules'),
      loadNotifications: () async => log.add('loadNotifications'),
      loadHistory: () async {
        log.add('loadHistory');
        if (disposeInHistory) disposed = true;
        if (historyError != null) throw historyError!;
      },
      setupLifecycle: () => log.add('lifecycle'),
      openGate: () => log.add('gate'),
      onChanged: () {
        log.add('changed');
        if (disposeOnChanged) disposed = true;
      },
      drainNativeQueue: () async => log.add('drain'),
    );
  }

  final log = <String>[];
  late final RecordingService service;
  late final StartupController startup;
  bool disposed = false;
  bool disposeAfterSettings = false;
  bool disposeInHistory = false;
  bool disposeOnChanged = false;
  Object? historyError;
  SharedPreferences? seenPrefs;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('runs the steps in order, opens the gate, then drains', () async {
    final r = _Rig();
    await r.startup.initialize();
    expect(r.log, [
      'subscribe',
      'readSettings',
      'quiet',
      'rules',
      'service.initialize',
      'service.isPermissionGranted',
      'service.startListening',
      'loadNotifications',
      'loadHistory',
      'lifecycle',
      'gate',
      'changed',
      'drain',
    ]);
    expect(r.startup.isInitialized, isTrue);
    expect(r.startup.initError, isNull);
  });

  test('subscribes before anything is awaited', () {
    final r = _Rig();
    r.startup.initialize();
    expect(r.log, ['subscribe']);
  });

  test('a paused user is not started', () async {
    SharedPreferences.setMockInitialValues({'captureUserPaused': true});
    final r = _Rig();
    await r.startup.initialize();
    expect(r.log, isNot(contains('service.startListening')));
    expect(r.log, contains('loadNotifications'));
  });

  test('without access the listener is not started', () async {
    final r = _Rig()..service.granted = false;
    await r.startup.initialize();
    expect(r.log, isNot(contains('service.startListening')));
    expect(r.startup.initError, isNull);
  });

  test(
    'a failed step sets the error, opens the gate and still drains',
    () async {
      final r = _Rig()..service.initializeError = StateError('boom');
      await r.startup.initialize();
      expect(r.startup.isInitialized, isTrue);
      expect(r.startup.initError, 'Bad state: boom');
      expect(r.log.skipWhile((e) => e != 'service.initialize').toList(), [
        'service.initialize',
        'gate',
        'changed',
        'drain',
      ]);
    },
  );

  test('retry after a failure starts again and clears the error', () async {
    final r = _Rig()..historyError = StateError('db');
    await r.startup.initialize();
    expect(r.startup.initError, 'Bad state: db');
    expect(r.log, isNot(contains('lifecycle')));
    r.historyError = null;
    r.startup.clearError();
    expect(r.startup.initError, isNull);
    r.log.clear();
    await r.startup.initialize();
    expect(r.startup.initError, isNull);
    expect(r.log, contains('lifecycle'));
    expect(r.log.first, 'subscribe');
  });

  test('a disposed provider does not start', () async {
    final r = _Rig()..disposed = true;
    await r.startup.initialize();
    expect(r.log, isEmpty);
    expect(r.startup.isInitialized, isFalse);
  });

  test(
    'disposal during the start stops it, but the gate still opens',
    () async {
      final r = _Rig()..disposeAfterSettings = true;
      await r.startup.initialize();
      expect(r.log, ['subscribe', 'readSettings', 'quiet', 'rules', 'gate']);
      expect(r.startup.isInitialized, isFalse);
    },
  );

  test('a failure after disposal sets no error and does not drain', () async {
    final r =
        _Rig()
          ..historyError = StateError('late')
          ..disposeInHistory = true;
    await r.startup.initialize();
    expect(r.startup.initError, isNull);
    expect(r.startup.isInitialized, isFalse);
    expect(r.log.last, 'gate');
  });

  test(
    'a provider disposed by the final notification does not drain',
    () async {
      final r = _Rig()..disposeOnChanged = true;
      await r.startup.initialize();
      expect(r.log.last, 'changed');
    },
  );
}

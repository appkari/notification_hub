import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/services/privacy_lock_service.dart';
import 'package:notihub/utils/message_masking.dart';
import 'package:notihub/utils/notification_selection.dart'
    show NotificationSelection;
import 'package:notihub/widgets/home/notification_item_widget.dart';
import 'package:notihub/widgets/privacy/privacy_lock_gate.dart';
import 'package:notihub/widgets/privacy/privacy_settings_section.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_provider_test.dart' show FakeNotificationProvider;

/// Preferences whose writes all fail.
class _FailingPrefs implements SharedPreferences {
  @override
  Future<bool> setBool(String key, bool value) async => false;
  @override
  bool? getBool(String key) => null;
  @override
  int? getInt(String key) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeAuth implements LockAuthenticator {
  bool supported = true;
  Object? error;
  bool result = true;
  int calls = 0;
  Future<bool>? gate;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<bool> authenticate(String reason) async {
    calls++;
    if (gate != null) await gate;
    if (error != null) throw error!;
    return result;
  }
}

class Clock {
  Duration now = Duration.zero;
  Duration call() => now;
}

Future<PrivacyController> make(
  FakeAuth auth,
  Clock clock, {
  Map<String, Object> prefs = const {},
  List<bool>? secure,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final c = PrivacyController(
    authenticator: auth,
    uptime: clock.call,
    setSecureWindow: (s) async => secure?.add(s),
  );
  await c.load();
  return c;
}

AppNotification note({String body = 'Your OTP is 123456'}) => AppNotification(
  id: '1',
  packageName: 'bank.app',
  appName: 'Bank',
  title: 'Bank',
  body: body,
  timestamp: DateTime(2026, 1, 1, 12),
);

void main() {
  group('maskMessageBody', () {
    test('replaces text, keeps empty empty', () {
      expect(maskMessageBody('secret 1234'), kHiddenBodyPlaceholder);
      expect(maskMessageBody(''), '');
      expect(kHiddenBodyPlaceholder.contains('1234'), isFalse);
    });
  });

  group('PrivacyController', () {
    test('defaults: lock off, hide off, not locked', () async {
      final c = await make(FakeAuth(), Clock());
      expect(c.ready, isTrue);
      expect(c.lockEnabled, isFalse);
      expect(c.hideText, isFalse);
      expect(c.locked, isFalse);
    });

    test(
      'cold start is locked when enabled, stays locked on failure',
      () async {
        final auth = FakeAuth()..result = false;
        final secure = <bool>[];
        final c = await make(
          auth,
          Clock(),
          prefs: {PrivacyController.lockEnabledKey: true},
          secure: secure,
        );
        expect(c.locked, isTrue);
        expect(secure, [true]);
        await c.unlock();
        expect(c.locked, isTrue);
        expect(c.lastAuthFailed, isTrue);
      },
    );

    test('authentication error keeps it locked', () async {
      final auth = FakeAuth()..error = StateError('boom');
      final c = await make(
        auth,
        Clock(),
        prefs: {PrivacyController.lockEnabledKey: true},
      );
      await c.unlock();
      expect(c.locked, isTrue);
      expect(c.lastAuthFailed, isTrue);
      auth.error = null;
      await c.unlock();
      expect(c.locked, isFalse);
    });

    test(
      'unlock state is not persisted: a new controller starts locked',
      () async {
        final auth = FakeAuth();
        final c = await make(
          auth,
          Clock(),
          prefs: {PrivacyController.lockEnabledKey: true},
        );
        await c.unlock();
        expect(c.locked, isFalse);
        final again = PrivacyController(
          authenticator: auth,
          setSecureWindow: (_) async {},
        );
        await again.load();
        expect(again.locked, isTrue);
      },
    );

    test('grace period', () async {
      final clock = Clock();
      final c = await make(
        FakeAuth(),
        clock,
        prefs: {PrivacyController.lockEnabledKey: true},
      );
      await c.unlock();
      c.onPaused();
      clock.now = const Duration(seconds: 30);
      c.onResumed();
      expect(c.locked, isFalse);
      c.onPaused();
      clock.now += const Duration(seconds: 61);
      c.onResumed();
      expect(c.locked, isTrue);
    });

    test('immediately locks at pause', () async {
      final c = await make(
        FakeAuth(),
        Clock(),
        prefs: {
          PrivacyController.lockEnabledKey: true,
          PrivacyController.graceSecondsKey: 0,
        },
      );
      await c.unlock();
      c.onPaused();
      expect(c.locked, isTrue);
    });

    test('pauses during the system prompt do not lock', () async {
      final auth = FakeAuth();
      final c = await make(
        auth,
        Clock(),
        prefs: {
          PrivacyController.lockEnabledKey: true,
          PrivacyController.graceSecondsKey: 0,
        },
      );
      final gate = Future<bool>.value(true);
      auth.gate = gate;
      final f = c.unlock();
      c.onPaused();
      c.onResumed();
      await f;
      expect(c.locked, isFalse);
    });

    test('toggle on refuses without a device lock screen', () async {
      final auth = FakeAuth()..supported = false;
      final c = await make(auth, Clock());
      expect(await c.setLockEnabled(true), LockToggleResult.unsupported);
      expect(c.lockEnabled, isFalse);
      expect(auth.calls, 0);
    });

    test('toggle on needs successful authentication and persists', () async {
      final auth = FakeAuth()..result = false;
      final c = await make(auth, Clock());
      expect(await c.setLockEnabled(true), LockToggleResult.authFailed);
      expect(c.lockEnabled, isFalse);
      auth.result = true;
      expect(await c.setLockEnabled(true), LockToggleResult.enabled);
      expect(c.lockEnabled, isTrue);
      expect(c.locked, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrivacyController.lockEnabledKey), isTrue);
      expect(await c.setLockEnabled(false), LockToggleResult.disabled);
      expect(prefs.getBool(PrivacyController.lockEnabledKey), isFalse);
    });

    test('hide text and per-item reveal', () async {
      final c = await make(FakeAuth(), Clock());
      expect(c.isMasked('a:1'), isFalse);
      await c.setHideText(true);
      expect(c.isMasked('a:1'), isTrue);
      c.reveal('a:1');
      expect(c.isMasked('a:1'), isFalse);
      expect(c.isMasked('a:2'), isTrue);
      await c.setHideText(false);
      await c.setHideText(true);
      expect(c.isMasked('a:1'), isTrue);
    });

    test('locking forgets reveals', () async {
      final c = await make(
        FakeAuth(),
        Clock(),
        prefs: {
          PrivacyController.lockEnabledKey: true,
          PrivacyController.hideTextKey: true,
          PrivacyController.graceSecondsKey: 0,
        },
      );
      await c.unlock();
      c.reveal('a:1');
      c.onPaused();
      await c.unlock();
      expect(c.isMasked('a:1'), isTrue);
    });
  });

  group('widgets', () {
    Widget host(PrivacyController c, Widget child) =>
        ChangeNotifierProvider<NotificationProvider>.value(
          value: FakeNotificationProvider(isListening: false),
          child: MaterialApp(
            builder:
                (context, app) => PrivacyLockGate(controller: c, child: app!),
            home: Scaffold(body: child),
          ),
        );

    testWidgets('gate hides the app while locked and prompts once', (t) async {
      final auth = FakeAuth()..result = false;
      final c = await make(
        auth,
        Clock(),
        prefs: {PrivacyController.lockEnabledKey: true},
      );
      await t.pumpWidget(host(c, const Text('SECRET LIST')));
      await t.pump();
      expect(find.text('SECRET LIST'), findsNothing);
      expect(find.text('Notification Hub is locked'), findsOneWidget);
      expect(auth.calls, 1);
      await t.pump();
      expect(auth.calls, 1, reason: 'no retry loop');

      auth.result = true;
      await t.tap(find.text('Unlock'));
      await t.pump();
      expect(find.text('SECRET LIST'), findsOneWidget);
      expect(find.text('Notification Hub is locked'), findsNothing);
    });

    testWidgets('lifecycle pause with immediate grace relocks', (t) async {
      final auth = FakeAuth();
      final c = await make(
        auth,
        Clock(),
        prefs: {
          PrivacyController.lockEnabledKey: true,
          PrivacyController.graceSecondsKey: 0,
        },
      );
      await t.pumpWidget(host(c, const Text('SECRET LIST')));
      await t.pump();
      expect(find.text('SECRET LIST'), findsOneWidget);
      expect(c.locked, isFalse);
      auth.result = false;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(c.locked, isTrue);
      // Frames are off while paused; the lock must already be in place when
      // the app is shown again.
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      expect(c.locked, isTrue);
      expect(find.text('SECRET LIST'), findsNothing);
    });

    testWidgets('list masks body, tap reveals one item', (t) async {
      final c = await make(
        FakeAuth(),
        Clock(),
        prefs: {PrivacyController.hideTextKey: true},
      );
      await t.pumpWidget(
        host(
          c,
          Column(
            children: [
              NotificationItemWidget(notification: note()),
              NotificationItemWidget(
                notification: AppNotification(
                  id: '2',
                  packageName: 'bank.app',
                  appName: 'Bank',
                  title: 'Bank',
                  body: 'Second 999999',
                  timestamp: DateTime(2026, 1, 1, 12),
                ),
              ),
            ],
          ),
        ),
      );
      await t.pump();
      expect(find.text('Your OTP is 123456'), findsNothing);
      expect(find.text(kHiddenBodyPlaceholder), findsNWidgets(2));
      await t.tap(find.text(kHiddenBodyPlaceholder).first);
      await t.pump();
      expect(find.text('Your OTP is 123456'), findsOneWidget);
      expect(find.text('Second 999999'), findsNothing);
    });

    testWidgets('without a controller nothing is masked', (t) async {
      await t.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: FakeNotificationProvider(isListening: false),
          child: MaterialApp(
            home: Scaffold(body: NotificationItemWidget(notification: note())),
          ),
        ),
      );
      expect(find.text('Your OTP is 123456'), findsOneWidget);
    });

    testWidgets('settings section: unsupported device shows reason', (t) async {
      final auth = FakeAuth()..supported = false;
      final c = await make(auth, Clock());
      await t.pumpWidget(
        host(c, const SingleChildScrollView(child: PrivacySettingsSection())),
      );
      await t.pump();
      await t.tap(find.text('Lock app with biometrics / device credential'));
      await t.pump();
      await t.pump();
      expect(find.textContaining('Set a screen lock'), findsOneWidget);
      expect(c.lockEnabled, isFalse);
      await t.tap(find.text('Hide message text'));
      await t.pump();
      expect(c.hideText, isTrue);
    });

    testWidgets('tap on a masked body while selecting selects, not reveals', (
      t,
    ) async {
      final c = await make(
        FakeAuth(),
        Clock(),
        prefs: {PrivacyController.hideTextKey: true},
      );
      final selection = NotificationSelection();
      final n = note();
      selection.toggle(
        AppNotification(
          id: '9',
          packageName: 'other.app',
          appName: 'Other',
          title: 'Other',
          body: 'x',
          timestamp: DateTime(2026, 1, 1, 12),
        ),
      );
      await t.pumpWidget(
        host(c, NotificationItemWidget(notification: n, selection: selection)),
      );
      await t.pump();
      await t.tap(find.text(kHiddenBodyPlaceholder));
      await t.pump();
      expect(find.text('Your OTP is 123456'), findsNothing);
      expect(selection.contains(n.packageName, n.id), isTrue);
    });

    test(
      'turning the lock on fails cleanly when the setting cannot be saved',
      () async {
        final c = PrivacyController(
          authenticator: FakeAuth(),
          uptime: Clock().call,
          setSecureWindow: (_) async {},
          preferences: () async => _FailingPrefs(),
        );
        await c.load();
        final r = await c.setLockEnabled(true);
        expect(r, LockToggleResult.saveFailed);
        expect(c.lockEnabled, isFalse);
      },
    );
  });
}

import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/app_lifecycle_watcher.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late int resumed;
  late bool disposed;
  late AppLifecycleWatcher watcher;

  void send(AppLifecycleState s) => binding.handleAppLifecycleStateChanged(s);

  setUp(() {
    send(AppLifecycleState.resumed);
    resumed = 0;
    disposed = false;
    watcher = AppLifecycleWatcher(
      isDisposed: () => disposed,
      onResumed: () => resumed++,
    );
  });

  tearDown(() => watcher.dispose());

  test('nothing happens before start', () {
    send(AppLifecycleState.inactive);
    send(AppLifecycleState.resumed);
    expect(resumed, 0);
  });

  test('every resume after start calls onResumed', () {
    watcher.start();
    send(AppLifecycleState.inactive);
    send(AppLifecycleState.resumed);
    send(AppLifecycleState.inactive);
    send(AppLifecycleState.hidden);
    send(AppLifecycleState.paused);
    send(AppLifecycleState.hidden);
    send(AppLifecycleState.inactive);
    send(AppLifecycleState.resumed);
    expect(resumed, 2);
  });

  test('other states do not call onResumed', () {
    watcher.start();
    send(AppLifecycleState.inactive);
    send(AppLifecycleState.hidden);
    send(AppLifecycleState.paused);
    expect(resumed, 0);
  });

  test('start twice still listens once', () {
    watcher.start();
    watcher.start();
    send(AppLifecycleState.inactive);
    send(AppLifecycleState.resumed);
    expect(resumed, 1);
  });

  test('start after dispose of the owner does not listen', () {
    disposed = true;
    watcher.start();
    send(AppLifecycleState.inactive);
    send(AppLifecycleState.resumed);
    expect(resumed, 0);
  });

  test('dispose stops the calls, and is safe before start', () {
    AppLifecycleWatcher(isDisposed: () => false, onResumed: () {}).dispose();
    var count = 0;
    final w = AppLifecycleWatcher(
      isDisposed: () => false,
      onResumed: () => count++,
    );
    w.start();
    send(AppLifecycleState.inactive);
    send(AppLifecycleState.resumed);
    expect(count, 1);
    w.dispose();
    send(AppLifecycleState.inactive);
    send(AppLifecycleState.resumed);
    expect(count, 1);
  });
}

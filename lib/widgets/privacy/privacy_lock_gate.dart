import 'package:material_ui/material_ui.dart';

import '../../services/privacy_lock_service.dart' show PrivacyController;

/// Makes the [PrivacyController] reachable from any screen below it.
///
/// Optional on purpose: widgets use [maybeOf] and show everything when no
/// scope exists, so screens and tests without a controller keep working.
class PrivacyScope extends InheritedNotifier<PrivacyController> {
  const PrivacyScope({
    super.key,
    required PrivacyController controller,
    required super.child,
  }) : super(notifier: controller);

  static PrivacyController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PrivacyScope>()?.notifier;
}

/// Covers the app with a lock screen while it is locked.
///
/// The app below stays in the tree (so navigation survives) but is taken out
/// of painting, hit testing and accessibility while locked.
class PrivacyLockGate extends StatefulWidget {
  final PrivacyController controller;
  final Widget child;

  const PrivacyLockGate({
    super.key,
    required this.controller,
    required this.child,
  });

  @override
  State<PrivacyLockGate> createState() => _PrivacyLockGateState();
}

class _PrivacyLockGateState extends State<PrivacyLockGate>
    with WidgetsBindingObserver {
  int? _promptedEpoch;
  bool _foreground = true;

  PrivacyController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c.addListener(_maybePrompt);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybePrompt());
  }

  @override
  void didUpdateWidget(PrivacyLockGate old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_maybePrompt);
      widget.controller.addListener(_maybePrompt);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c.removeListener(_maybePrompt);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _foreground = false;
        _c.onPaused();
      case AppLifecycleState.resumed:
        _foreground = true;
        _c.onResumed();
        _maybePrompt();
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Opens the system prompt once per lock. If it is cancelled the user taps
  /// the button; nothing retries by itself.
  void _maybePrompt() {
    if (!mounted || !_foreground) return;
    if (!_c.ready || !_c.locked || _c.authenticating) return;
    if (_promptedEpoch == _c.lockEpoch) return;
    _promptedEpoch = _c.lockEpoch;
    _c.unlock();
  }

  @override
  Widget build(BuildContext context) {
    return PrivacyScope(
      controller: _c,
      child: ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          final covered = !_c.ready || _c.locked;
          return Stack(
            fit: StackFit.expand,
            children: [
              Offstage(offstage: covered, child: widget.child),
              if (covered) _LockScreen(controller: _c, showButton: _c.ready),
            ],
          );
        },
      ),
    );
  }
}

class _LockScreen extends StatelessWidget {
  final PrivacyController controller;
  final bool showButton;

  const _LockScreen({required this.controller, required this.showButton});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 56,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  'Notification Hub is locked',
                  style: theme.textTheme.titleLarge,
                ),
                if (showButton) ...[
                  const SizedBox(height: 8),
                  Text(
                    controller.lastAuthFailed
                        ? 'Not unlocked. Try again.'
                        : 'Unlock with your fingerprint, face, or screen lock.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed:
                        controller.authenticating ? null : controller.unlock,
                    icon: const Icon(Icons.lock_open),
                    label: const Text('Unlock'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

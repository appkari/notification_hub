import 'package:material_ui/material_ui.dart';

import '../../services/privacy_lock_service.dart'
    show LockToggleResult, PrivacyController;
import '../../theme/app_theme.dart' show AppSpace;
import 'privacy_lock_gate.dart' show PrivacyScope;

String graceLabel(int seconds) => switch (seconds) {
  0 => 'Immediately',
  60 => 'After 1 minute',
  300 => 'After 5 minutes',
  _ => 'After ${seconds}s',
};

/// The "Privacy" block of Settings. Renders nothing without a controller.
class PrivacySettingsSection extends StatelessWidget {
  const PrivacySettingsSection({super.key});

  Future<void> _toggleLock(
    BuildContext context,
    PrivacyController c,
    bool value,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await c.setLockEnabled(value);
    final text = switch (result) {
      LockToggleResult.unsupported =>
        'Set a screen lock (PIN, pattern, password or biometrics) in your '
            'phone settings first. Without one the app lock cannot work.',
      LockToggleResult.authFailed =>
        'The app lock was not turned on because you were not verified.',
      LockToggleResult.saveFailed =>
        'The app lock was not turned on because the setting could not be '
            'saved. Try again.',
      _ => null,
    };
    if (text != null) messenger.showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final c = PrivacyScope.maybeOf(context);
    if (c == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.m,
            AppSpace.l,
            AppSpace.m,
            AppSpace.xs,
          ),
          child: Text('Privacy', style: Theme.of(context).textTheme.titleLarge),
        ),
        SwitchListTile(
          title: const Text('Lock app with biometrics / device credential'),
          subtitle: const Text(
            'Ask for your fingerprint, face or screen lock when the app opens '
            'and when you come back to it. Also blanks the app in the recent '
            'apps screen and blocks screenshots.',
          ),
          value: c.lockEnabled,
          onChanged:
              c.authenticating ? null : (v) => _toggleLock(context, c, v),
        ),
        if (c.lockEnabled)
          ListTile(
            title: const Text('Lock again'),
            subtitle: const Text('How long you can leave before it asks again'),
            trailing: DropdownButton<int>(
              value: c.graceSeconds,
              items: [
                for (final s in PrivacyController.graceOptions)
                  DropdownMenuItem(value: s, child: Text(graceLabel(s))),
              ],
              onChanged: (v) {
                if (v != null) c.setGraceSeconds(v);
              },
            ),
          ),
        SwitchListTile(
          title: const Text('Hide message text'),
          subtitle: const Text(
            'Hide message text in lists. Tap a message to show it. Saved '
            'data, search and export are not changed.',
          ),
          value: c.hideText,
          onChanged: c.setHideText,
        ),
      ],
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../services/new_apps_service.dart' show NewAppInfo;

/// Asks which newly installed apps to keep tracking. Everything is tracked by
/// default; the user switches off the ones to exclude. Returns the package
/// names to exclude.
Future<Set<String>> showNewAppsDialog(
  BuildContext context,
  List<NewAppInfo> apps,
) async {
  final result = await showDialog<Set<String>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _NewAppsDialog(apps: apps),
  );
  return result ?? <String>{};
}

class _NewAppsDialog extends StatefulWidget {
  const _NewAppsDialog({required this.apps});
  final List<NewAppInfo> apps;

  @override
  State<_NewAppsDialog> createState() => _NewAppsDialogState();
}

class _NewAppsDialogState extends State<_NewAppsDialog> {
  final Set<String> _excluded = {};

  @override
  Widget build(BuildContext context) {
    final count = widget.apps.length;
    // Back must not close the dialog with nothing chosen: that would count the
    // apps as handled and throw away any switches already turned off.
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(count == 1 ? 'New app installed' : 'New apps installed'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              const Text(
                'Notification Hub tracks new apps by default. Switch one off to '
                'stop saving its notifications.',
              ),
              const SizedBox(height: 8),
              for (final app in widget.apps)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(app.name),
                  subtitle: Text(app.packageName),
                  value: !_excluded.contains(app.packageName),
                  onChanged:
                      (track) => setState(() {
                        if (track) {
                          _excluded.remove(app.packageName);
                        } else {
                          _excluded.add(app.packageName);
                        }
                      }),
                ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context, _excluded),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}

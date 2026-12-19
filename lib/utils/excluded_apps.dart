/// Drops excluded apps that are no longer installed and returns the rest.
///
/// [isInstalled] returns null when the check itself fails; such apps are kept,
/// so a failed check never removes an entry. [remove] is called once for each
/// uninstalled app so the saved exclusion list is cleaned too.
Future<Set<String>> pruneUninstalledApps(
  Set<String> excluded,
  Future<bool?> Function(String packageName) isInstalled,
  Future<void> Function(String packageName) remove,
) async {
  final kept = <String>{};
  for (final packageName in excluded) {
    if (await isInstalled(packageName) == false) {
      await remove(packageName);
    } else {
      kept.add(packageName);
    }
  }
  return kept;
}

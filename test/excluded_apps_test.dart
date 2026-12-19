import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/utils/excluded_apps.dart';

void main() {
  group('pruneUninstalledApps', () {
    test('removes uninstalled apps and keeps installed ones', () async {
      final removed = <String>[];
      final kept = await pruneUninstalledApps(
        {'com.old', 'com.new'},
        (p) async => p == 'com.new',
        (p) async => removed.add(p),
      );
      expect(kept, {'com.new'});
      expect(removed, ['com.old']);
    });

    test('keeps an app when the install check fails (null)', () async {
      final removed = <String>[];
      final kept = await pruneUninstalledApps(
        {'com.unknown'},
        (p) async => null,
        (p) async => removed.add(p),
      );
      expect(kept, {'com.unknown'});
      expect(removed, isEmpty);
    });

    test('empty set does nothing', () async {
      final kept = await pruneUninstalledApps(
        <String>{},
        (p) async => false,
        (p) async => fail('should not remove'),
      );
      expect(kept, isEmpty);
    });
  });
}

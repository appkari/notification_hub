import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/app_version_service.dart';

void main() {
  test('shows name and build number', () async {
    final service = AppVersionService(
      reader: () async => {'versionName': '1.4.8', 'versionCode': 25},
    );
    final v = await service.read();
    expect(v?.display, '1.4.8 (25)');
  });

  test('accepts a long version code', () async {
    final service = AppVersionService(
      reader: () async => {'versionName': '2.0.0', 'versionCode': 4294967296},
    );
    expect((await service.read())?.code, 4294967296);
  });

  test('returns null when the platform throws', () async {
    final service = AppVersionService(reader: () async => throw Exception('x'));
    expect(await service.read(), isNull);
  });

  test('returns null for null or malformed data', () async {
    expect(await AppVersionService(reader: () async => null).read(), isNull);
    expect(
      await AppVersionService(
        reader: () async => {'versionName': '', 'versionCode': 1},
      ).read(),
      isNull,
    );
    expect(
      await AppVersionService(
        reader: () async => {'versionName': '1.0.0'},
      ).read(),
      isNull,
    );
  });
}

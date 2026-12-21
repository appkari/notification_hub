import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/notification_service.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      throw StateError('disk full');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    SharedPreferencesStorePlatform.instance =
        InMemorySharedPreferencesStore.empty();
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'a failed save of a channel exclusion throws and changes nothing',
    () async {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = _FailingStore();
      final service = NotificationService();
      await service.getExcludedChannelKeys();

      await expectLater(
        service.excludeChannel('com.fail', 'c1'),
        throwsStateError,
      );
      expect(
        await service.getExcludedChannelKeys(),
        isNot(contains('com.fail|c1')),
      );
    },
  );
}

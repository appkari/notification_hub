import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/exclusion_control.dart';

import 'support/logging_service.dart';

class _Rig {
  _Rig() {
    service = LoggingService(log);
    control = ExclusionControl(
      service: service,
      clearChannel: ({required packageName, required channelId}) async {
        log.add('clear $packageName $channelId');
      },
      onChanged: () => log.add('changed'),
    );
  }

  final log = <String>[];
  late final LoggingService service;
  late final ExclusionControl control;
}

void main() {
  test('reads pass the answers of the service through', () async {
    final r = _Rig();
    expect(await r.control.excludedApps(), {'a.app'});
    expect(await r.control.isAppExcluded('a.app'), isTrue);
    expect(await r.control.isAppExcluded('b.app'), isFalse);
    expect(await r.control.excludedChannelKeys(), {'a.app|c1'});
    expect(await r.control.isChannelExcluded('a.app', 'c1'), isTrue);
    expect(await r.control.isChannelExcluded('a.app', 'c2'), isFalse);
    expect(r.log, [
      'getExcludedApps',
      'isAppExcluded a.app',
      'isAppExcluded b.app',
      'getExcludedChannelKeys',
      'isChannelExcluded a.app c1',
      'isChannelExcluded a.app c2',
    ]);
  });

  test('includeApp includes, then notifies', () async {
    final r = _Rig();
    await r.control.includeApp('a.app');
    expect(r.log, ['includeApp a.app', 'changed']);
  });

  test('enabling a channel includes it and clears nothing', () async {
    final r = _Rig();
    await r.control.setChannelEnabled(
      packageName: 'a.app',
      channelId: 'c1',
      enabled: true,
    );
    expect(r.log, ['includeChannel a.app c1', 'changed']);
  });

  test(
    'disabling a channel excludes it, clears its rows, then notifies',
    () async {
      final r = _Rig();
      await r.control.setChannelEnabled(
        packageName: 'a.app',
        channelId: 'c2',
        enabled: false,
      );
      expect(r.log, ['excludeChannel a.app c2', 'clear a.app c2', 'changed']);
    },
  );

  test('a failing clear stops before the notification', () async {
    final service = LoggingService([]);
    var changed = 0;
    final control = ExclusionControl(
      service: service,
      clearChannel:
          ({required packageName, required channelId}) async =>
              throw StateError('boom'),
      onChanged: () => changed++,
    );
    await expectLater(
      control.setChannelEnabled(
        packageName: 'a',
        channelId: 'c',
        enabled: false,
      ),
      throwsStateError,
    );
    expect(changed, 0);
  });

  test('the source-app switch reaches the service and notifies', () {
    final r = _Rig();
    r.control.setRemoveIfSourceAppRemoves(true);
    expect(r.log, ['setRemoveIfSourceAppRemoves true', 'changed']);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/services/notification_queries.dart';

AppNotification _n(
  String id, {
  String pkg = 'com.a',
  String app = 'App',
  String? channelId,
  String? channelName,
  int sec = 0,
  bool removed = false,
  String? icon,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: app,
  title: id,
  body: '',
  timestamp: DateTime.fromMillisecondsSinceEpoch(sec * 1000, isUtc: true),
  channelId: channelId,
  channelName: channelName,
  isRemoved: removed,
  iconData: icon,
);

List<String> _ids(Iterable<AppNotification> l) => [for (final n in l) n.id];

void main() {
  group('notificationsByApp', () {
    test('groups by package, newest first, and drops removed', () {
      final visible = [
        _n('a1', pkg: 'com.a', sec: 1),
        _n('b1', pkg: 'com.b', sec: 5),
        _n('a2', pkg: 'com.a', sec: 3),
        _n('a3', pkg: 'com.a', sec: 2, removed: true),
      ];
      final g = notificationsByApp(visible, page: 0, pageSize: 1 << 30);
      expect(g.keys.toList(), ['com.a', 'com.b']);
      expect(_ids(g['com.a']!), ['a2', 'a1']);
      expect(_ids(g['com.b']!), ['b1']);
    });

    test('paginates after removing removed items', () {
      final visible = [
        _n('r', removed: true),
        _n('x1', sec: 1),
        _n('x2', sec: 2),
        _n('x3', sec: 3),
        _n('x4', sec: 4),
      ];
      final p0 = notificationsByApp(visible, page: 0, pageSize: 2);
      expect(_ids(p0['com.a']!), ['x2', 'x1']);
      final p1 = notificationsByApp(visible, page: 1, pageSize: 2);
      expect(_ids(p1['com.a']!), ['x4', 'x3']);
      expect(notificationsByApp(visible, page: 2, pageSize: 2), isEmpty);
    });

    test('does not reorder the input', () {
      final visible = [_n('o1', sec: 1), _n('o2', sec: 2)];
      notificationsByApp(visible, page: 0, pageSize: 10);
      expect(_ids(visible), ['o1', 'o2']);
    });
  });

  group('notificationsByChannel', () {
    test('groups by channel id with an uncategorized bucket, newest first', () {
      final list = [
        _n('c1', channelId: 'x', sec: 1),
        _n('u1', sec: 9),
        _n('c2', channelId: 'x', sec: 4),
        _n('d1', channelId: 'y', sec: 2),
        _n('u2', sec: 10),
      ];
      final g = notificationsByChannel(list);
      expect(g.keys.toList(), ['x', '__uncategorized__', 'y']);
      expect(_ids(g['x']!), ['c2', 'c1']);
      expect(_ids(g['__uncategorized__']!), ['u2', 'u1']);
      expect(_ids(g['y']!), ['d1']);
    });

    test('empty channel id is its own group', () {
      final g = notificationsByChannel([_n('e', channelId: '')]);
      expect(g.keys.toList(), ['']);
    });
  });

  group('displayChannelName', () {
    test('uses the trimmed channel name first', () {
      expect(
        displayChannelName(_n('a', channelId: 'id', channelName: '  Promo  ')),
        'Promo',
      );
    });

    test('falls back to the prettified id when the name is blank', () {
      expect(
        displayChannelName(_n('a', channelId: 'new_msgs', channelName: '  ')),
        'New Msgs',
      );
      expect(displayChannelName(_n('a', channelId: ' a-b.c ')), 'A B C');
    });

    test('is Uncategorized without a name or a usable id', () {
      expect(displayChannelName(_n('a')), 'Uncategorized');
      expect(displayChannelName(_n('a', channelId: '   ')), 'Uncategorized');
    });
  });

  group('prettifyChannelId', () {
    test('splits on separators and capitalizes each word', () {
      expect(prettifyChannelId('hello_world-foo.bar'), 'Hello World Foo Bar');
      expect(prettifyChannelId('a__b'), 'A B');
      expect(prettifyChannelId('x'), 'X');
      expect(prettifyChannelId('aBC dEF'), 'ABC DEF');
      expect(prettifyChannelId('one   two'), 'One Two');
    });

    test('returns the input when nothing is left', () {
      expect(prettifyChannelId('___'), '___');
      expect(prettifyChannelId('-.-'), '-.-');
    });
  });

  group('knownNotificationChannels', () {
    test(
      'counts active then history, skips empty channels, keeps first icon',
      () {
        final active = [
          _n('1', pkg: 'com.a', app: 'Alpha', channelId: 'c1', icon: 'I1'),
          _n('2', pkg: 'com.a', app: 'Alpha', channelId: 'c1'),
          _n('3', pkg: 'com.a', app: 'Alpha'),
          _n('4', pkg: 'com.a', app: 'Alpha', channelId: ''),
        ];
        final history = [
          _n('5', pkg: 'com.a', app: 'Alpha', channelId: 'c1', icon: 'I2'),
          _n('6', pkg: 'com.b', app: 'beta', channelId: 'z', icon: 'B'),
        ];
        final r = knownNotificationChannels(active, history);
        expect(r.length, 2);
        expect(r[0].storageKey, 'com.a|c1');
        expect(r[0].notificationCount, 3);
        expect(r[0].iconData, 'I1');
        expect(r[0].channelName, 'C1');
        expect(r[1].storageKey, 'com.b|z');
        expect(r[1].notificationCount, 1);
        expect(r[1].iconData, 'B');
      },
    );

    test('icon comes from a later item when the first has none', () {
      final r = knownNotificationChannels(
        [_n('1', channelId: 'c')],
        [_n('2', channelId: 'c', icon: 'late')],
      );
      expect(r.single.iconData, 'late');
      expect(r.single.notificationCount, 2);
    });

    test('sorts by app name then channel name, ignoring case', () {
      final r = knownNotificationChannels([
        _n('1', pkg: 'p2', app: 'beta', channelId: 'a'),
        _n('2', pkg: 'p1', app: 'Alpha', channelId: 'zed', channelName: 'zed'),
        _n('3', pkg: 'p1', app: 'Alpha', channelId: 'b', channelName: 'Bee'),
        _n('4', pkg: 'p1', app: 'Alpha', channelId: 'a', channelName: 'apple'),
      ], const []);
      expect(
        [for (final c in r) c.storageKey],
        ['p1|a', 'p1|b', 'p1|zed', 'p2|a'],
      );
    });

    test('same channel id in two apps stays separate', () {
      final r = knownNotificationChannels([
        _n('1', pkg: 'p1', app: 'A', channelId: 'c'),
        _n('2', pkg: 'p2', app: 'A', channelId: 'c'),
      ], const []);
      expect(r.length, 2);
    });
  });

  group('isNotificationAllowed', () {
    String key(String p, String c) => '$p#$c';
    bool allowed(
      AppNotification n, {
      Set<String> apps = const {},
      Set<String> channels = const {},
      Set<String> own = const {'own.pkg'},
    }) => isNotificationAllowed(
      n,
      apps,
      channels,
      ownPackages: own,
      excludedChannelKey: key,
    );

    test('allows when nothing is excluded', () {
      expect(allowed(_n('1', channelId: 'c')), isTrue);
      expect(allowed(_n('1')), isTrue);
    });

    test('blocks an excluded app', () {
      expect(allowed(_n('1', pkg: 'x'), apps: {'x'}), isFalse);
      expect(allowed(_n('1', pkg: 'y'), apps: {'x'}), isTrue);
    });

    test('own packages stay allowed even when excluded', () {
      expect(allowed(_n('1', pkg: 'own.pkg'), apps: {'own.pkg'}), isTrue);
    });

    test('own package is still blocked by an excluded channel', () {
      final n = _n('1', pkg: 'own.pkg', channelId: 'c');
      expect(allowed(n, apps: {'own.pkg'}, channels: {'own.pkg#c'}), isFalse);
    });

    test('blocks an excluded channel using the supplied key function', () {
      final n = _n('1', pkg: 'x', channelId: 'c');
      expect(allowed(n, channels: {'x#c'}), isFalse);
      expect(allowed(n, channels: {'x|c'}), isTrue);
      expect(allowed(n, channels: {'x#d'}), isTrue);
    });

    test('a null channel is never matched against channels', () {
      expect(allowed(_n('1', pkg: 'x'), channels: {'x#null', 'x#'}), isTrue);
    });
  });
}

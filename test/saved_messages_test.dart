import 'package:flutter_test/flutter_test.dart';

import 'package:notihub/models/message_key.dart' show MessageKey;
import 'package:notihub/models/notification_model.dart' show AppNotification;
import 'package:notihub/services/notification_store.dart'
    show MessageStore, NotificationStore;
import 'package:notihub/services/saved_messages.dart';

class _PlainStore implements NotificationStore {
  final calls = <String>[];
  Object? failWith;

  @override
  Future<void> setSaved(String packageName, String id, bool saved) async {
    final e = failWith;
    if (e != null) throw e;
    calls.add('setSaved $packageName $id $saved');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MessageStore extends _PlainStore implements MessageStore {
  @override
  Future<void> setMessageSaved(MessageKey key, bool saved) async {
    final e = failWith;
    if (e != null) throw e;
    calls.add(
      'setMessageSaved ${key.packageName} ${key.id} ${key.title} $saved',
    );
  }

  @override
  Future<void> deleteHistoryMessage(MessageKey key) async {}
}

AppNotification _n(
  String id, {
  String pkg = 'a',
  String title = 't',
  int minute = 0,
  bool saved = false,
}) => AppNotification(
  id: id,
  packageName: pkg,
  appName: pkg,
  title: title,
  body: 'b',
  timestamp: DateTime(2026, 6, 1, 12, minute),
  saved: saved,
);

class _Harness {
  _Harness(
    NotificationStore store, {
    this.active = const [],
    this.history = const [],
  }) {
    saved = SavedMessages(
      store: store,
      active: () => active,
      history: () => history,
      replaceLists: (a, h) {
        active = a;
        history = h;
        replaced++;
      },
      onChanged: () => changed++,
    );
  }
  late final SavedMessages saved;
  List<AppNotification> active;
  List<AppNotification> history;
  int changed = 0;
  int replaced = 0;
  List<String> flags() => [
    for (final n in [...active, ...history])
      '${n.packageName}/${n.id}/${n.title}=${n.saved}',
  ];
}

void main() {
  group('notifications', () {
    test(
      'lists saved messages from both lists, newest first, one per message',
      () {
        final h = _Harness(
          _PlainStore(),
          active: [_n('1', minute: 5, saved: true), _n('2', minute: 9)],
          history: [
            _n('3', minute: 7, saved: true),
            _n('1', minute: 5, saved: true), // same message as the active one
            _n('4', minute: 1, saved: true),
          ],
        );
        expect(h.saved.notifications.map((n) => n.id).toList(), [
          '3',
          '1',
          '4',
        ]);
      },
    );

    test('an app that reuses an id lists each message on its own', () {
      final h = _Harness(
        _PlainStore(),
        active: [_n('1', title: 'x', minute: 2, saved: true)],
        history: [_n('1', title: 'y', minute: 3, saved: true)],
      );
      expect(h.saved.notifications.map((n) => n.title).toList(), ['y', 'x']);
    });

    test('is empty when nothing is saved', () {
      final h = _Harness(_PlainStore(), active: [_n('1')], history: [_n('2')]);
      expect(h.saved.notifications, isEmpty);
    });
  });

  group('isSaved / isMessageSaved', () {
    test('isSaved matches package and id, any message with them', () {
      final h = _Harness(
        _PlainStore(),
        history: [_n('1', title: 'y', saved: true)],
      );
      expect(h.saved.isSaved('a', '1'), isTrue);
      expect(h.saved.isSaved('b', '1'), isFalse);
      expect(h.saved.isSaved('a', '2'), isFalse);
    });

    test('isMessageSaved tells apart messages with a reused id', () {
      final h = _Harness(
        _PlainStore(),
        active: [_n('1', title: 'x')],
        history: [_n('1', title: 'y', saved: true)],
      );
      expect(h.saved.isMessageSaved(_n('1', title: 'y')), isTrue);
      expect(h.saved.isMessageSaved(_n('1', title: 'x')), isFalse);
    });
  });

  group('byPackageAndId', () {
    test('prefers the active message, then the first in history', () {
      final h = _Harness(
        _PlainStore(),
        active: [_n('1', title: 'act')],
        history: [_n('1', title: 'hist1'), _n('2', title: 'hist2')],
      );
      expect(h.saved.byPackageAndId('a', '1')!.title, 'act');
      expect(h.saved.byPackageAndId('a', '2')!.title, 'hist2');
      expect(h.saved.byPackageAndId('a', '3'), isNull);
      expect(h.saved.byPackageAndId('b', '1'), isNull);
    });
  });

  group('toggle', () {
    test(
      'saves an unsaved message on both lists via MessageStore and notifies',
      () async {
        final s = _MessageStore();
        final h = _Harness(
          s,
          active: [_n('1', title: 'x'), _n('2')],
          history: [_n('1', title: 'x'), _n('1', title: 'other')],
        );
        await h.saved.toggle(_n('1', title: 'x'));
        expect(s.calls, ['setMessageSaved a 1 x true']);
        expect(h.flags(), [
          'a/1/x=true',
          'a/2/t=false',
          'a/1/x=true',
          'a/1/other=false',
        ]);
        expect(h.changed, 1);
        expect(h.replaced, 1);
      },
    );

    test('unsaves when any copy is saved', () async {
      final s = _MessageStore();
      final h = _Harness(s, active: [_n('1')], history: [_n('1', saved: true)]);
      await h.saved.toggle(_n('1'));
      expect(s.calls, ['setMessageSaved a 1 t false']);
      expect(h.flags(), ['a/1/t=false', 'a/1/t=false']);
    });

    test(
      'writes through the first copy found, active before history',
      () async {
        final s = _PlainStore();
        final h = _Harness(s, active: [_n('1')], history: [_n('1')]);
        await h.saved.toggle(_n('1'));
        expect(s.calls, ['setSaved a 1 true']);
      },
    );

    test('does nothing for a message that is not in either list', () async {
      final s = _MessageStore();
      final h = _Harness(s, active: [_n('1')]);
      await h.saved.toggle(_n('9'));
      expect(s.calls, isEmpty);
      expect(h.changed, 0);
      expect(h.replaced, 0);
      expect(h.flags(), ['a/1/t=false']);
    });

    test('a failed write leaves the lists alone and does not notify', () async {
      final s = _MessageStore()..failWith = StateError('locked');
      final h = _Harness(s, active: [_n('1')]);
      await h.saved.toggle(_n('1'));
      expect(h.flags(), ['a/1/t=false']);
      expect(h.changed, 0);
      expect(h.replaced, 0);
    });
  });

  group('setStoredSaved', () {
    test('uses the message key when the store supports it', () async {
      final s = _MessageStore();
      final h = _Harness(s);
      await h.saved.setStoredSaved(_n('7', pkg: 'p', title: 'q'), true);
      expect(s.calls, ['setMessageSaved p 7 q true']);
    });

    test('falls back to package and id for a plain store', () async {
      final s = _PlainStore();
      final h = _Harness(s);
      await h.saved.setStoredSaved(_n('7', pkg: 'p'), false);
      expect(s.calls, ['setSaved p 7 false']);
    });

    test('lets the store error through', () async {
      final s = _MessageStore()..failWith = StateError('boom');
      final h = _Harness(s);
      await expectLater(
        h.saved.setStoredSaved(_n('1'), true),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('setMany', () {
    test('changes each distinct message once and returns the count', () async {
      final s = _MessageStore();
      final h = _Harness(
        s,
        active: [_n('1'), _n('2'), _n('3', saved: true)],
        history: [_n('2')],
      );
      final n = await h.saved.setMany([
        _n('1'),
        _n('2'),
        _n('2'), // duplicate target
        _n('3', saved: true), // already saved: skipped
      ], true);
      expect(n, 2);
      expect(s.calls, [
        'setMessageSaved a 1 t true',
        'setMessageSaved a 2 t true',
      ]);
      expect(h.flags(), [
        'a/1/t=true',
        'a/2/t=true',
        'a/3/t=true',
        'a/2/t=true',
      ]);
      expect(h.changed, 1);
    });

    test('unsaves', () async {
      final s = _PlainStore();
      final h = _Harness(s, active: [_n('1', saved: true)]);
      final n = await h.saved.setMany([_n('1', saved: true)], false);
      expect(n, 1);
      expect(s.calls, ['setSaved a 1 false']);
      expect(h.flags(), ['a/1/t=false']);
    });

    test('returns 0 and does not notify when nothing changes', () async {
      final s = _MessageStore();
      final h = _Harness(s, active: [_n('1', saved: true)]);
      expect(await h.saved.setMany([_n('1', saved: true)], true), 0);
      expect(await h.saved.setMany(const [], true), 0);
      expect(s.calls, isEmpty);
      expect(h.changed, 0);
      expect(h.replaced, 0);
    });

    test(
      'skips a message whose write fails and still applies the others',
      () async {
        final s = _FailOnce();
        final h = _Harness(s, active: [_n('1'), _n('2')]);
        final n = await h.saved.setMany([_n('1'), _n('2')], true);
        expect(n, 1);
        expect(s.calls, ['setMessageSaved a 2 t true']);
        expect(h.flags(), ['a/1/t=false', 'a/2/t=true']);
        expect(h.changed, 1);
      },
    );

    test('returns 0 when every write fails', () async {
      final s = _MessageStore()..failWith = StateError('x');
      final h = _Harness(s, active: [_n('1')]);
      expect(await h.saved.setMany([_n('1')], true), 0);
      expect(h.changed, 0);
      expect(h.flags(), ['a/1/t=false']);
    });
  });

  group('a message in both lists (derived history id)', () {
    // History keeps an older derived id (`1~r123`) for the same message.
    test('notifications returns the active copy', () {
      final h = _Harness(
        _PlainStore(),
        active: [_n('1', minute: 5, saved: true)],
        history: [_n('1~r123', minute: 5, saved: true)],
      );
      expect(h.saved.notifications.map((n) => n.id).toList(), ['1']);
    });

    test('toggle writes the active copy first, not the history one', () async {
      final s = _PlainStore();
      final h = _Harness(
        s,
        active: [_n('1', minute: 5)],
        history: [_n('1~r123', minute: 5)],
      );
      await h.saved.toggle(_n('1', minute: 5));
      expect(s.calls, ['setSaved a 1 true']);
      expect(h.flags(), ['a/1/t=true', 'a/1~r123/t=true']);
    });
  });
}

/// Fails the first write only.
class _FailOnce extends _MessageStore {
  bool _failed = false;

  @override
  Future<void> setMessageSaved(MessageKey key, bool saved) async {
    if (!_failed) {
      _failed = true;
      throw StateError('first fails');
    }
    return super.setMessageSaved(key, saved);
  }
}

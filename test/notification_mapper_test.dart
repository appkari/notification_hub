import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/database/app_database.dart' as db;
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/services/notification_mapper.dart';

final _ts = DateTime.fromMillisecondsSinceEpoch(1700000123000, isUtc: true);

AppNotification _full({bool saved = true, int? rowId = 7}) => AppNotification(
  id: 'n1',
  packageName: 'com.a',
  appName: 'App A',
  title: 'Title',
  body: 'Body',
  timestamp: _ts,
  iconData: 'aWNvbg==',
  isRemoved: true,
  key: 'key1',
  hasContentIntent: true,
  channelId: 'chan',
  channelName: 'Chan name',
  saved: saved,
  rowId: rowId,
);

AppNotification _minimal() => AppNotification(
  id: 'n2',
  packageName: 'com.b',
  appName: '',
  title: '',
  body: '',
  timestamp: _ts,
);

void main() {
  group('fromDbNotification', () {
    test('copies every field including the row id', () {
      final row = db.Notification(
        rowId: 9,
        id: 'n1',
        packageName: 'com.a',
        appName: 'App A',
        title: 'Title',
        body: 'Body',
        timestamp: _ts,
        iconData: 'aWNvbg==',
        isRemoved: true,
        key: 'key1',
        hasContentIntent: true,
        channelId: 'chan',
        channelName: 'Chan name',
        saved: true,
      );
      final n = fromDbNotification(row);
      expect(n.rowId, 9);
      expect(n.id, 'n1');
      expect(n.packageName, 'com.a');
      expect(n.appName, 'App A');
      expect(n.title, 'Title');
      expect(n.body, 'Body');
      expect(n.timestamp, _ts);
      expect(n.timestamp.millisecondsSinceEpoch, 1700000123000);
      expect(n.iconData, 'aWNvbg==');
      expect(n.isRemoved, isTrue);
      expect(n.key, 'key1');
      expect(n.hasContentIntent, isTrue);
      expect(n.channelId, 'chan');
      expect(n.channelName, 'Chan name');
      expect(n.saved, isTrue);
      expect(n.fromQueue, isFalse);
    });

    test('keeps null and empty fields as they are', () {
      final row = db.Notification(
        rowId: 1,
        id: '',
        packageName: 'com.b',
        appName: '',
        title: '',
        body: '',
        timestamp: _ts,
        isRemoved: false,
        hasContentIntent: false,
        saved: false,
      );
      final n = fromDbNotification(row);
      expect(n.iconData, isNull);
      expect(n.key, isNull);
      expect(n.channelId, isNull);
      expect(n.channelName, isNull);
      expect(n.id, '');
      expect(n.title, '');
      expect(n.saved, isFalse);
      expect(n.isRemoved, isFalse);
      expect(n.hasContentIntent, isFalse);
    });
  });

  group('fromDbNotificationHistory', () {
    test('copies every field and leaves the row id null', () {
      final row = db.NotificationHistoryData(
        rowId: 5,
        id: 'h1',
        packageName: 'com.h',
        appName: 'Hist',
        title: 'T',
        body: 'B',
        timestamp: _ts,
        iconData: 'xx',
        isRemoved: true,
        key: 'k',
        hasContentIntent: true,
        channelId: 'c',
        channelName: 'C',
        archivedAt: DateTime.utc(2024),
        saved: true,
      );
      final n = fromDbNotificationHistory(row);
      expect(n.rowId, isNull);
      expect(n.id, 'h1');
      expect(n.packageName, 'com.h');
      expect(n.appName, 'Hist');
      expect(n.title, 'T');
      expect(n.body, 'B');
      expect(n.timestamp, _ts);
      expect(n.iconData, 'xx');
      expect(n.isRemoved, isTrue);
      expect(n.key, 'k');
      expect(n.hasContentIntent, isTrue);
      expect(n.channelId, 'c');
      expect(n.channelName, 'C');
      expect(n.saved, isTrue);
    });

    test('null fields stay null', () {
      final row = db.NotificationHistoryData(
        rowId: 5,
        id: 'h2',
        packageName: 'com.h',
        appName: '',
        title: '',
        body: '',
        timestamp: _ts,
        isRemoved: false,
        hasContentIntent: false,
        archivedAt: _ts,
        saved: false,
      );
      final n = fromDbNotificationHistory(row);
      expect(n.iconData, isNull);
      expect(n.key, isNull);
      expect(n.channelId, isNull);
      expect(n.channelName, isNull);
      expect(n.saved, isFalse);
    });
  });

  group('toDbNotification', () {
    test('writes every field, with the icon and a present row id', () {
      final c = toDbNotification(_full());
      expect(c.rowId, const Value(7));
      expect(c.id, const Value('n1'));
      expect(c.packageName, const Value('com.a'));
      expect(c.appName, const Value('App A'));
      expect(c.title, const Value('Title'));
      expect(c.body, const Value('Body'));
      expect(c.timestamp, Value(_ts));
      expect(c.iconData, const Value<String?>('aWNvbg=='));
      expect(c.isRemoved, const Value(true));
      expect(c.key, const Value<String?>('key1'));
      expect(c.hasContentIntent, const Value(true));
      expect(c.channelId, const Value<String?>('chan'));
      expect(c.channelName, const Value<String?>('Chan name'));
      expect(c.saved, const Value(true));
    });

    test('absent row id and absent saved flag for a plain notification', () {
      final c = toDbNotification(_minimal());
      expect(c.rowId.present, isFalse);
      expect(c.saved.present, isFalse);
      expect(c.iconData.present, isTrue);
      expect(c.iconData.value, isNull);
      expect(c.key.present, isTrue);
      expect(c.key.value, isNull);
      expect(c.channelId.value, isNull);
      expect(c.channelName.value, isNull);
      expect(c.title.value, '');
      expect(c.isRemoved.value, isFalse);
      expect(c.hasContentIntent.value, isFalse);
    });

    test('round trips through a row', () {
      final original = _full();
      final c = toDbNotification(original);
      final back = fromDbNotification(
        db.Notification(
          rowId: c.rowId.value,
          id: c.id.value,
          packageName: c.packageName.value,
          appName: c.appName.value,
          title: c.title.value,
          body: c.body.value,
          timestamp: c.timestamp.value,
          iconData: c.iconData.value,
          isRemoved: c.isRemoved.value,
          key: c.key.value,
          hasContentIntent: c.hasContentIntent.value,
          channelId: c.channelId.value,
          channelName: c.channelName.value,
          saved: c.saved.value,
        ),
      );
      expect(back.toMap(), original.toMap());
      expect(back.rowId, 7);
      expect(back.saved, isTrue);
    });
  });

  group('savedValue', () {
    test('is true when saved and absent when not', () {
      expect(savedValue(_full(saved: true)), const Value(true));
      expect(savedValue(_full(saved: true)).present, isTrue);
      expect(savedValue(_full(saved: false)).present, isFalse);
    });
  });

  group('toDbHistory', () {
    test('writes every field and the given archive time', () {
      final at = DateTime.utc(2025, 3, 4, 5, 6, 7);
      final c = toDbHistory(_full(), archivedAt: at);
      expect(c.rowId, const Value(7));
      expect(c.id, const Value('n1'));
      expect(c.packageName, const Value('com.a'));
      expect(c.appName, const Value('App A'));
      expect(c.title, const Value('Title'));
      expect(c.body, const Value('Body'));
      expect(c.timestamp, Value(_ts));
      expect(c.iconData, const Value<String?>('aWNvbg=='));
      expect(c.isRemoved, const Value(true));
      expect(c.key, const Value<String?>('key1'));
      expect(c.hasContentIntent, const Value(true));
      expect(c.channelId, const Value<String?>('chan'));
      expect(c.channelName, const Value<String?>('Chan name'));
      expect(c.saved, const Value(true));
      expect(c.archivedAt, Value(at));
    });

    test('absent row id and saved flag when neither is set', () {
      final c = toDbHistory(_minimal(), archivedAt: _ts);
      expect(c.rowId.present, isFalse);
      expect(c.saved.present, isFalse);
      expect(c.iconData.value, isNull);
    });

    test('archive time defaults to now', () {
      final before = DateTime.now();
      final c = toDbHistory(_minimal());
      final after = DateTime.now();
      final at = c.archivedAt.value!;
      expect(at.isBefore(before), isFalse);
      expect(at.isAfter(after), isFalse);
    });
  });
}

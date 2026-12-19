import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/utils/notification_selection.dart';
import 'package:notihub/utils/smart_chips.dart';
import 'package:notihub/widgets/home/notification_item_widget.dart';
import 'package:notihub/widgets/home/smart_chips.dart';
import 'package:provider/provider.dart';

import 'notification_provider_test.dart' show FakeNotificationProvider;

class _CountingProvider extends FakeNotificationProvider {
  _CountingProvider() : super(isListening: true);
  final launched = <String>[];

  @override
  Future<bool> launchApp(String packageName) async {
    launched.add(packageName);
    return true;
  }
}

List<String> _values(String body, {String title = ''}) =>
    extractSmartChips(title, body).map((c) => c.value).toList();

List<SmartChipKind> _kinds(String body, {String title = ''}) =>
    extractSmartChips(title, body).map((c) => c.kind).toList();

void main() {
  group('bounded work', () {
    test('a huge nested-parenthesis link is scanned quickly', () {
      final body = '${'(' * 50000}http://a.b/${')' * 50000}';
      final sw = Stopwatch()..start();
      extractSmartChips('', body);
      expect(sw.elapsedMilliseconds, lessThan(1000));
    });

    test('only the first kMaxScanChars characters are scanned', () {
      final filler = 'x' * kMaxScanChars;
      expect(
        extractSmartChips('', '$filler https://late.example.com'),
        isEmpty,
      );
      expect(
        extractSmartChips('', 'https://early.example.com $filler'),
        hasLength(1),
      );
    });

    test('unbalanced closing parentheses are still trimmed', () {
      expect(
        extractSmartChips(
          '',
          'see (https://a.b/x) and https://c.d/y)).',
        ).map((c) => c.value),
        ['https://a.b/x', 'https://c.d/y'],
      );
    });
  });

  group('links', () {
    test('finds http and https links and labels them with the host', () {
      final chips = extractSmartChips(
        'Sale',
        'Shop at https://www.example.com/deals?id=7 or http://shop.in/x',
      );
      expect(chips.map((c) => c.value), [
        'https://www.example.com/deals?id=7',
        'http://shop.in/x',
      ]);
      expect(chips.first.label, 'example.com');
      expect(chips.first.opensExternally, isTrue);
    });

    test('trailing punctuation is not part of the link', () {
      expect(_values('See https://a.com/x.'), ['https://a.com/x']);
      expect(_values('Go to https://a.com/x, now'), ['https://a.com/x']);
      expect(_values('(https://a.com/x)'), ['https://a.com/x']);
      expect(_values('Is it https://a.com/x?!'), ['https://a.com/x']);
      expect(_values('https://en.wikipedia.org/wiki/Foo_(bar)'), [
        'https://en.wikipedia.org/wiki/Foo_(bar)',
      ]);
    });

    test('ignores other schemes and hostless links', () {
      expect(_values('ftp://a.com/x javascript:alert(1)'), isEmpty);
      expect(_values('http://localhost/x https://'), isEmpty);
      expect(_values('visit example.com'), isEmpty);
    });

    test('digits inside a link are not read as other chips', () {
      expect(_kinds('https://a.com/track/123456789012 track it'), [
        SmartChipKind.link,
      ]);
    });
  });

  group('tracking numbers', () {
    test('UPS, Amazon and India Post numbers', () {
      expect(_values('Your parcel 1Z999AA10123456784 shipped'), [
        '1Z999AA10123456784',
      ]);
      expect(_values('Amazon delivery TBA123456789012'), ['TBA123456789012']);
      expect(_values('Speed post EE123456789IN booked'), ['EE123456789IN']);
    });

    test('other S10 suffixes need a tracking word', () {
      expect(_values('Code RR123456789US here'), isEmpty);
      expect(_values('Track RR123456789US'), ['RR123456789US']);
    });

    test('12 and 15 digit numbers need a tracking word', () {
      expect(_values('Shipment 123456789012 is on the way'), ['123456789012']);
      expect(_values('AWB: 123456789012345 out for delivery'), [
        '123456789012345',
      ]);
      expect(_values('Reference 123456789012'), isEmpty);
    });

    test('order, transaction and account ids are not shipments', () {
      expect(_values('Track your parcel. Order ID 123456789012'), isEmpty);
      expect(_values('Shipment paid, txn no. 123456789012'), isEmpty);
      expect(
        _values('Shipment: UTR 123456789012 for a/c 123456789012'),
        isEmpty,
      );
    });

    test('long ids and amounts are not tracking numbers', () {
      expect(_values('Shipment 1234567890123456'), isEmpty);
      expect(_values('Shipment charge Rs 123456789012.50'), isEmpty);
      expect(_values('Shipment 1234567890123'), isEmpty);
    });
  });

  group('phone numbers', () {
    test('international numbers with a plus', () {
      final c = extractSmartChips('', 'Call +91 98765 43210 today').single;
      expect(c.kind, SmartChipKind.phone);
      expect(c.value, '+91 98765 43210');
      expect(c.uri, 'tel:+919876543210');
    });

    test('Indian mobile numbers only after a phone word', () {
      expect(_values('Helpline: 9876543210'), ['9876543210']);
      expect(_values('Call us on 98765-43210'), ['98765-43210']);
      expect(_values('Your id is 9876543210'), isEmpty);
    });

    test('OTPs, amounts, years and short numbers are not phones', () {
      expect(_values('482913 is your OTP. Call 1800 to report'), isEmpty);
      expect(_values('Paid Rs 1,234.50 on card'), isEmpty);
      expect(_values('Call +12 345'), isEmpty);
      expect(_values('Contact 2026'), isEmpty);
    });

    test('a phone number is not also read as a tracking number', () {
      expect(_kinds('Track via +919876543210'), [SmartChipKind.phone]);
    });
  });

  group('dates', () {
    test('unambiguous formats', () {
      expect(_values('Due 2026-01-05.'), ['2026-01-05']);
      expect(_values('On 5 Jan 2026 at noon'), ['5 Jan 2026']);
      expect(_values('On 5th January, 2026'), ['5th January, 2026']);
      expect(_values('Jan 5, 2026 reminder'), ['Jan 5, 2026']);
      expect(_kinds('2026-01-05'), [SmartChipKind.date]);
      expect(
        extractSmartChips('', '2026-01-05').single.opensExternally,
        isFalse,
      );
    });

    test('ambiguous or invalid dates are skipped', () {
      expect(_values('Due 01/02/2026'), isEmpty);
      expect(_values('Due 05-01-2026'), isEmpty);
      expect(_values('Due 31 Feb 2026'), isEmpty);
      expect(_values('Due 2026-13-40'), isEmpty);
      expect(_values('5 Jan'), isEmpty);
      expect(_values('Built 2026-01-05T10:00:00'), isEmpty);
    });
  });

  group('general', () {
    test('OTP text and amounts give no chips', () {
      expect(_values('482913 is your verification code'), isEmpty);
      expect(_values('Rs 1,234.50 debited from a/c XX1234'), isEmpty);
      expect(_values('Hello there', title: 'Hi'), isEmpty);
      expect(_values(''), isEmpty);
    });

    test('dedupes and caps at $kMaxSmartChips', () {
      expect(_values('https://a.com https://a.com'), ['https://a.com']);
      final chips = extractSmartChips(
        'x',
        'https://a.com https://b.com https://c.com https://d.com '
            'and 1Z999AA10123456784',
      );
      expect(chips.length, kMaxSmartChips);
      // Tracking is listed before links.
      expect(chips.first.kind, SmartChipKind.tracking);
    });

    test('reads the title as well as the body', () {
      expect(_values('', title: 'Open https://a.com'), ['https://a.com']);
    });
  });

  group('SmartChips widget', () {
    final copied = <String>[];
    final opened = <String>[];
    var openResult = true;

    setUp(() {
      copied.clear();
      opened.clear();
      openResult = true;
    });

    Widget app(
      String body, {
      bool enabled = true,
      double width = 400,
      double textScale = 1,
    }) => MaterialApp(
      builder:
          (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: SmartChips(
              title: 'T',
              body: body,
              enabled: enabled,
              copy: (t) async => copied.add(t),
              open: (u) async {
                opened.add(u);
                return openResult;
              },
            ),
          ),
        ),
      ),
    );

    testWidgets('renders nothing without matches', (tester) async {
      await tester.pumpWidget(app('nothing here'));
      expect(find.byType(ActionChip), findsNothing);
    });

    testWidgets('link opens, phone dials', (tester) async {
      await tester.pumpWidget(app('https://a.com/x and +91 98765 43210'));
      await tester.tap(find.text('Open a.com'));
      await tester.pump();
      await tester.tap(find.text('Call +91 98765 43210'));
      await tester.pump();
      expect(opened, ['https://a.com/x', 'tel:+919876543210']);
      expect(copied, isEmpty);
    });

    testWidgets('tracking and dates copy and confirm', (tester) async {
      await tester.pumpWidget(app('1Z999AA10123456784 due 2026-01-05'));
      await tester.tap(find.text('Copy 1Z999AA10123456784'));
      await tester.pump();
      expect(find.text('Copied'), findsOneWidget);
      await tester.tap(find.text('Copy 2026-01-05'));
      await tester.pump();
      expect(copied, ['1Z999AA10123456784', '2026-01-05']);
      expect(opened, isEmpty);
    });

    testWidgets('reports a link that cannot be opened', (tester) async {
      openResult = false;
      await tester.pumpWidget(app('https://a.com'));
      await tester.tap(find.text('Open a.com'));
      await tester.pump();
      expect(find.text("Couldn't open a.com"), findsOneWidget);
    });

    testWidgets('disabled chips do nothing', (tester) async {
      await tester.pumpWidget(app('https://a.com', enabled: false));
      await tester.tap(find.text('Open a.com'), warnIfMissed: false);
      await tester.pump();
      expect(opened, isEmpty);
    });

    testWidgets('large text and a narrow width do not overflow', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          'https://a-very-long-host-name.example.com/p +91 98765 43210 '
          '1Z999AA10123456784',
          width: 200,
          textScale: 3,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(ActionChip), findsNWidgets(3));
    });
  });

  group('in a notification row', () {
    final opened = <String>[];
    late NotificationSelection selection;
    late AppNotification n;
    late _CountingProvider provider;

    setUp(() {
      opened.clear();
      selection = NotificationSelection();
      provider = _CountingProvider();
      n = AppNotification(
        id: '1',
        packageName: 'com.a',
        appName: 'A',
        title: 'Parcel',
        body: 'Track at https://a.com/t',
        timestamp: DateTime(2026, 1, 1),
      );
    });

    Future<void> pumpRow(WidgetTester tester) => tester.pumpWidget(
      ChangeNotifierProvider<NotificationProvider>.value(
        value: provider,
        child: MaterialApp(
          home: Scaffold(
            body: NotificationItemWidget(
              notification: n,
              selection: selection,
              smartChipOpen: (u) async {
                opened.add(u);
                return true;
              },
            ),
          ),
        ),
      ),
    );

    testWidgets('tapping a chip does not tap the row', (tester) async {
      await pumpRow(tester);
      await tester.tap(find.text('Open a.com'));
      await tester.pump();
      expect(opened, ['https://a.com/t']);
      expect(selection.isActive, isFalse);
      expect(provider.launched, isEmpty);
    });

    testWidgets('long press on a chip still starts selection', (tester) async {
      await pumpRow(tester);
      await tester.longPress(find.text('Open a.com'));
      await tester.pump();
      expect(selection.isActive, isTrue);
      expect(opened, isEmpty);
    });

    testWidgets('while selecting, a chip tap toggles the row', (tester) async {
      selection.toggle(n);
      await pumpRow(tester);
      await tester.tap(find.text('Open a.com'), warnIfMissed: false);
      await tester.pump();
      expect(opened, isEmpty);
      expect(selection.isActive, isFalse);
      expect(provider.launched, isEmpty);
    });

    testWidgets('tapping the row text still opens the app', (tester) async {
      await pumpRow(tester);
      await tester.tap(find.text('Parcel'));
      await tester.pump();
      expect(provider.launched, ['com.a']);
    });
  });
}

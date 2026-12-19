import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/notification_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/screens/notification_history_screen.dart';
import 'package:notihub/utils/notification_search.dart';
import 'package:notihub/utils/otp_detector.dart';
import 'package:notihub/widgets/home/otp_copy_chip.dart';

import 'notification_provider_test.dart' show FakeNotificationProvider;

AppNotification _n({
  String title = 'Title',
  String body = 'Body',
  String app = 'Mail',
  String? channelName,
  String? channelId,
}) => AppNotification(
  id: 'id',
  packageName: 'com.example',
  appName: app,
  title: title,
  body: body,
  timestamp: DateTime(2026, 1, 1),
  channelName: channelName,
  channelId: channelId,
);

void main() {
  otpRegexTests();
  group('extractOtp', () {
    test('finds a code next to a keyword', () {
      expect(extractOtp('Bank', '482913 is your OTP for login'), '482913');
      expect(extractOtp('', 'Your verification code is 7391'), '7391');
      expect(extractOtp('Google', 'G-123456 is your Google code'), '123456');
    });

    test('joins a 3+3 code', () {
      expect(extractOtp('', 'Your code is 123 456'), '123456');
    });

    test('needs a keyword', () {
      expect(extractOtp('Delivery', 'Order 482913 shipped'), isNull);
    });

    test('skips money, percentages, decimals and long numbers', () {
      expect(extractOtp('', 'Code: pay Rs. 5000 now'), isNull);
      expect(extractOtp('', 'Code SAVE 2500% off'), isNull);
      expect(extractOtp('', 'Verification amount 1234.56'), isNull);
      expect(extractOtp('', 'Verify account 1234567890'), isNull);
    });

    test('takes the code, not the amount before it', () {
      expect(
        extractOtp('', 'Rs 2500 debited. OTP 654321 to confirm'),
        '654321',
      );
    });
  });

  group('notificationMatches', () {
    test('empty query matches everything', () {
      expect(notificationMatches(_n(), ''), isTrue);
      expect(notificationMatches(_n(), '   '), isTrue);
    });

    test('matches title, body, app and channel, ignoring case', () {
      final n = _n(
        title: 'Invoice ready',
        body: 'Total due Friday',
        app: 'Billing',
        channelName: 'Payments',
      );
      expect(notificationMatches(n, 'INVOICE'), isTrue);
      expect(notificationMatches(n, 'friday'), isTrue);
      expect(notificationMatches(n, 'billing'), isTrue);
      expect(notificationMatches(n, 'payments'), isTrue);
      expect(notificationMatches(n, 'refund'), isFalse);
    });

    test('every word must match, in any order', () {
      final n = _n(title: 'Invoice ready', app: 'Billing');
      expect(notificationMatches(n, 'billing invoice'), isTrue);
      expect(notificationMatches(n, 'billing refund'), isFalse);
    });
  });

  group('OtpCopyChip', () {
    testWidgets('copies the code and confirms', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OtpCopyChip(title: 'Bank', body: '482913 is your OTP'),
          ),
        ),
      );
      await tester.tap(find.text('Copy 482913'));
      await tester.pump();

      expect(copied, '482913');
      expect(find.text('Code copied'), findsOneWidget);
    });

    testWidgets('renders nothing without a code', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: OtpCopyChip(title: 'Hi', body: 'No code here')),
        ),
      );
      expect(find.byType(ActionChip), findsNothing);
    });
  });

  group('NotificationHistoryScreen search', () {
    Future<void> pump(WidgetTester tester) async {
      final provider = FakeNotificationProvider(
        isListening: true,
        history: [
          _n(title: 'Invoice ready', app: 'Billing'),
          _n(title: 'New follower', app: 'Social'),
        ],
      );
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationProvider>.value(
          value: provider,
          child: const MaterialApp(home: NotificationHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('filters the list and shows an empty state', (tester) async {
      await pump(tester);
      expect(find.text('Invoice ready'), findsOneWidget);
      expect(find.text('New follower'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'invoice');
      await tester.pumpAndSettle();
      expect(find.text('Invoice ready'), findsOneWidget);
      expect(find.text('New follower'), findsNothing);

      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No matches for "zzz".'), findsOneWidget);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('New follower'), findsOneWidget);
    });
  });
}

void otpRegexTests() {
  group('extractOtp (wider patterns)', () {
    String? x(String b, [String t = '']) => extractOtp(t, b);

    test('common phrasings', () {
      expect(x('Your OTP is 123456. Do not share.'), '123456');
      expect(x('OTP: 4821'), '4821');
      expect(x('Use 902133 as your login code'), '902133');
      expect(x('Your password reset code is 55 44 33'), isNull);
      expect(x('Security code 778899 for sign-in'), '778899');
      expect(x('654321 is your verification code'), '654321');
      expect(x('One-time password 8392015'), '8392015');
      expect(x('Your 2FA code: 112 233'), '112233');
    });

    test('prefixed and alphanumeric codes', () {
      expect(x('G-482913 is your Google verification code'), '482913');
      expect(x('Your login code is A1B2C3'), 'A1B2C3');
      expect(x('Your login code is HELLO'), isNull);
    });

    test('picks the number closest to the keyword', () {
      expect(x('Rs 2500 debited, ref 998877. OTP 654321 to confirm'), '654321');
      expect(x('Order 123456 placed. Your code is 7788'), '7788');
    });

    test('skips years, times, dates, card endings and phones', () {
      expect(x('New login on 12 Dec 2024'), isNull);
      expect(x('Login at 10:4530 from Delhi'), isNull);
      expect(x('Login on 12/05/2024 from Delhi'), isNull);
      expect(x('Card ending 4321 password changed'), isNull);
      expect(x('Verify +91 98765 43210'), isNull);
    });

    test('a year next to a keyword is still taken', () {
      expect(x('Your PIN is 2024'), '2024');
    });
  });
}

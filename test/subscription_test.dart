import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/subscription_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/subscription_provider.dart';
import 'package:notihub/screens/rules_screen.dart';
import 'package:notihub/services/ai_rule_client.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/services/subscription_service.dart';
import 'package:provider/provider.dart';

SubscriptionModel sub({
  SubscriptionStatus status = SubscriptionStatus.active,
  DateTime? endDate,
  DateTime? nextBillingDate,
  bool trial = false,
  String? token,
}) => SubscriptionModel(
  id: 'GPA.1',
  productId: 'notihub_monthly_premium',
  status: status,
  endDate: endDate,
  nextBillingDate: nextBillingDate,
  price: 1,
  currency: 'INR',
  isTrialPeriod: trial,
  purchaseToken: token,
);

class _Store implements NotificationStore {
  @override
  dynamic noSuchMethod(Invocation invocation) async => null;
}

class FakeGateway extends ChangeNotifier implements SubscriptionGateway {
  @override
  SubscriptionModel currentSubscription = SubscriptionModel.defaultFree;
  @override
  bool purchasePending = false;
  @override
  String? priceLabel;

  void push(SubscriptionModel s) {
    currentSubscription = s;
    notifyListeners();
  }

  @override
  Future<void> initialize() async {}
  @override
  Future<void> refreshSubscriptionStatus() async {}
  @override
  Future<bool> purchaseSubscription() async => true;
}

void main() {
  group('SubscriptionModel', () {
    final now = DateTime(2026, 1, 15);

    test('is premium only while active and before the end date', () {
      final s = sub(endDate: now.add(const Duration(days: 1)));
      expect(s.isPremiumAt(now), isTrue);
      expect(s.isPremiumAt(now.add(const Duration(days: 2))), isFalse);
    });

    test('falls back to the next billing date when there is no end date', () {
      final s = sub(nextBillingDate: now.add(const Duration(days: 1)));
      expect(s.isPremiumAt(now), isTrue);
      expect(s.isPremiumAt(now.add(const Duration(days: 1))), isFalse);
    });

    test('active with no expiry is not premium', () {
      expect(sub().isPremiumAt(now), isFalse);
    });

    test('a trial flag alone does not grant premium', () {
      final s = sub(status: SubscriptionStatus.free, trial: true);
      expect(s.isPremiumAt(now), isFalse);
    });

    test('inactive statuses are never premium', () {
      final end = now.add(const Duration(days: 5));
      for (final status in [
        SubscriptionStatus.free,
        SubscriptionStatus.expired,
        SubscriptionStatus.cancelled,
        SubscriptionStatus.pending,
      ]) {
        expect(sub(status: status, endDate: end).isPremiumAt(now), isFalse);
      }
    });

    test('isPremium is read at call time', () {
      final past = sub(
        endDate: DateTime.now().subtract(const Duration(days: 1)),
      );
      final future = sub(endDate: DateTime.now().add(const Duration(days: 1)));
      expect(past.isPremium, isFalse);
      expect(future.isPremium, isTrue);
    });

    test('purchase token survives JSON and copyWith', () {
      final s = sub(token: 'tok');
      final back = SubscriptionModel.fromJson(
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
      );
      expect(back.purchaseToken, 'tok');
      expect(s.copyWith(currency: 'USD').purchaseToken, 'tok');
      expect(SubscriptionModel.fromJson({'id': 'x'}).purchaseToken, isNull);
    });
  });

  group('SubscriptionProvider', () {
    test('follows later changes made by the service', () {
      final gateway = FakeGateway();
      final p = SubscriptionProvider(service: gateway);
      addTearDown(p.dispose);
      var notified = 0;
      p.addListener(() => notified++);
      expect(p.isPremium, isFalse);
      expect(p.purchaseToken, isNull);

      gateway.push(
        sub(
          endDate: DateTime.now().add(const Duration(days: 30)),
          token: 'tok',
        ),
      );
      expect(notified, 1);
      expect(p.isPremium, isTrue);
      expect(p.purchaseToken, 'tok');

      gateway.purchasePending = true;
      gateway.notifyListeners();
      expect(p.purchasePending, isTrue);
      expect(notified, 2);
    });

    test('an expired subscription is not premium', () {
      final gateway = FakeGateway();
      final p = SubscriptionProvider(service: gateway);
      addTearDown(p.dispose);
      gateway.push(
        sub(endDate: DateTime.now().subtract(const Duration(seconds: 1))),
      );
      expect(p.isPremium, isFalse);
    });

    test('dispose stops listening and does not touch the service', () {
      final gateway = FakeGateway();
      final p = SubscriptionProvider(service: gateway);
      p.dispose();
      expect(() => gateway.push(sub()), returnsNormally);
    });
  });

  group('RulesScreen subscription', () {
    Future<List<String>> pumpAndCreate(
      WidgetTester tester, {
      required FakeGateway gateway,
      required bool requirePremium,
      (int, String) response = (502, 'no'),
    }) async {
      final bodies = <String>[];
      final client = AiRuleClient(
        post: (_, body) async {
          bodies.add(body);
          return response;
        },
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<NotificationProvider>(
              create:
                  (_) => NotificationProvider(
                    autoInitialize: false,
                    enableSummaryNotificationUpdates: false,
                    store: _Store(),
                  ),
            ),
            ChangeNotifierProvider<SubscriptionProvider>(
              create: (_) => SubscriptionProvider(service: gateway),
            ),
          ],
          child: MaterialApp(
            routes: {'/subscription': (_) => const Text('subscription page')},
            home: RulesScreen(client: client, requirePremium: requirePremium),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'hide swiggy');
      await tester.tap(find.byTooltip('Create rule'));
      await tester.pumpAndSettle();
      return bodies;
    }

    testWidgets('sends the stored purchase token', (tester) async {
      final gateway =
          FakeGateway()
            ..currentSubscription = sub(
              endDate: DateTime.now().add(const Duration(days: 3)),
              token: 'play-token',
            );
      final bodies = await pumpAndCreate(
        tester,
        gateway: gateway,
        requirePremium: true,
      );
      expect(bodies, hasLength(1));
      expect(jsonDecode(bodies.single)['purchaseToken'], 'play-token');
    });

    testWidgets('offers the subscription page when not premium', (
      tester,
    ) async {
      final gateway = FakeGateway();
      final bodies = await pumpAndCreate(
        tester,
        gateway: gateway,
        requirePremium: true,
      );
      expect(bodies, isEmpty);
      expect(find.text('AI rules need a premium subscription.'), findsWidgets);
      await tester.tap(find.text('Upgrade'));
      await tester.pumpAndSettle();
      expect(find.text('subscription page'), findsOneWidget);
    });
  });
}

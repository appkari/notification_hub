import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notihub/models/subscription_model.dart';
import 'package:notihub/providers/notification_provider.dart';
import 'package:notihub/providers/subscription_provider.dart';
import 'package:notihub/screens/rules_screen.dart';
import 'package:notihub/services/ai_rule_client.dart';
import 'package:notihub/services/notification_store.dart';
import 'package:notihub/services/subscription_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

SubscriptionModel sub({
  SubscriptionStatus status = SubscriptionStatus.active,
  DateTime? endDate,
  DateTime? nextBillingDate,
  bool trial = false,
}) => SubscriptionModel(
  id: 'GPA.1',
  productId: 'notihub_monthly_premium',
  status: status,
  endDate: endDate,
  nextBillingDate: nextBillingDate,
  price: 1,
  currency: 'INR',
  isTrialPeriod: trial,
);

class _Store implements NotificationStore {
  @override
  Future<void> setSaved(String packageName, String id, bool saved) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) async => null;
}

class FakeGateway extends ChangeNotifier implements SubscriptionGateway {
  int listenerCount = 0;

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }

  @override
  SubscriptionModel currentSubscription = SubscriptionModel.defaultFree;
  @override
  bool purchasePending = false;
  @override
  String? priceLabel;
  @override
  String? purchaseToken;
  int refreshCount = 0;

  void push(SubscriptionModel s) {
    currentSubscription = s;
    notifyListeners();
  }

  @override
  Future<void> initialize() async {}
  @override
  Future<void> refreshSubscriptionStatus() async {
    refreshCount++;
  }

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

    test('legacy stored JSON still loads and stays premium', () {
      final end = DateTime.now().add(const Duration(days: 10));
      final s = SubscriptionModel.fromJson({
        'id': 'GPA.1',
        'productId': 'notihub_monthly_premium',
        'status': SubscriptionStatus.active.index,
        'startDate': DateTime.now().millisecondsSinceEpoch,
        'nextBillingDate': end.millisecondsSinceEpoch,
        'price': 1.0,
        'currency': 'INR',
      });
      expect(s.endDate, isNull);
      expect(s.isPremium, isTrue);
    });

    test('JSON never holds a purchase token and a legacy one is ignored', () {
      expect(sub().toJson().containsKey('purchaseToken'), isFalse);
      final back = SubscriptionModel.fromJson({
        ...sub().toJson(),
        'purchaseToken': 'legacy-tok',
      });
      expect(jsonEncode(back.toJson()), isNot(contains('legacy-tok')));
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

      gateway.purchaseToken = 'tok';
      gateway.push(sub(endDate: DateTime.now().add(const Duration(days: 30))));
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
      expect(gateway.listenerCount, 1);
      p.dispose();
      expect(gateway.listenerCount, 0);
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

    testWidgets('sends the in-memory purchase token', (tester) async {
      final gateway =
          FakeGateway()
            ..purchaseToken = 'play-token'
            ..currentSubscription = sub(
              endDate: DateTime.now().add(const Duration(days: 3)),
            );
      final bodies = await pumpAndCreate(
        tester,
        gateway: gateway,
        requirePremium: true,
      );
      expect(bodies, hasLength(1));
      expect(jsonDecode(bodies.single)['purchaseToken'], 'play-token');
    });

    testWidgets('sends no token and no banner when the gate is off', (
      tester,
    ) async {
      final gateway =
          FakeGateway()
            ..purchaseToken = 'play-token'
            ..currentSubscription = sub(
              endDate: DateTime.now().add(const Duration(days: 3)),
            );
      final bodies = await pumpAndCreate(
        tester,
        gateway: gateway,
        requirePremium: false,
      );
      expect(bodies, hasLength(1));
      expect(jsonDecode(bodies.single).containsKey('purchaseToken'), isFalse);
      expect(find.text('Upgrade'), findsNothing);
      expect(gateway.refreshCount, 0);
    });

    testWidgets('shows the banner on subscription_required even if premium', (
      tester,
    ) async {
      final gateway =
          FakeGateway()
            ..purchaseToken = 'play-token'
            ..currentSubscription = sub(
              endDate: DateTime.now().add(const Duration(days: 3)),
            );
      await pumpAndCreate(
        tester,
        gateway: gateway,
        requirePremium: true,
        response: (402, jsonEncode({'error': 'subscription_required'})),
      );
      expect(find.text('Upgrade'), findsOneWidget);
    });

    testWidgets('offline start: premium status but no token fails clearly', (
      tester,
    ) async {
      final gateway =
          FakeGateway()
            ..currentSubscription = sub(
              endDate: DateTime.now().add(const Duration(days: 3)),
            );
      final bodies = await pumpAndCreate(
        tester,
        gateway: gateway,
        requirePremium: true,
      );
      expect(bodies, isEmpty);
      expect(gateway.refreshCount, 1);
      expect(find.text(kUnverifiedMessage), findsOneWidget);
      expect(find.text('Upgrade'), findsNothing);
    });

    testWidgets('asks Play again and uses the token it returns', (
      tester,
    ) async {
      final gateway =
          _RefreshingGateway()
            ..currentSubscription = sub(
              endDate: DateTime.now().add(const Duration(days: 3)),
            );
      final bodies = await pumpAndCreate(
        tester,
        gateway: gateway,
        requirePremium: true,
      );
      expect(jsonDecode(bodies.single)['purchaseToken'], 'fresh-token');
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

  group('SubscriptionService', () {
    late FakeIap iap;
    late List<String> writes;
    late bool failWrites;
    late SubscriptionService service;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      iap = FakeIap();
      writes = [];
      failWrites = false;
      service = SubscriptionService.forTesting(
        iap,
        write: (json) async {
          if (failWrites) throw StateError('disk full');
          writes.add(json);
        },
      );
    });

    tearDown(() async {
      service.detach();
      await iap.close();
    });

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('completes only after a successful save', () async {
      await service.initialize();
      final purchase = iap.purchase('GPA.1', PurchaseStatus.purchased);
      iap.emit([purchase]);
      await settle();
      expect(writes, hasLength(1));
      expect(iap.completed, [purchase]);
      expect(service.purchaseToken, 'token-GPA.1');
      expect(service.currentSubscription.isPremium, isTrue);
      expect(service.currentSubscription.price, 1.0);
      expect(service.currentSubscription.currency, 'INR');
    });

    test(
      'a failed save leaves the purchase open and it can be redelivered',
      () async {
        await service.initialize();
        failWrites = true;
        final purchase = iap.purchase('GPA.1', PurchaseStatus.purchased);
        iap.emit([purchase]);
        await settle();
        expect(iap.completed, isEmpty);
        expect(service.currentSubscription.isPremium, isFalse);

        failWrites = false;
        iap.emit([purchase]);
        await settle();
        expect(iap.completed, [purchase]);
        expect(service.currentSubscription.isPremium, isTrue);
      },
    );

    test('pending sets the flag, canceled and error clear it', () async {
      await service.initialize();
      iap.emit([iap.purchase('GPA.1', PurchaseStatus.pending)]);
      await settle();
      expect(service.purchasePending, isTrue);

      final canceled = iap.purchase('GPA.1', PurchaseStatus.canceled);
      iap.emit([canceled]);
      await settle();
      expect(service.purchasePending, isFalse);
      expect(iap.completed, [canceled]);

      iap.emit([iap.purchase('GPA.1', PurchaseStatus.pending)]);
      await settle();
      final errored = iap.purchase('GPA.1', PurchaseStatus.error);
      iap.emit([errored]);
      await settle();
      expect(service.purchasePending, isFalse);
      expect(service.currentSubscription.isPremium, isFalse);
      expect(writes, isEmpty);
    });

    test('a restore of the same order does not extend the dates', () async {
      await service.initialize();
      iap.emit([iap.purchase('GPA.1', PurchaseStatus.purchased)]);
      await settle();
      final first = service.currentSubscription;

      await Future<void>.delayed(const Duration(milliseconds: 20));
      iap.emit([iap.purchase('GPA.1', PurchaseStatus.restored)]);
      await settle();
      final second = service.currentSubscription;
      expect(second.startDate, first.startDate);
      expect(second.endDate, first.endDate);
    });

    test('a new order id starts a new period', () async {
      await service.initialize();
      iap.emit([iap.purchase('GPA.1', PurchaseStatus.purchased)]);
      await settle();
      final first = service.currentSubscription;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      iap.emit([iap.purchase('GPA.2', PurchaseStatus.restored)]);
      await settle();
      expect(service.currentSubscription.id, 'GPA.2');
      expect(
        service.currentSubscription.endDate!.isAfter(first.endDate!),
        isTrue,
      );
    });

    test(
      'same order, locally expired: reactivates with a short grace',
      () async {
        final oldEnd = DateTime.now().subtract(const Duration(days: 2));
        SharedPreferences.setMockInitialValues({
          'subscription_data': jsonEncode(
            sub(
              status: SubscriptionStatus.active,
              endDate: oldEnd,
              nextBillingDate: oldEnd,
            ).toJson(),
          ),
        });
        await service.initialize();
        expect(service.currentSubscription.status, SubscriptionStatus.expired);
        expect(service.currentSubscription.isPremium, isFalse);

        iap.emit([iap.purchase('GPA.1', PurchaseStatus.restored)]);
        await settle();
        final s = service.currentSubscription;
        expect(s.isPremium, isTrue);
        expect(s.status, SubscriptionStatus.active);
        final left = s.endDate!.difference(DateTime.now());
        expect(left, lessThanOrEqualTo(SubscriptionService.graceAfterExpiry));
        expect(left, greaterThan(const Duration(days: 2)));
        expect(service.purchaseToken, 'token-GPA.1');
      },
    );

    test('loads the stored record before the stream is attached', () async {
      final end = DateTime.now().add(const Duration(days: 5));
      SharedPreferences.setMockInitialValues({
        'subscription_data': jsonEncode(
          sub(endDate: end, nextBillingDate: end).toJson(),
        ),
      });
      iap.onListen = () => expect(service.currentSubscription.id, 'GPA.1');
      await service.initialize();
      expect(iap.listened, isTrue);
    });

    group('purchase token is memory only', () {
      Map<String, dynamic> legacyRecord(DateTime end) => {
        ...sub(endDate: end, nextBillingDate: end).toJson(),
        'purchaseToken': 'legacy-secret',
      };

      test('persisted JSON never contains the token', () async {
        await service.initialize();
        iap.emit([iap.purchase('GPA.1', PurchaseStatus.purchased)]);
        await settle();
        iap.emit([iap.purchase('GPA.1', PurchaseStatus.restored)]);
        await settle();
        expect(writes, isNotEmpty);
        expect(service.purchaseToken, 'token-GPA.1');
        for (final json in writes) {
          expect(json, isNot(contains('token-GPA.1')));
          expect(
            (jsonDecode(json) as Map<String, dynamic>).containsKey(
              'purchaseToken',
            ),
            isFalse,
          );
        }
      });

      test('a legacy record is rewritten without the token', () async {
        final end = DateTime.now().add(const Duration(days: 5));
        SharedPreferences.setMockInitialValues({
          'subscription_data': jsonEncode(legacyRecord(end)),
        });
        iap.available = false;
        await service.initialize();

        expect(writes, hasLength(1));
        expect(writes.single, isNot(contains('legacy-secret')));
        final saved = jsonDecode(writes.single) as Map<String, dynamic>;
        expect(saved.containsKey('purchaseToken'), isFalse);
        final back = SubscriptionModel.fromJson(saved);
        expect(back.status, SubscriptionStatus.active);
        expect(back.id, 'GPA.1');
        expect(
          back.endDate!.millisecondsSinceEpoch,
          end.millisecondsSinceEpoch,
        );
        expect(service.currentSubscription.isPremium, isTrue);
        expect(service.purchaseToken, isNull);

        // Loading the cleaned record again changes nothing.
        SharedPreferences.setMockInitialValues({
          'subscription_data': writes.single,
        });
        await service.refreshSubscriptionStatus();
        expect(writes, hasLength(1));
      });

      test('a legacy record is cleaned in real SharedPreferences', () async {
        final end = DateTime.now().add(const Duration(days: 5));
        SharedPreferences.setMockInitialValues({
          'subscription_data': jsonEncode(legacyRecord(end)),
        });
        final real = SubscriptionService.forTesting(
          FakeIap()..available = false,
        );
        addTearDown(real.detach);
        await real.initialize();
        final prefs = await SharedPreferences.getInstance();
        final stored = prefs.getString('subscription_data')!;
        expect(stored, isNot(contains('legacy-secret')));
        expect(stored, isNot(contains('purchaseToken')));
        expect(real.currentSubscription.isPremium, isTrue);
      });

      test('a failed rewrite keeps the status and never throws', () async {
        final end = DateTime.now().add(const Duration(days: 5));
        SharedPreferences.setMockInitialValues({
          'subscription_data': jsonEncode(legacyRecord(end)),
        });
        failWrites = true;
        iap.available = false;
        await service.initialize();
        expect(service.currentSubscription.isPremium, isTrue);
        expect(service.purchaseToken, isNull);
      });

      test('an expired legacy record is cleaned and marked expired', () async {
        final past = DateTime.now().subtract(const Duration(days: 2));
        SharedPreferences.setMockInitialValues({
          'subscription_data': jsonEncode(legacyRecord(past)),
        });
        iap.available = false;
        await service.initialize();
        expect(service.currentSubscription.status, SubscriptionStatus.expired);
        expect(writes.single, isNot(contains('legacy-secret')));
      });

      test('a garbage record falls back to free without throwing', () async {
        SharedPreferences.setMockInitialValues({'subscription_data': '{oops'});
        iap.available = false;
        await service.initialize();
        expect(service.currentSubscription.status, SubscriptionStatus.free);
        expect(writes, isEmpty);
      });

      test('the token is in memory after the restore at start', () async {
        final end = DateTime.now().add(const Duration(days: 5));
        SharedPreferences.setMockInitialValues({
          'subscription_data': jsonEncode(legacyRecord(end)),
        });
        iap.owned = [iap.purchase('GPA.1', PurchaseStatus.restored)];
        await service.initialize();
        await settle();
        expect(service.purchaseToken, 'token-GPA.1');
        expect(service.currentSubscription.isPremium, isTrue);
        for (final json in writes) {
          expect(json, isNot(contains('token-GPA.1')));
          expect(json, isNot(contains('legacy-secret')));
        }
      });

      test('offline start keeps the status and gives no token', () async {
        final end = DateTime.now().add(const Duration(days: 5));
        SharedPreferences.setMockInitialValues({
          'subscription_data': jsonEncode(
            sub(endDate: end, nextBillingDate: end).toJson(),
          ),
        });
        iap.available = false;
        await service.initialize();
        expect(service.currentSubscription.isPremium, isTrue);
        expect(service.purchaseToken, isNull);

        iap.available = true;
        iap.restoreThrows = true;
        await service.refreshSubscriptionStatus();
        expect(service.currentSubscription.isPremium, isTrue);
        expect(service.purchaseToken, isNull);
      });

      test('refresh asks Play again and picks up the token', () async {
        final end = DateTime.now().add(const Duration(days: 5));
        SharedPreferences.setMockInitialValues({
          'subscription_data': jsonEncode(
            sub(endDate: end, nextBillingDate: end).toJson(),
          ),
        });
        iap.available = false;
        await service.initialize();
        expect(service.purchaseToken, isNull);

        iap.available = true;
        iap.owned = [iap.purchase('GPA.1', PurchaseStatus.restored)];
        await service.refreshSubscriptionStatus();
        expect(service.purchaseToken, 'token-GPA.1');
      });

      test('a restart clears the token until the restore runs', () async {
        await service.initialize();
        iap.emit([iap.purchase('GPA.1', PurchaseStatus.purchased)]);
        await settle();
        expect(service.purchaseToken, 'token-GPA.1');
        final saved = writes.last;

        // New process: same stored record, new service, nothing in memory.
        SharedPreferences.setMockInitialValues({'subscription_data': saved});
        final secondIap = FakeIap()..available = false;
        final restarted = SubscriptionService.forTesting(
          secondIap,
          write: (_) async {},
        );
        addTearDown(() async {
          restarted.detach();
          await secondIap.close();
        });
        await restarted.initialize();
        expect(restarted.currentSubscription.isPremium, isTrue);
        expect(restarted.purchaseToken, isNull);

        secondIap.available = true;
        secondIap.owned = [
          secondIap.purchase('GPA.1', PurchaseStatus.restored),
        ];
        await restarted.refreshSubscriptionStatus();
        expect(restarted.purchaseToken, 'token-GPA.1');
      });
    });
  });
}

class _RefreshingGateway extends FakeGateway {
  @override
  Future<void> refreshSubscriptionStatus() async {
    refreshCount++;
    purchaseToken = 'fresh-token';
  }
}

class FakeIap implements InAppPurchase {
  final StreamController<List<PurchaseDetails>> _controller =
      StreamController<List<PurchaseDetails>>.broadcast();
  final List<PurchaseDetails> completed = [];
  void Function()? onListen;
  bool listened = false;
  bool available = true;
  bool restoreThrows = false;

  /// What Play reports as owned; delivered on the stream by a restore.
  List<PurchaseDetails> owned = [];

  PurchaseDetails purchase(String id, PurchaseStatus status) {
    return PurchaseDetails(
      purchaseID: id,
      productID: 'notihub_monthly_premium',
      verificationData: PurchaseVerificationData(
        localVerificationData: 'local',
        serverVerificationData: 'token-$id',
        source: 'google_play',
      ),
      transactionDate: '0',
      status: status,
    )..pendingCompletePurchase = true;
  }

  void emit(List<PurchaseDetails> list) => _controller.add(list);
  Future<void> close() => _controller.close();

  @override
  Stream<List<PurchaseDetails>> get purchaseStream {
    listened = true;
    onListen?.call();
    return _controller.stream;
  }

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<ProductDetailsResponse> queryProductDetails(
    Set<String> identifiers,
  ) async => ProductDetailsResponse(
    productDetails: [
      ProductDetails(
        id: 'notihub_monthly_premium',
        title: 'Premium',
        description: 'Premium',
        price: 'Rs 1.00',
        rawPrice: 1.0,
        currencyCode: 'INR',
      ),
    ],
    notFoundIDs: const [],
  );

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    if (restoreThrows) throw StateError('play unreachable');
    if (owned.isNotEmpty) _controller.add(owned);
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async {
    completed.add(purchase);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

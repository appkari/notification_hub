import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/subscription_model.dart';

/// What the provider needs from the subscription backend. Lets tests inject a
/// fake instead of the Play-backed [SubscriptionService].
abstract interface class SubscriptionGateway implements Listenable {
  SubscriptionModel get currentSubscription;
  bool get purchasePending;

  /// Store price text for the monthly product (for example "Rs 1.00"), or null
  /// when the store has not returned the product.
  String? get priceLabel;

  Future<void> initialize();
  Future<void> refreshSubscriptionStatus();
  Future<bool> purchaseSubscription();
}

/// Process-wide singleton. It notifies listeners whenever the subscription or
/// the pending state changes, including purchases and restores that arrive
/// later on the purchase stream.
class SubscriptionService extends ChangeNotifier
    implements SubscriptionGateway {
  static final SubscriptionService _instance = SubscriptionService._internal();
  factory SubscriptionService() => _instance;
  SubscriptionService._internal()
    : _inAppPurchase = InAppPurchase.instance,
      _writeOverride = null;

  /// Builds a separate instance around a fake store. Tests only.
  @visibleForTesting
  SubscriptionService.forTesting(
    InAppPurchase inAppPurchase, {
    Future<void> Function(String json)? write,
  }) : _inAppPurchase = inAppPurchase,
       _writeOverride = write;

  /// Replaces the SharedPreferences write. Tests only.
  final Future<void> Function(String json)? _writeOverride;

  // Privacy note: the stored record includes the Play purchase token. It lives
  // in SharedPreferences, which Android auto backup includes. A token is only
  // useful together with this app's Worker and Google verification, and backup
  // is left on so user data survives a device move. Excluding a single key from
  // auto backup is not possible.
  static const String _prefsKey = 'subscription_data';

  /// Extra time given when Play still reports an order that the local record
  /// has marked as expired. The local expiry is only an estimate.
  static const Duration graceAfterExpiry = Duration(days: 3);

  final InAppPurchase _inAppPurchase;
  StreamSubscription<List<PurchaseDetails>>? _subscription;
  bool _subscriptionAttached = false;
  bool _isInitialized = false;
  Future<void> _purchaseQueue = Future<void>.value();

  // Product IDs for your subscription
  static const String monthlySubscriptionId = 'notihub_monthly_premium';
  static const Set<String> productIds = {monthlySubscriptionId};

  /// Length of one billing period. Play does not tell the app the real expiry;
  /// the Worker checks the purchase token with Google.
  static const Duration billingPeriod = Duration(days: 30);

  List<ProductDetails> _products = [];
  bool _isAvailable = false;
  bool _purchasePending = false;

  // Subscription status
  SubscriptionModel _currentSubscription = SubscriptionModel.defaultFree;

  // Getters
  List<ProductDetails> get products => _products;
  bool get isAvailable => _isAvailable;
  @override
  bool get purchasePending => _purchasePending;
  @override
  SubscriptionModel get currentSubscription => _currentSubscription;

  @override
  String? get priceLabel {
    for (final product in _products) {
      if (product.id == monthlySubscriptionId) return product.price;
    }
    return null;
  }

  void _attach() {
    if (_subscriptionAttached) return;
    _subscription = _inAppPurchase.purchaseStream.listen(
      _onPurchaseUpdated,
      onDone: _updateStreamOnDone,
      onError: _updateStreamOnError,
    );
    _subscriptionAttached = true;
  }

  // Initialize the service
  @override
  Future<void> initialize() async {
    if (_isInitialized) {
      return;
    }

    // Load the stored subscription before attaching to the stream, so a purchase
    // event cannot be handled against the empty default record.
    await _enqueue(_loadSubscriptionStatus);
    _attach();
    await _initStoreInfo();
    _isInitialized = true;
    notifyListeners();
  }

  @override
  Future<void> refreshSubscriptionStatus() async {
    await _enqueue(_loadSubscriptionStatus);
    notifyListeners();
  }

  /// Runs [task] after everything queued before it. Purchase handling, loads
  /// and saves all go through here so they never interleave.
  Future<T> _enqueue<T>(Future<T> Function() task) {
    final result = _purchaseQueue.then((_) => task());
    _purchaseQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _initStoreInfo() async {
    final bool isAvailable = await _inAppPurchase.isAvailable();
    if (!isAvailable) {
      _isAvailable = isAvailable;
      _products = [];
      _purchasePending = false;
      return;
    }

    final ProductDetailsResponse productDetailResponse = await _inAppPurchase
        .queryProductDetails(productIds);

    _isAvailable = isAvailable;
    _products = productDetailResponse.productDetails;
    if (productDetailResponse.error != null ||
        productDetailResponse.productDetails.isEmpty) {
      _purchasePending = false;
      return;
    }

    // Restore purchases
    await _restorePurchases();
  }

  Future<void> _restorePurchases() async {
    try {
      await _inAppPurchase.restorePurchases();
    } catch (e) {
      debugPrint('Error restoring purchases: $e');
    }
  }

  @override
  Future<bool> purchaseSubscription() async {
    ProductDetails? productDetails;
    for (final product in _products) {
      if (product.id == monthlySubscriptionId) productDetails = product;
    }
    if (productDetails == null) {
      return false;
    }

    final PurchaseParam purchaseParam = PurchaseParam(
      productDetails: productDetails,
    );

    try {
      final bool success = await _inAppPurchase.buyNonConsumable(
        purchaseParam: purchaseParam,
      );
      return success;
    } catch (e) {
      debugPrint('Error purchasing subscription: $e');
      return false;
    }
  }

  void _onPurchaseUpdated(List<PurchaseDetails> purchaseDetailsList) {
    // Handle batches one after another so saves and completions do not
    // interleave.
    _enqueue(() async {
      for (final PurchaseDetails purchaseDetails in purchaseDetailsList) {
        try {
          await _handlePurchaseUpdate(purchaseDetails);
        } catch (e) {
          debugPrint('Error handling purchase update: $e');
        }
      }
    });
  }

  Future<void> _handlePurchaseUpdate(PurchaseDetails purchaseDetails) async {
    switch (purchaseDetails.status) {
      case PurchaseStatus.pending:
        _purchasePending = true;
        notifyListeners();
        return;
      case PurchaseStatus.error:
        debugPrint('Purchase error: ${purchaseDetails.error}');
        _purchasePending = false;
        notifyListeners();
      case PurchaseStatus.canceled:
        _purchasePending = false;
        notifyListeners();
      case PurchaseStatus.purchased:
      case PurchaseStatus.restored:
        try {
          await _verifyPurchase(purchaseDetails);
        } finally {
          _purchasePending = false;
          notifyListeners();
        }
    }
    // Only reached when the save did not throw. A purchase that is not
    // completed is delivered again on the next launch.
    if (purchaseDetails.pendingCompletePurchase) {
      await _inAppPurchase.completePurchase(purchaseDetails);
    }
  }

  Future<void> _verifyPurchase(PurchaseDetails purchaseDetails) async {
    // Real verification happens on the Worker with the purchase token.
    if (purchaseDetails.productID != monthlySubscriptionId) return;

    final token = purchaseDetails.verificationData.serverVerificationData;
    ProductDetails? product;
    for (final p in _products) {
      if (p.id == monthlySubscriptionId) product = p;
    }
    final previous = _currentSubscription;
    final purchaseId = purchaseDetails.purchaseID;
    final now = DateTime.now();
    // The same order seen again (a restore on launch) keeps its dates. A new
    // order id means a new purchase or a renewal and starts a new period.
    final sameOrder =
        previous.productId == monthlySubscriptionId &&
        (purchaseId != null
            ? previous.id == purchaseId
            : previous.purchaseToken == token);

    final SubscriptionModel next;
    if (sameOrder) {
      final expiry = previous.expiry;
      final locallyExpired =
          previous.status != SubscriptionStatus.active ||
          (expiry != null && !expiry.isAfter(now));
      if (locallyExpired) {
        // Play still reports this order as owned, so the local estimate ran
        // out too early. Give a short grace, not a full period.
        final base = expiry != null && expiry.isAfter(now) ? expiry : now;
        final end = base.add(graceAfterExpiry);
        next = previous.copyWith(
          status: SubscriptionStatus.active,
          endDate: end,
          nextBillingDate: end,
          purchaseToken: token,
          price: product?.rawPrice,
          currency: product?.currencyCode,
        );
      } else {
        next = previous.copyWith(
          purchaseToken: token,
          price: product?.rawPrice,
          currency: product?.currencyCode,
        );
      }
    } else {
      final end = now.add(billingPeriod);
      next = SubscriptionModel(
        id: purchaseId ?? 'unknown',
        productId: purchaseDetails.productID,
        status: SubscriptionStatus.active,
        startDate: now,
        endDate: end,
        nextBillingDate: end,
        price: product?.rawPrice ?? 0.0,
        currency: product?.currencyCode ?? '',
        purchaseToken: token,
      );
    }

    // Save first. If it throws, the in-memory record is unchanged and the
    // purchase is not completed, so Play delivers it again.
    await _saveSubscriptionStatus(next);
    _currentSubscription = next;
    notifyListeners();
    debugPrint('Subscription updated: ${_currentSubscription.id}');
  }

  Future<void> _saveSubscriptionStatus(SubscriptionModel model) async {
    final json = jsonEncode(model.toJson());
    final override = _writeOverride;
    if (override != null) {
      await override(json);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, json);
  }

  Future<void> _loadSubscriptionStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final subscriptionDataString = prefs.getString(_prefsKey);

    if (subscriptionDataString != null) {
      try {
        final subscriptionData =
            jsonDecode(subscriptionDataString) as Map<String, dynamic>;
        _currentSubscription = SubscriptionModel.fromJson(subscriptionData);

        final expiry = _currentSubscription.expiry;
        if (_currentSubscription.status == SubscriptionStatus.active &&
            expiry != null &&
            expiry.isBefore(DateTime.now())) {
          _currentSubscription = _currentSubscription.copyWith(
            status: SubscriptionStatus.expired,
          );
          await _saveSubscriptionStatus(_currentSubscription);
        }
      } catch (e) {
        debugPrint('Error loading subscription status: $e');
        _currentSubscription = SubscriptionModel.defaultFree;
      }
    }
  }

  void _updateStreamOnDone() {
    _subscription?.cancel();
    _subscription = null;
    _subscriptionAttached = false;
    // Let the next initialize() attach to the stream again.
    _isInitialized = false;
  }

  void _updateStreamOnError(dynamic error) {
    debugPrint('Purchase stream error: $error');
    _purchasePending = false;
    notifyListeners();
  }

  /// Stops listening to the purchase stream. The service is a process-wide
  /// singleton, so only app shutdown or tests call this; providers must not.
  void detach() {
    _subscription?.cancel();
    _subscription = null;
    _subscriptionAttached = false;
    _isInitialized = false;
  }
}

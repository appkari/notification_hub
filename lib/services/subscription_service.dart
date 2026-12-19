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
  SubscriptionService._internal();

  static const String _prefsKey = 'subscription_data';

  final InAppPurchase _inAppPurchase = InAppPurchase.instance;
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

    _attach();
    // Load the stored subscription first so the restore below can see it and
    // keep its dates.
    await _loadSubscriptionStatus();
    await _initStoreInfo();
    _isInitialized = true;
    notifyListeners();
  }

  @override
  Future<void> refreshSubscriptionStatus() async {
    await _loadSubscriptionStatus();
    notifyListeners();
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
    _purchaseQueue = _purchaseQueue.then((_) async {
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
    // The same order seen again (a restore on launch) keeps its dates. A new
    // order id means a new purchase or a renewal and starts a new period.
    final sameOrder =
        previous.productId == monthlySubscriptionId &&
        (purchaseId != null
            ? previous.id == purchaseId
            : previous.purchaseToken == token);

    if (sameOrder) {
      _currentSubscription = previous.copyWith(
        purchaseToken: token,
        price: product?.rawPrice,
        currency: product?.currencyCode,
      );
    } else {
      final now = DateTime.now();
      final end = now.add(billingPeriod);
      _currentSubscription = SubscriptionModel(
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

    await _saveSubscriptionStatus();
    notifyListeners();
    debugPrint('Subscription updated: ${_currentSubscription.id}');
  }

  Future<void> _saveSubscriptionStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final subscriptionData = _currentSubscription.toJson();
    await prefs.setString(_prefsKey, jsonEncode(subscriptionData));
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
          await _saveSubscriptionStatus();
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

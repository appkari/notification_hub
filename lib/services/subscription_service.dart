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

  /// Google Play purchase token for the current subscription, held in memory
  /// only. Null until Play has delivered the purchase in this process, so it is
  /// null after a restart until the restore runs, and stays null when Play
  /// cannot be reached.
  String? get purchaseToken;

  /// Store price text for the monthly product (for example "Rs 1.00"), or null
  /// when the store has not returned the product.
  String? get priceLabel;

  Future<void> initialize();
  Future<void> refreshSubscriptionStatus();

  /// Asks Play again for the current purchase: refreshes the in-memory token,
  /// picks up a purchase made elsewhere and drops premium that Play no longer
  /// reports (refund, revocation). With [throttled] (app resume) it runs at
  /// most once per throttle window, and a restore already in flight is joined,
  /// not repeated. Does nothing when the store cannot be reached (the stored
  /// record is kept). Never throws and does not report loading state.
  Future<void> refreshFromPlay({bool throttled = false});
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
      _writeOverride = null,
      _now = DateTime.now,
      _resumeThrottle = resumeRestoreThrottle;

  /// Builds a separate instance around a fake store. Tests only.
  @visibleForTesting
  SubscriptionService.forTesting(
    InAppPurchase inAppPurchase, {
    Future<void> Function(String json)? write,
    DateTime Function()? now,
    Duration? resumeThrottle,
  }) : _inAppPurchase = inAppPurchase,
       _writeOverride = write,
       _now = now ?? DateTime.now,
       _resumeThrottle = resumeThrottle ?? resumeRestoreThrottle;

  /// Minimum time between restores started by an app resume.
  static const Duration resumeRestoreThrottle = Duration(minutes: 5);

  final DateTime Function() _now;
  final Duration _resumeThrottle;
  Future<void>? _restoreInFlight;
  DateTime? _lastRestoreAt;
  bool _restoreSawPurchase = false;
  bool _restoreSawError = false;

  /// Replaces the SharedPreferences write. Tests only.
  final Future<void> Function(String json)? _writeOverride;

  // Privacy note: the Play purchase token is never written to disk (auto backup
  // is off, so nothing here is copied to the cloud either). The stored record
  // keeps only status, product and order ids, dates and price. The token is
  // held in [_purchaseToken] and comes back from Play Billing (restore) at app
  // start and on resume.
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

  // In memory only. Never persisted, never part of [SubscriptionModel].
  String? _purchaseToken;

  // Getters
  List<ProductDetails> get products => _products;
  bool get isAvailable => _isAvailable;
  @override
  bool get purchasePending => _purchasePending;
  @override
  SubscriptionModel get currentSubscription => _currentSubscription;
  @override
  String? get purchaseToken => _purchaseToken;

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
    await refreshFromPlay();
  }

  @override
  Future<void> refreshFromPlay({bool throttled = false}) async {
    if (!_subscriptionAttached) return;
    final inFlight = _restoreInFlight;
    if (inFlight != null) return inFlight;
    final last = _lastRestoreAt;
    if (throttled &&
        last != null &&
        _now().difference(last) < _resumeThrottle) {
      return;
    }
    if (!await _isStoreAvailable()) return;
    await _restorePurchases();
  }

  Future<bool> _isStoreAvailable() async {
    try {
      return await _inAppPurchase.isAvailable();
    } catch (e) {
      debugPrint('Error checking the store: $e');
      return false;
    }
  }

  /// Runs [task] after everything queued before it. Purchase handling, loads
  /// and saves all go through here so they never interleave.
  Future<T> _enqueue<T>(Future<T> Function() task) {
    final result = _purchaseQueue.then((_) => task());
    _purchaseQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _initStoreInfo() async {
    final bool isAvailable = await _isStoreAvailable();
    if (!isAvailable) {
      _isAvailable = isAvailable;
      _products = [];
      _purchasePending = false;
      return;
    }

    _isAvailable = isAvailable;
    try {
      final ProductDetailsResponse productDetailResponse = await _inAppPurchase
          .queryProductDetails(productIds);
      _products = productDetailResponse.productDetails;
      if (productDetailResponse.error != null) _products = [];
    } catch (e) {
      debugPrint('Error loading products: $e');
      _products = [];
    }
    _purchasePending = false;

    // Restore purchases, also when the product list could not be loaded.
    await _restorePurchases();
  }

  /// One restore at a time: a second caller joins the one in flight. Waits for
  /// the purchase events the restore delivers. A restore that completes and
  /// reports no purchase for the product drops the in-memory token and the
  /// stored premium record, so a refunded or revoked subscription does not stay
  /// premium. A restore that fails (store not reached) changes nothing.
  Future<void> _restorePurchases() {
    return _restoreInFlight ??= _runRestore().whenComplete(() {
      _restoreInFlight = null;
    });
  }

  Future<void> _runRestore() async {
    _lastRestoreAt = _now();
    _restoreSawPurchase = false;
    _restoreSawError = false;
    var completed = false;
    try {
      await _inAppPurchase.restorePurchases();
      completed = true;
    } catch (e) {
      debugPrint('Error restoring purchases: $e');
    }
    await Future<void>.delayed(Duration.zero);
    await _purchaseQueue;
    if (completed && !_restoreSawPurchase && !_restoreSawError) {
      await _enqueue(_dropPremium);
    }
  }

  /// Play completed a restore without the monthly product: forget the token
  /// and the premium record. Runs on the purchase queue.
  Future<void> _dropPremium() async {
    // Checked again here, on the queue: a purchase event that was queued after
    // the restore looked (a fresh purchase racing the restore) was handled
    // before this task runs, and must not be wiped.
    if (_restoreSawPurchase || _restoreSawError) return;
    final hadToken = _purchaseToken != null;
    _purchaseToken = null;
    final record = _currentSubscription;
    final changed = hadToken || record.status != SubscriptionStatus.free;
    if (record.status != SubscriptionStatus.free) {
      try {
        await _saveSubscriptionStatus(SubscriptionModel.defaultFree);
        _currentSubscription = SubscriptionModel.defaultFree;
      } catch (e) {
        // Keep the record; the next restore tries again.
        debugPrint('Error clearing subscription status: $e');
      }
    }
    if (changed) notifyListeners();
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
    try {
      switch (purchaseDetails.status) {
        case PurchaseStatus.pending:
          _purchasePending = true;
          notifyListeners();
        case PurchaseStatus.error:
          debugPrint('Purchase error: ${purchaseDetails.error}');
          _restoreSawError = true;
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
    } finally {
      // Always acknowledge, even when saving failed: Play refunds a purchase
      // that is not acknowledged within 3 days. The next restore rebuilds the
      // record from what Play still reports.
      // A pending purchase is not acknowledged yet (Play rejects it); the
      // purchased event that follows is.
      if (purchaseDetails.status != PurchaseStatus.pending &&
          purchaseDetails.pendingCompletePurchase) {
        try {
          await _inAppPurchase.completePurchase(purchaseDetails);
        } catch (e) {
          debugPrint('Error completing purchase: $e');
        }
      }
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
    // Without an order id the record was stored as 'unknown', so the same
    // comparison works after a restart and does not depend on the token.
    final sameOrder =
        previous.productId == monthlySubscriptionId &&
        previous.id == (purchaseId ?? 'unknown');
    _restoreSawPurchase = true;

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
          price: product?.rawPrice,
          currency: product?.currencyCode,
        );
      } else {
        next = previous.copyWith(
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
      );
    }

    // The token is memory only, so it can be kept even if saving fails. If the
    // save throws, the in-memory record is unchanged; the purchase is still
    // acknowledged and the next restore tries to save it again.
    if (token.isNotEmpty) _purchaseToken = token;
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
    if (subscriptionDataString == null) return;

    SubscriptionModel loaded;
    var hadLegacyToken = false;
    try {
      final subscriptionData =
          jsonDecode(subscriptionDataString) as Map<String, dynamic>;
      hadLegacyToken = subscriptionData.containsKey('purchaseToken');
      loaded = SubscriptionModel.fromJson(subscriptionData);
    } catch (e) {
      debugPrint('Error loading subscription status: $e');
      _currentSubscription = SubscriptionModel.defaultFree;
      return;
    }

    var needsWrite = hadLegacyToken;
    final expiry = loaded.expiry;
    if (loaded.status == SubscriptionStatus.active &&
        expiry != null &&
        expiry.isBefore(DateTime.now())) {
      loaded = loaded.copyWith(status: SubscriptionStatus.expired);
      needsWrite = true;
    }
    _currentSubscription = loaded;

    // Older versions stored the purchase token here. Rewrite the record without
    // it (the model has no token field). A failed write must not lose the
    // loaded status; the rewrite is tried again on the next load.
    if (needsWrite) {
      try {
        await _saveSubscriptionStatus(loaded);
      } catch (e) {
        debugPrint('Error rewriting subscription status: $e');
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
    _purchaseToken = null;
  }
}

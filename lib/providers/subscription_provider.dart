import 'package:flutter/foundation.dart';
import '../models/subscription_model.dart';
import '../services/subscription_service.dart';

class SubscriptionProvider with ChangeNotifier {
  /// [service] is replaceable in tests. The default is the process-wide
  /// [SubscriptionService]; this provider never shuts it down.
  SubscriptionProvider({SubscriptionGateway? service})
    : _subscriptionService = service ?? SubscriptionService() {
    _subscriptionService.addListener(_onServiceChanged);
  }

  final SubscriptionGateway _subscriptionService;

  bool _isLoading = false;
  bool _disposed = false;
  String? _error;

  // Getters
  SubscriptionModel get currentSubscription =>
      _subscriptionService.currentSubscription;
  bool get isLoading => _isLoading;
  bool get purchasePending => _subscriptionService.purchasePending;
  String? get error => _error;

  /// Computed from the end date on every read.
  bool get isPremium => currentSubscription.isPremium;
  bool get isSubscriptionActive => currentSubscription.isActive;

  /// Store price text for the monthly plan, or null when not loaded.
  String? get priceLabel => _subscriptionService.priceLabel;

  /// Play purchase token to send to the Worker, or null when none is stored.
  String? get purchaseToken {
    final token = currentSubscription.purchaseToken;
    return token == null || token.isEmpty ? null : token;
  }

  void _onServiceChanged() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      await _subscriptionService.initialize();
      _error = null;
    } catch (e) {
      _error = 'Failed to initialize subscription service: $e';
      debugPrint(_error);
    } finally {
      _isLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> purchaseSubscription() async {
    if (_isLoading) return false;

    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final requestStarted = await _subscriptionService.purchaseSubscription();
      if (requestStarted) {
        _error = null;
      } else {
        _error = 'Failed to purchase subscription';
      }
      return requestStarted;
    } catch (e) {
      _error = 'Error purchasing subscription: $e';
      debugPrint(_error);
      return false;
    } finally {
      _isLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> refreshSubscriptionStatus() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      await _subscriptionService.refreshSubscriptionStatus();
      _error = null;
    } catch (e) {
      _error = 'Failed to refresh subscription status: $e';
      debugPrint(_error);
    } finally {
      _isLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _subscriptionService.removeListener(_onServiceChanged);
    super.dispose();
  }
}

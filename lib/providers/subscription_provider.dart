import 'package:flutter/widgets.dart';
import '../models/subscription_model.dart';
import '../services/subscription_service.dart';

class SubscriptionProvider with ChangeNotifier, WidgetsBindingObserver {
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
  bool get isSubscriptionActive => isPremium;

  /// Store price text for the monthly plan, or null when not loaded.
  String? get priceLabel => _subscriptionService.priceLabel;

  /// Play purchase token to send to the Worker. It is held in memory by the
  /// service, never stored, so it is null until Play has delivered the purchase
  /// in this process (and stays null when Play cannot be reached).
  String? get purchaseToken {
    final token = _subscriptionService.purchaseToken;
    return token == null || token.isEmpty ? null : token;
  }

  /// The token at request time. When it is missing, asks Play once more
  /// (restore) before giving up. Never throws; null means "not verified".
  Future<String?> purchaseTokenForRequest() async {
    if (purchaseToken == null) {
      try {
        await _subscriptionService.refreshFromPlay();
      } catch (e) {
        debugPrint('Could not refresh the purchase token: $e');
      }
    }
    return purchaseToken;
  }

  /// Looks at Play again when the app returns to the foreground, so the token
  /// is current without being stored, picks up a purchase made elsewhere and
  /// drops premium that Play no longer reports. The service throttles repeats
  /// and joins a restore already running. This does not touch [isLoading].
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _subscriptionService.refreshFromPlay(throttled: true).catchError((
        Object e,
      ) {
        debugPrint('Resume refresh failed: $e');
      });
    }
  }

  bool _observing = false;

  void _onServiceChanged() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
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
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
    _subscriptionService.removeListener(_onServiceChanged);
    super.dispose();
  }
}

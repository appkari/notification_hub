import '../models/notification_model.dart' show AppNotification;
import '../utils/widget_summary.dart' show WidgetSummary;
import 'home_widget_sync.dart' show HomeWidgetSync;

/// Pushes what the list shows out to the platform: the home screen widget and
/// the persistent summary notification. A plain collaborator of the provider;
/// it reads the list through callbacks and never notifies, the provider does.
class SummarySync {
  SummarySync({
    required HomeWidgetSync widgetSync,
    required List<AppNotification> Function() visible,
    required Future<void> Function({
      required int count,
      required List<String> packages,
    })
    updateSummaryNotification,
    required bool Function() isDisposed,
    required bool summaryNotificationEnabled,
  }) : _widgetSync = widgetSync,
       _visible = visible,
       _updateSummaryNotification = updateSummaryNotification,
       _isDisposed = isDisposed,
       _summaryNotificationEnabled = summaryNotificationEnabled;

  final HomeWidgetSync _widgetSync;
  final List<AppNotification> Function() _visible;
  final Future<void> Function({
    required int count,
    required List<String> packages,
  })
  _updateSummaryNotification;
  final bool Function() _isDisposed;
  final bool _summaryNotificationEnabled;

  /// Opt-in: the home screen widget lists the latest items, not just the
  /// count. Off by default because the widget shows on the lock screen.
  bool widgetShowItems = false;

  /// Queues the widget summary of the visible list (debounced by the sync).
  void updateHomeWidget() {
    _widgetSync.schedule(
      WidgetSummary.from(_visible(), showItems: widgetShowItems),
    );
  }

  /// Sends the queued widget summary now.
  Future<void> flushWidget() => _widgetSync.flush();

  /// Stops the widget sync for good.
  void dispose() => _widgetSync.dispose();

  /// Refreshes the widget and the summary notification.
  void updatePersistentSummary() {
    if (_isDisposed() || !_summaryNotificationEnabled) return;
    updateHomeWidget();
    // Held items are left out, like in the home widget: the digest card in
    // the app is where they show until the window ends.
    final saved =
        _visible().where((n) => !n.isRemoved).toList()
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final packages = <String>[];
    for (final n in saved) {
      if (!packages.contains(n.packageName)) packages.add(n.packageName);
    }
    _updateSummaryNotification(
      count: saved.length,
      packages: packages.take(8).toList(),
    );
  }
}

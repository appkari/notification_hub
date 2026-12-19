import 'package:material_ui/material_ui.dart'
    show
        Theme,
        EdgeInsets,
        ScaffoldMessenger,
        Icon,
        Icons,
        SnackBar,
        SnackBarAction,
        Text,
        Widget,
        BuildContext,
        StatefulWidget,
        State,
        ValueKey,
        Dismissible,
        Container,
        Alignment,
        SizedBox,
        DismissDirection,
        ListenableBuilder;
import 'package:provider/provider.dart' show Provider;

import '../../models/notification_model.dart' show AppNotification;
import '../../providers/notification_provider.dart' show NotificationProvider;
import '../../utils/notification_selection.dart' show NotificationSelection;
import 'notification_item_widget.dart' show NotificationItemWidget;

class DismissibleNotificationItem extends StatefulWidget {
  final AppNotification notification;
  final Function(String) onDismissed;

  /// Swiping is off while the user is selecting rows.
  final NotificationSelection? selection;

  const DismissibleNotificationItem({
    super.key,
    required this.notification,
    required this.onDismissed,
    this.selection,
  });

  @override
  State<DismissibleNotificationItem> createState() =>
      _DismissibleNotificationItemState();
}

class _DismissibleNotificationItemState
    extends State<DismissibleNotificationItem> {
  bool _isDismissed = false;
  AppNotification? _lastDismissed;

  @override
  Widget build(BuildContext context) {
    // If already dismissed, return an empty container
    if (_isDismissed) {
      return const SizedBox.shrink();
    }

    final selection = widget.selection;
    Widget build(bool selecting) => Dismissible(
      key: ValueKey(
        '${widget.notification.packageName}|${widget.notification.id}',
      ),
      direction:
          selecting ? DismissDirection.none : DismissDirection.horizontal,
      background: _swipeBackground(context, Alignment.centerLeft),
      secondaryBackground: _swipeBackground(context, Alignment.centerRight),
      onDismissed: (direction) => _handleDismiss(),
      child: NotificationItemWidget(
        notification: widget.notification,
        selection: selection,
      ),
    );
    if (selection == null) return build(false);
    return ListenableBuilder(
      listenable: selection,
      builder: (context, _) => build(selection.isActive),
    );
  }

  Widget _swipeBackground(BuildContext context, Alignment alignment) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.errorContainer,
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
    );
  }

  Future<void> _handleDismiss() async {
    if (_isDismissed) return;

    if (!mounted) return;
    setState(() {
      _isDismissed = true;
      _lastDismissed = widget.notification;
    });

    // Notify parent about the dismissal
    widget.onDismissed(widget.notification.id);

    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);

    // Remove from active notifications
    await provider.removeNotification(
      widget.notification.id,
      packageName: widget.notification.packageName,
    );

    if (mounted) {
      // Show undo snackbar
      messenger.clearSnackBars(); // Clear any existing snackbars
      messenger.showSnackBar(
        SnackBar(
          content: const Text('Notification deleted'),
          action: SnackBarAction(
            label: 'UNDO',
            onPressed: () async {
              if (_lastDismissed != null) {
                await provider.restoreNotification(_lastDismissed!);
                // The parent will handle rebuilding the list
              }
            },
          ),
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }
}

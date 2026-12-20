import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../services/notification_service.dart' show NotificationService;
import '../../utils/smart_chips.dart';

typedef CopyText = Future<void> Function(String text);
typedef OpenUri = Future<bool> Function(String uri);

Future<void> _defaultCopy(String text) =>
    Clipboard.setData(ClipboardData(text: text));

Future<bool> _defaultOpen(String uri) => NotificationService().openUri(uri);

/// Chips for links, tracking numbers, phone numbers and dates found in a
/// notification. Links and phone numbers open outside the app, the rest are
/// copied. Renders nothing when there is nothing to show.
///
/// While [enabled] is false (the list is in selection mode) the chips are
/// inert, so taps reach the notification row and select it instead.
class SmartChips extends StatelessWidget {
  final String title;
  final String body;
  final bool enabled;

  /// Replaceable for tests; default to the clipboard and the system.
  final CopyText? copy;
  final OpenUri? open;

  const SmartChips({
    super.key,
    required this.title,
    required this.body,
    this.enabled = true,
    this.copy,
    this.open,
  });

  @override
  Widget build(BuildContext context) {
    final chips = extractSmartChips(title, body);
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: LayoutBuilder(
        builder:
            (context, constraints) => Wrap(
              spacing: 8,
              runSpacing: 0,
              children: [
                for (final c in chips)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                    child: _chip(context, c),
                  ),
              ],
            ),
      ),
    );
  }

  Widget _chip(BuildContext context, SmartChip c) {
    final (icon, prefix) = switch (c.kind) {
      SmartChipKind.link => (Icons.open_in_new, 'Open'),
      SmartChipKind.phone => (Icons.call_outlined, 'Call'),
      SmartChipKind.tracking => (Icons.local_shipping_outlined, 'Copy'),
      SmartChipKind.date => (Icons.event_outlined, 'Copy'),
    };
    return ActionChip(
      avatar: Icon(icon, size: 16),
      label: Text(
        '$prefix ${c.label}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      visualDensity: VisualDensity.compact,
      onPressed: enabled ? () => _run(context, c) : null,
    );
  }

  Future<void> _run(BuildContext context, SmartChip c) async {
    final messenger = ScaffoldMessenger.of(context);
    String message;
    if (c.opensExternally) {
      final ok = await (open ?? _defaultOpen)(c.uri);
      message = ok ? '' : "Couldn't open ${c.label}";
    } else {
      await (copy ?? _defaultCopy)(c.value);
      message = 'Copied';
    }
    if (message.isEmpty) return;
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }
}

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../utils/otp_detector.dart';

/// A "Copy code" chip shown for notifications that carry a one-time code.
/// Renders nothing when no code is found.
class OtpCopyChip extends StatelessWidget {
  final String title;
  final String body;

  const OtpCopyChip({super.key, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    final code = extractOtp(title, body);
    if (code == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          avatar: const Icon(Icons.content_copy_outlined, size: 16),
          label: Text('Copy $code'),
          visualDensity: VisualDensity.compact,
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            await Clipboard.setData(ClipboardData(text: code));
            messenger.clearSnackBars();
            messenger.showSnackBar(
              const SnackBar(
                content: Text('Code copied'),
                duration: Duration(seconds: 2),
              ),
            );
          },
        ),
      ),
    );
  }
}

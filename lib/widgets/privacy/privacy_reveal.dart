import 'package:material_ui/material_ui.dart';

import 'privacy_lock_gate.dart' show PrivacyScope;
import '../../utils/message_masking.dart' show revealKeyFor;

/// Tells its [builder] whether the message body of one notification is
/// hidden right now, and gives it a way to reveal just that one.
///
/// With no [PrivacyScope] above, nothing is ever masked.
class PrivacyReveal extends StatelessWidget {
  final String packageName;
  final String id;

  /// The hidden text. A reveal holds for this text only, not for a later one
  /// posted under the same [id].
  final String text;
  final Widget Function(BuildContext context, bool masked, VoidCallback reveal)
  builder;

  const PrivacyReveal({
    super.key,
    required this.packageName,
    required this.id,
    this.text = '',
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final controller = PrivacyScope.maybeOf(context);
    final key = revealKeyFor(packageName, id, text);
    final masked = controller?.isMasked(key) ?? false;
    return builder(context, masked, () => controller?.reveal(key));
  }
}

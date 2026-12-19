import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart' show AppSpace;

/// Search box shown above the home notification list.
class NotificationSearchField extends StatelessWidget {
  const NotificationSearchField({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.m,
        AppSpace.s,
        AppSpace.m,
        AppSpace.xs,
      ),
      child: TextField(
        controller: controller,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search title, text or app',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder:
                (context, value, _) =>
                    value.text.isEmpty
                        ? const SizedBox.shrink()
                        : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close),
                          onPressed: onClear,
                        ),
          ),
        ),
        onChanged: onChanged,
      ),
    );
  }
}

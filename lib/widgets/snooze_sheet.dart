import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart' show DateFormat;

/// The choices offered at [now]. "This evening" only while it is well ahead.
List<(String, DateTime)> snoozeChoices(DateTime now) {
  final evening = DateTime(now.year, now.month, now.day, 18);
  return [
    ('1 hour', now.add(const Duration(hours: 1))),
    ('3 hours', now.add(const Duration(hours: 3))),
    if (evening.difference(now) > const Duration(hours: 1))
      ('This evening', evening),
    ('Tomorrow morning', DateTime(now.year, now.month, now.day + 1, 9)),
    ('Next week', DateTime(now.year, now.month, now.day + 7, 9)),
  ];
}

Future<DateTime?> pickSnoozeTime(BuildContext context) {
  final format = DateFormat('EEE, h:mm a');
  return showModalBottomSheet<DateTime>(
    context: context,
    isScrollControlled: true,
    builder:
        (context) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(title: Text('Snooze until')),
                for (final (label, until) in snoozeChoices(DateTime.now()))
                  ListTile(
                    title: Text(label),
                    trailing: Text(format.format(until)),
                    onTap: () => Navigator.pop(context, until),
                  ),
              ],
            ),
          ),
        ),
  );
}

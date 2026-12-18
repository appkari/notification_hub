import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/widgets/home/draggable_clear_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('tap calls back and dragging moves the button', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DraggableClearButton(onPressed: () => taps++)),
      ),
    );
    await tester.pumpAndSettle();

    final before = tester.getCenter(find.byIcon(Icons.check));
    await tester.tap(find.byIcon(Icons.check));
    expect(taps, 1);

    await tester.drag(find.byIcon(Icons.check), const Offset(-300, -300));
    await tester.pumpAndSettle();
    final after = tester.getCenter(find.byIcon(Icons.check));
    expect(after.dx, lessThan(before.dx - 100));
    expect(after.dy, lessThan(before.dy - 100));
    expect(taps, 1);
  });
}

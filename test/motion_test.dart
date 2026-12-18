import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/widgets/motion.dart';

void main() {
  testWidgets('FadeSlideIn reaches full opacity and leaves no timers', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: FadeSlideIn(index: 3, child: Text('row'))),
    );
    expect(find.text('row'), findsOneWidget);
    await tester.pumpAndSettle();
    final opacity = tester.widget<Opacity>(find.byType(Opacity));
    expect(opacity.opacity, 1);
  });

  testWidgets('SweepOut passes through at 0 and fades out at 1', (
    tester,
  ) async {
    final sweep = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 100),
    );
    addTearDown(sweep.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SweepOut(sweep: sweep, index: 0, child: const Text('card')),
      ),
    );
    expect(find.byType(Opacity), findsNothing);
    sweep.value = 1;
    await tester.pump();
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_remote/ui/touch_pad.dart';

void main() {
  testWidgets('finger height maps to intensity and release stops', (tester) async {
    final values = <double>[];
    var released = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 200,
            height: 200,
            child: TouchPad(onChanged: values.add, onReleased: () => released = true),
          ),
        ),
      ),
    );

    final topLeft = tester.getTopLeft(find.byType(TouchPad));
    final gesture = await tester.startGesture(topLeft + const Offset(100, 150)); // 25% up
    await tester.pump();
    await gesture.moveTo(topLeft + const Offset(100, 20)); // 90% up
    await tester.pump();
    expect(values.first, closeTo(0.25, 0.01));
    expect(values.last, closeTo(0.9, 0.01));
    expect(find.text('90%'), findsOneWidget);

    await gesture.up();
    await tester.pump();
    expect(released, isTrue);
  });
}

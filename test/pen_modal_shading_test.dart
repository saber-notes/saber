import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/toolbar/pen_modal.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/pencil.dart';

void main() {
  setUpAll(FlavorConfig.setup);

  Future<void> pumpModal<T extends Pen>(
    WidgetTester tester,
    T Function() getTool,
  ) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PenModal<T>(getTool: getTool, setTool: (_) {}),
      ),
    ),
  );

  testWidgets('The pencil menu toggles shading', (tester) async {
    addTearDown(() => stows.shadeWithTilt.value = true);
    await pumpModal(tester, () => Pencil.currentPencil);

    final button = find.widgetWithIcon(IconButton, Icons.gradient);
    expect(button, findsOneWidget);
    expect(tester.widget<IconButton>(button).isSelected, isTrue);

    await tester.tap(button);
    await tester.pump();
    expect(stows.shadeWithTilt.value, isFalse);
    expect(tester.widget<IconButton>(button).isSelected, isFalse);
  });

  testWidgets('Other pens have no shading button', (tester) async {
    await pumpModal(tester, () => Pen.currentPen);
    expect(find.byIcon(Icons.gradient), findsNothing);
  });
}

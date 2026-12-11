import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/pencil.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupMockPathProvider();
    setupMockPrinting();
    FlavorConfig.setup();
    await Future.wait([FileManager.init(), PencilShader.init()]);
  });

  testWidgets('Stylus tilt reaches the pencil stroke', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Editor()));
    final state = tester.state<EditorState>(find.byType(Editor));
    addTearDown(state.cancelAutosaveAndMarkSaved);
    await tester.pump();
    state.currentTool = Pencil.currentPencil;

    const pointer = 7;
    const tilt = 1.45; // about 83 degrees from perpendicular
    final start = tester.getCenter(find.byType(Editor));
    final stylus = await tester.createGesture(kind: .stylus, pointer: pointer);
    await stylus.downWithCustomEvent(
      start,
      PointerDownEvent(
        pointer: pointer,
        kind: .stylus,
        position: start,
        pressureMin: 0,
        pressureMax: 1,
        pressure: 0.5,
        tilt: tilt,
      ),
    );
    for (var i = 1; i <= 10; i++) {
      final position = start + Offset(i * 10, 0);
      await stylus.updateWithCustomEvent(
        PointerMoveEvent(
          pointer: pointer,
          kind: .stylus,
          position: position,
          delta: const Offset(10, 0),
          pressureMin: 0,
          pressureMax: 1,
          pressure: 0.5,
          tilt: tilt,
          timeStamp: Duration(milliseconds: i * 10),
        ),
      );
    }
    await stylus.up(timeStamp: const Duration(milliseconds: 120));
    await tester.pump();

    final strokes = state.coreInfo.pages.first.strokes;
    expect(strokes, hasLength(1));
    expect(strokes.single.shading, 1);
  });

  testWidgets('Other pointers do not reset the stylus tilt', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Editor()));
    final state = tester.state<EditorState>(find.byType(Editor));
    addTearDown(state.cancelAutosaveAndMarkSaved);

    state.updatePointerData(.stylus, 0.5, 1.2);
    state.updatePointerData(.touch, null, 0);
    expect(state.currentTilt, 1.2);

    state.updatePointerData(.stylus, null, 0);
    expect(state.currentTilt, 0);
  });
}

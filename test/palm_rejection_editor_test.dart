import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  late EditorState state;

  Future<void> pumpEditor(WidgetTester tester) async {
    setupMockPathProvider();
    setupMockPrinting();
    FlavorConfig.setup();
    await tester.runAsync(FileManager.init);

    await tester.pumpWidget(MaterialApp(home: Editor()));
    state = tester.state<EditorState>(find.byType(Editor));
    addTearDown(state.cancelAutosaveAndMarkSaved);
    await tester.pump();
  }

  void drawPath(List<Offset> localPoints) {
    final renderBox = state.coreInfo.pages[0].renderBox!;
    Offset global(Offset local) => renderBox.localToGlobal(local);

    state.dragPageIndex = 0;
    state.onDrawStart(ScaleStartDetails(focalPoint: global(localPoints.first)));
    for (final point in localPoints.skip(1)) {
      state.onDrawUpdate(ScaleUpdateDetails(focalPoint: global(point)));
    }
    state.onDrawEnd(ScaleEndDetails());
  }

  const line = [Offset(100, 100), Offset(120, 120), Offset(140, 140)];

  testWidgets('A rejected palm stroke keeps redo available', (tester) async {
    await pumpEditor(tester);
    state.currentTool = Pen.currentPen;

    drawPath(line);
    state.undo();
    expect(state.history.canRedo, isTrue);

    drawPath(line);
    expect(state.coreInfo.pages[0].strokes, hasLength(1));
    state.onPalmDrawRejected();

    expect(state.coreInfo.pages[0].strokes, isEmpty);
    expect(state.history.canUndo, isFalse);
    expect(state.history.canRedo, isTrue);
  });

  testWidgets('A rejected palm lasso clears the selection', (tester) async {
    await pumpEditor(tester);
    state.currentTool = Pen.currentPen;
    drawPath(line);

    state.currentTool = Select.currentSelect;
    drawPath(const [
      Offset(50, 50),
      Offset(200, 50),
      Offset(200, 200),
      Offset(50, 200),
      Offset(50, 60),
    ]);
    expect(Select.currentSelect.doneSelecting, isTrue);
    expect(Select.currentSelect.selectResult.strokes, hasLength(1));

    state.onPalmDrawRejected();
    expect(Select.currentSelect.doneSelecting, isFalse);
    expect(state.coreInfo.pages[0].strokes, hasLength(1));
  });
}

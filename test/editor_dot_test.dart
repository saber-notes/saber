import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/pen.dart';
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

  Future<EditorState> pumpEditor(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(home: Editor()));
    final state = tester.state<EditorState>(find.byType(Editor));
    addTearDown(state.cancelAutosaveAndMarkSaved);
    await tester.pump();
    return state;
  }

  Future<void> tap(WidgetTester tester, PointerDeviceKind kind) async {
    final position = tester.getCenter(find.byType(Editor));
    final gesture = await tester.startGesture(position, kind: kind);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('Tapping with a stylus draws a dot', (tester) async {
    final state = await pumpEditor(tester);
    state.currentTool = Pen.currentPen;

    await tap(tester, .stylus);

    final strokes = state.coreInfo.pages.first.strokes;
    expect(strokes, hasLength(1));
    expect(strokes.single.length, 1);
    expect(strokes.single.highQualityPath.getBounds().isEmpty, isFalse);
  });

  testWidgets('Tapping with a finger only draws with finger drawing on', (
    tester,
  ) async {
    final state = await pumpEditor(tester);
    state.currentTool = Pen.currentPen;

    stows.editorFingerDrawing.value = false;
    addTearDown(() => stows.editorFingerDrawing.value = true);
    await tap(tester, .touch);
    expect(state.coreInfo.pages.first.strokes, isEmpty);

    stows.editorFingerDrawing.value = true;
    await tap(tester, .touch);
    expect(state.coreInfo.pages.first.strokes, hasLength(1));
  });

  testWidgets('Tapping with the eraser erases what is under it', (
    tester,
  ) async {
    final state = await pumpEditor(tester);
    state.currentTool = Pen.currentPen;
    await tap(tester, .stylus);
    expect(state.coreInfo.pages.first.strokes, hasLength(1));

    state.currentTool = Eraser();
    await tap(tester, .stylus);
    expect(state.coreInfo.pages.first.strokes, isEmpty);
  });

  testWidgets('A dot survives a resting palm', (tester) async {
    final state = await pumpEditor(tester);
    state.currentTool = Pen.currentPen;
    stows.editorFingerDrawing.value = false;
    addTearDown(() => stows.editorFingerDrawing.value = true);

    final center = tester.getCenter(find.byType(Editor));
    final palm = await tester.startGesture(center + const Offset(0, 150));
    await tester.pump(const Duration(milliseconds: 300));
    await palm.moveBy(const Offset(2, 2));
    await tester.pump(const Duration(milliseconds: 300));

    final stylus = await tester.startGesture(center, kind: .stylus);
    await tester.pump(const Duration(milliseconds: 30));
    await stylus.up();
    await tester.pump(const Duration(milliseconds: 100));
    await palm.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(state.coreInfo.pages.first.strokes, hasLength(1));
  });
}

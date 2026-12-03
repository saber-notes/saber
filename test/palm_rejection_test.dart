import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/components/canvas/palm_rejection.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/flavor_config.dart';

void main() {
  late TransformationController controller;
  late PalmRejection palmRejection;
  late List<int> drawUpdatePointerCounts;
  late int drawStarts, drawEnds, palmDrawsRejected;

  Future<void> pumpViewer(
    WidgetTester tester, {
    bool fingerDrawing = false,
    bool shareTracker = true,
    bool enabled = true,
  }) async {
    controller = TransformationController();
    addTearDown(controller.dispose);
    palmRejection = PalmRejection(isEnabled: () => enabled);
    drawUpdatePointerCounts = [];
    drawStarts = drawEnds = palmDrawsRejected = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: InteractiveCanvasViewer(
          transformationController: controller,
          palmRejection: shareTracker ? palmRejection : null,
          boundaryMargin: const .all(double.infinity),
          minScale: 0.1,
          maxScale: 10,
          isDrawGesture: (details) =>
              fingerDrawing || isStylusKind(details.kind!),
          onDrawStart: (_) => drawStarts++,
          onDrawUpdate: (details) =>
              drawUpdatePointerCounts.add(details.pointerCount),
          onDrawEnd: (_) => drawEnds++,
          onPalmDrawRejected: () => palmDrawsRejected++,
          child: const SizedBox(width: 800, height: 600),
        ),
      ),
    );
  }

  Duration ms(int milliseconds) => Duration(milliseconds: milliseconds);

  Future<TestGesture> drag(
    WidgetTester tester,
    Offset start, {
    required PointerDeviceKind kind,
    required int pointer,
    required Duration at,
    Offset by = const Offset(0, 100),
  }) async {
    final gesture = await tester.createGesture(kind: kind, pointer: pointer);
    await gesture.down(start, timeStamp: at);
    for (var i = 1; i <= 5; i++) {
      await gesture.moveBy(by / 5, timeStamp: at + ms(i * 4));
    }
    return gesture;
  }

  testWidgets('A resting palm does not interrupt a stroke', (tester) async {
    await pumpViewer(tester);

    final stylus = await drag(
      tester,
      const Offset(300, 200),
      kind: .stylus,
      pointer: 1,
      at: .zero,
    );
    final palm = await drag(
      tester,
      const Offset(500, 400),
      kind: .touch,
      pointer: 2,
      at: ms(30),
      by: const Offset(60, 60),
    );
    await stylus.moveBy(const Offset(20, 0), timeStamp: ms(60));

    await palm.up(timeStamp: ms(70));
    await stylus.up(timeStamp: ms(80));

    expect(drawStarts, 1);
    expect(drawEnds, 1);
    expect(drawUpdatePointerCounts, isNotEmpty);
    expect(drawUpdatePointerCounts, everyElement(1));
    expect(controller.value.isIdentity(), isTrue);
  });

  testWidgets('A palm that lands just before the stylus is reverted', (
    tester,
  ) async {
    await pumpViewer(tester);

    final palm = await drag(
      tester,
      const Offset(500, 400),
      kind: .touch,
      pointer: 1,
      at: .zero,
    );
    expect(controller.value.getTranslation().y, greaterThan(0));

    final stylus = await drag(
      tester,
      const Offset(300, 200),
      kind: .stylus,
      pointer: 2,
      at: ms(100),
    );
    expect(controller.value.isIdentity(), isTrue);

    await palm.moveBy(const Offset(0, 100), timeStamp: ms(130));
    expect(controller.value.isIdentity(), isTrue);

    await stylus.up(timeStamp: ms(140));
    await palm.up(timeStamp: ms(150));

    expect(drawStarts, 1);
    expect(drawEnds, 1);
    expect(drawUpdatePointerCounts, isNotEmpty);
    expect(drawUpdatePointerCounts, everyElement(1));
  });

  testWidgets(
    'An earlier finger pan is kept, but stops when the stylus lands',
    (tester) async {
      await pumpViewer(tester);

      final finger = await drag(
        tester,
        const Offset(500, 400),
        kind: .touch,
        pointer: 1,
        at: .zero,
      );
      final panned = controller.value.getTranslation().y;
      expect(panned, greaterThan(0));

      final stylus = await drag(
        tester,
        const Offset(300, 200),
        kind: .stylus,
        pointer: 2,
        at: ms(1000),
      );
      await finger.moveBy(const Offset(0, 100), timeStamp: ms(1030));
      expect(controller.value.getTranslation().y, panned);

      await stylus.up(timeStamp: ms(1040));
      await finger.up(timeStamp: ms(1050));

      expect(drawStarts, 1);
      expect(drawUpdatePointerCounts, isNotEmpty);
      expect(drawUpdatePointerCounts, everyElement(1));
    },
  );

  testWidgets('A palm stroke is removed when the stylus lands right after', (
    tester,
  ) async {
    await pumpViewer(tester, fingerDrawing: true);

    final palm = await drag(
      tester,
      const Offset(500, 400),
      kind: .touch,
      pointer: 1,
      at: .zero,
    );
    final stylus = await drag(
      tester,
      const Offset(300, 200),
      kind: .stylus,
      pointer: 2,
      at: ms(50),
    );
    await stylus.up(timeStamp: ms(80));
    await palm.up(timeStamp: ms(90));

    expect(drawStarts, 2);
    expect(drawEnds, 2);
    expect(palmDrawsRejected, 1);
  });

  Future<void> pumpCanvasGestureDetector(
    WidgetTester tester, {
    required bool Function(ScaleStartDetails) isDrawGesture,
    List<EditorPage> pages = const [],
    Widget Function(BuildContext, int)? pageBuilder,
  }) async {
    FlavorConfig.setup();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CanvasGestureDetector(
            filePath: '',
            isDrawGesture: isDrawGesture,
            onDrawStart: (_) {},
            onDrawUpdate: (_) {},
            onDrawEnd: (_) {},
            updatePointerData: (_, _) {},
            onHovering: () {},
            onHoveringEnd: () {},
            onStylusButtonChanged: (_) {},
            undo: () {},
            redo: () {},
            pages: pages,
            initialPageIndex: null,
            pageBuilder: pageBuilder ?? (_, _) => const SizedBox(),
            placeholderPageBuilder: (_, _) => const SizedBox(),
            isTextEditing: () => false,
          ),
        ),
      ),
    );
  }

  Future<TestGesture> hoverStylus(WidgetTester tester) async {
    final stylus = await tester.createGesture(kind: .stylus, pointer: 1);
    await stylus.addPointer(location: const Offset(300, 200));
    await stylus.moveTo(const Offset(310, 200), timeStamp: ms(10));
    return stylus;
  }

  testWidgets('Touches are ignored while the stylus hovers', (tester) async {
    var gestureStarts = 0;
    await pumpCanvasGestureDetector(
      tester,
      isDrawGesture: (_) {
        gestureStarts++;
        return false;
      },
    );
    final stylus = await hoverStylus(tester);

    final palm = await drag(
      tester,
      const Offset(500, 400),
      kind: .touch,
      pointer: 2,
      at: ms(100),
    );
    await palm.up(timeStamp: ms(130));
    expect(gestureStarts, 0);

    final finger = await drag(
      tester,
      const Offset(500, 400),
      kind: .touch,
      pointer: 3,
      at: ms(2000),
    );
    await finger.up(timeStamp: ms(2030));
    expect(gestureStarts, 1);

    await stylus.removePointer(timeStamp: ms(2100));
  });

  testWidgets('A palm cannot drag things on the page', (tester) async {
    var pans = 0;
    await pumpCanvasGestureDetector(
      tester,
      isDrawGesture: (_) => false,
      pages: [EditorPage(size: const Size(800, 600))],
      pageBuilder: (_, _) => GestureDetector(
        behavior: .opaque,
        onPanUpdate: (_) => pans++,
        child: const SizedBox(width: 800, height: 600),
      ),
    );

    final finger = await drag(
      tester,
      const Offset(400, 300),
      kind: .touch,
      pointer: 2,
      at: .zero,
    );
    await finger.up(timeStamp: ms(30));
    expect(pans, greaterThan(0), reason: 'Fingers can drag without a stylus');

    pans = 0;
    final stylus = await hoverStylus(tester);
    final palm = await drag(
      tester,
      const Offset(400, 300),
      kind: .touch,
      pointer: 3,
      at: ms(100),
    );
    await palm.up(timeStamp: ms(130));
    expect(pans, 0);

    await stylus.removePointer(timeStamp: ms(200));
  });

  testWidgets('A touch that was already moving stops when the stylus hovers', (
    tester,
  ) async {
    var pans = 0;
    await pumpCanvasGestureDetector(
      tester,
      isDrawGesture: (_) => false,
      pages: [EditorPage(size: const Size(800, 600))],
      pageBuilder: (_, _) => GestureDetector(
        behavior: .opaque,
        onPanUpdate: (_) => pans++,
        child: const SizedBox(width: 800, height: 600),
      ),
    );

    final palm = await drag(
      tester,
      const Offset(400, 300),
      kind: .touch,
      pointer: 2,
      at: .zero,
    );
    expect(pans, greaterThan(0));

    final stylus = await hoverStylus(tester);
    // The move that reveals the palm may still get through
    await palm.moveBy(const Offset(0, 20), timeStamp: ms(24));
    pans = 0;
    for (var i = 2; i <= 5; i++) {
      await palm.moveBy(const Offset(0, 20), timeStamp: ms(20 + i * 4));
    }
    expect(pans, 0);

    await stylus.removePointer(timeStamp: ms(200));
  });

  testWidgets('Touches work again after the stylus is lifted', (tester) async {
    await pumpViewer(tester, shareTracker: false);

    final stylus = await drag(
      tester,
      const Offset(300, 200),
      kind: .stylus,
      pointer: 1,
      at: .zero,
    );
    await stylus.up(timeStamp: ms(30));

    final finger = await drag(
      tester,
      const Offset(500, 400),
      kind: .touch,
      pointer: 2,
      at: ms(2000),
    );
    await finger.up(timeStamp: ms(2030));
    expect(controller.value.getTranslation().y, greaterThan(0));
  });

  testWidgets('Pinch zoom still works with fingers', (tester) async {
    await pumpViewer(tester);

    final finger1 = await tester.createGesture(pointer: 1);
    final finger2 = await tester.createGesture(pointer: 2);
    await finger1.down(const Offset(350, 300));
    await finger2.down(const Offset(450, 300));
    for (var i = 1; i <= 5; i++) {
      await finger1.moveBy(const Offset(-20, 0), timeStamp: ms(i * 10));
      await finger2.moveBy(const Offset(20, 0), timeStamp: ms(i * 10));
    }
    await finger1.up(timeStamp: ms(60));
    await finger2.up(timeStamp: ms(60));

    expect(controller.value.approxScale, greaterThan(1.5));
    expect(drawStarts, 0);
  });

  testWidgets('A stylus does not cancel touches when turned off', (
    tester,
  ) async {
    await pumpViewer(tester, enabled: false);

    final finger = await drag(
      tester,
      const Offset(500, 400),
      kind: .touch,
      pointer: 1,
      at: .zero,
    );
    final stylus = await drag(
      tester,
      const Offset(300, 200),
      kind: .stylus,
      pointer: 2,
      at: ms(100),
    );
    await stylus.up(timeStamp: ms(140));
    await finger.up(timeStamp: ms(150));

    expect(palmDrawsRejected, 0);
    expect(controller.value.isIdentity(), isFalse);
  });

  test('Nothing is rejected when turned off in the settings', () {
    var enabled = true;
    final palmRejection = PalmRejection(isEnabled: () => enabled)
      ..handleEvent(const PointerDownEvent(pointer: 1, kind: .stylus));
    const touch = PointerDownEvent(pointer: 2, kind: .touch, radiusMajor: 50);
    expect(palmRejection.isPalm(touch), isTrue);

    enabled = false;
    expect(palmRejection.isPalm(touch), isFalse);
    expect(palmRejection.isLargeContact(touch), isFalse);
  });

  group('Large contact area', () {
    PointerDownEvent bigTouch(Duration timeStamp) => PointerDownEvent(
      pointer: 1,
      kind: .touch,
      position: const Offset(500, 400),
      radiusMajor: 50,
      timeStamp: timeStamp,
    );

    test('is ignored until a stylus is used', () {
      final palmRejection = PalmRejection();
      expect(palmRejection.isPalm(bigTouch(.zero)), isFalse);

      palmRejection
        ..handleEvent(const PointerDownEvent(pointer: 2, kind: .stylus))
        ..handleEvent(const PointerUpEvent(pointer: 2, kind: .stylus));
      expect(palmRejection.isPalm(bigTouch(ms(10000))), isTrue);
    });

    test('small touches are allowed after the stylus timeout', () {
      final palmRejection = PalmRejection()
        ..handleEvent(const PointerDownEvent(pointer: 2, kind: .stylus))
        ..handleEvent(const PointerUpEvent(pointer: 2, kind: .stylus));
      const smallTouch = PointerDownEvent(
        pointer: 1,
        kind: .touch,
        radiusMajor: 10,
        timeStamp: Duration(seconds: 10),
      );
      expect(palmRejection.isPalm(smallTouch), isFalse);
    });

    testWidgets('a touch that grows into a palm is reverted', (tester) async {
      await pumpViewer(tester);
      palmRejection
        ..handleEvent(const PointerDownEvent(pointer: 9, kind: .stylus))
        ..handleEvent(const PointerUpEvent(pointer: 9, kind: .stylus));

      final touch = await drag(
        tester,
        const Offset(500, 400),
        kind: .touch,
        pointer: 1,
        at: ms(5000),
      );
      expect(controller.value.getTranslation().y, greaterThan(0));

      await touch.updateWithCustomEvent(
        const PointerMoveEvent(
          pointer: 1,
          kind: .touch,
          position: Offset(500, 520),
          radiusMajor: 50,
          timeStamp: Duration(milliseconds: 5100),
        ),
      );
      expect(controller.value.isIdentity(), isTrue);
      await touch.up(timeStamp: ms(5200));
    });
  });
}

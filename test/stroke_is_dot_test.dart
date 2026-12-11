import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:sbn/has_size.dart';

// Pins Stroke.isDot (see saber-notes/saber#1851): 1-point strokes and
// 2-point strokes with raw travel <= pen size are tap dots; anything
// longer is a line. The boundary case (travel == size) is intentional:
// test/sbn_examples/v9_low_point_count.sbn relies on it.
void main() {
  group('Stroke.isDot', () {
    test('empty stroke is not a dot', () {
      expect(_stroke([], size: 10), isDotIsFalse);
    });

    test('single point is a dot', () {
      expect(_stroke([const Offset(100, 100)], size: 100), isDotIsTrue);
    });

    test('two identical points are a dot', () {
      expect(
        _stroke([const Offset(50, 50), const Offset(50, 50)], size: 10),
        isDotIsTrue,
      );
    });

    test('two points with travel below size are a dot', () {
      expect(
        _stroke([Offset.zero, const Offset(3, 4)], size: 10),
        isDotIsTrue,
      );
    });

    test('two points with travel exactly size are a dot', () {
      expect(
        _stroke([const Offset(300, 100), const Offset(300, 200)], size: 100),
        isDotIsTrue,
      );
    });

    test('two points with travel above size are a line', () {
      expect(
        _stroke([Offset.zero, const Offset(0, 101)], size: 100),
        isDotIsFalse,
      );
      expect(
        _stroke([Offset.zero, const Offset(500, 0)], size: 10),
        isDotIsFalse,
      );
    });

    test('three points are never a dot', () {
      expect(
        _stroke([
          const Offset(500, 100),
          const Offset(500, 200),
          const Offset(500, 300),
        ], size: 100),
        isDotIsFalse,
      );
    });
  });
}

final isDotIsTrue = predicate<Stroke>((s) => s.isDot, 'is a dot');
final isDotIsFalse = predicate<Stroke>((s) => !s.isDot, 'is not a dot');

Stroke _stroke(List<Offset> points, {required double size}) => Stroke(
  color: Stroke.defaultColor,
  pressureEnabled: Stroke.defaultPressureEnabled,
  options: StrokeOptions(size: size),
  pageIndex: 0,
  page: const HasSize(Size(1000, 1400)),
  toolId: .fountainPen,
)..addPoints(points);

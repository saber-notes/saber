import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pencil.dart';
import 'package:sbn/has_size.dart';

double degrees(double deg) => deg * pi / 180;

void main() {
  setUpAll(FlavorConfig.setup);

  group('Pencil.shadingFromTilt', () {
    test('handwriting tilts do not shade', () {
      expect(Pencil.shadingFromTilt(0), 0);
      expect(Pencil.shadingFromTilt(degrees(45)), 0);
      expect(Pencil.shadingFromTilt(degrees(55)), 0);
    });

    test('shading increases as the stylus is laid flat', () {
      expect(Pencil.shadingFromTilt(degrees(65)), moreOrLessEquals(0.5));
      expect(Pencil.shadingFromTilt(degrees(75)), 1);
      expect(Pencil.shadingFromTilt(degrees(90)), 1);
    });
  });

  Stroke drawLine(double tilt) {
    final pencil = Pencil();
    final page = EditorPage(size: const Size(1000, 1000));
    pencil.onDragStart(const Offset(100, 100), page, 0, 0.5, tilt: tilt);
    for (var x = 110.0; x <= 300; x += 10) {
      pencil.onDragUpdate(Offset(x, 100), 0.5, tilt: tilt);
    }
    return pencil.onDragEnd()!;
  }

  test('An upright pencil draws a normal stroke', () {
    final stroke = drawLine(degrees(30));
    expect(stroke.shading, 0);
    expect(stroke.toJson().containsKey('sh'), isFalse);
  });

  test('A tilted pencil draws a wider stroke', () {
    final normal = drawLine(degrees(30));
    final shaded = drawLine(degrees(85));
    expect(shaded.shading, 1);
    expect(shaded.shadingOpacity, lessThan(normal.shadingOpacity));

    final normalHeight = normal.highQualityPath.getBounds().height;
    final shadedHeight = shaded.highQualityPath.getBounds().height;
    expect(shadedHeight, greaterThan(normalHeight * 2));
  });

  test('Tilt is ignored when turned off in the settings', () {
    stows.shadeWithTilt.value = false;
    addTearDown(() => stows.shadeWithTilt.value = true);
    expect(drawLine(degrees(85)).shading, 0);
  });

  test('Shading is the average over the stroke', () {
    final pencil = Pencil();
    final page = EditorPage(size: const Size(1000, 1000));
    pencil.onDragStart(Offset.zero, page, 0, 0.5, tilt: degrees(85));
    pencil.onDragUpdate(const Offset(10, 0), 0.5, tilt: 0);
    expect(pencil.onDragEnd()!.shading, moreOrLessEquals(0.5));
  });

  test('Shading is saved and loaded', () {
    final stroke = drawLine(degrees(65));
    final json = stroke.toJson();
    expect(json['sh'], moreOrLessEquals(0.5));

    final loaded = Stroke.fromJson(
      json,
      fileVersion: 19,
      pageIndex: 0,
      page: const HasSize(Size(1000, 1000)),
    );
    expect(loaded.shading, moreOrLessEquals(0.5));
    expect(loaded.copy().shading, moreOrLessEquals(0.5));
  });

  test('Invalid saved shading is clamped', () {
    Stroke load(num shading) => Stroke.fromJson(
      drawLine(degrees(65)).toJson()..['sh'] = shading,
      fileVersion: 19,
      pageIndex: 0,
      page: const HasSize(Size(1000, 1000)),
    );
    expect(load(5).shading, 1);
    expect(load(-1).shading, 0);
  });
}

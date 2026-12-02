import 'dart:math';

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/i18n/strings.g.dart';

class Pencil extends Pen {
  new()
    : super(
        name: t.editor.pens.pencil,
        sizeMin: 1,
        sizeMax: 15,
        sizeStep: 1,
        icon: pencilIcon,
        options: stows.lastPencilOptions.value,
        pressureEnabled: true,
        color: Color(stows.lastPencilColor.value),
        toolId: .pencil,
      );

  static var currentPencil = Pencil();

  static const pencilIcon = FontAwesomeIcons.pencil;

  /// Tilts below this (in radians from perpendicular) are normal handwriting
  /// and don't shade at all.
  static const shadingTiltStart = 55 * pi / 180;

  /// Tilts above this give full shading.
  static const shadingTiltEnd = 75 * pi / 180;

  /// Converts a stylus [tilt] into how much a stroke should shade,
  /// from 0 to 1.
  static double shadingFromTilt(double tilt) {
    final t = (tilt - shadingTiltStart) / (shadingTiltEnd - shadingTiltStart);
    return t.clamp(0.0, 1.0);
  }

  var _shadingSum = 0.0;
  var _shadingSamples = 0;

  @override
  void onDragUpdate(Offset position, double? pressure, {double tilt = 0}) {
    super.onDragUpdate(position, pressure);
    final stroke = Pen.currentStroke;
    if (stroke == null) return;

    if (stroke.length <= 1) {
      _shadingSum = 0;
      _shadingSamples = 0;
    }
    if (stows.shadeWithTilt.value) _shadingSum += shadingFromTilt(tilt);
    _shadingSamples++;
    stroke.shading = _shadingSum / _shadingSamples;
  }
}

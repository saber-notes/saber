import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/toolbar/color_bar.dart';
import 'package:saber/data/editor/recent_colors.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:stow_plain/stow_plain.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();

  FlavorConfig.setup();

  setUp(() {
    stows.pinnedColors.value = [];
  });

  String str(Color color) => color.toARGB32().toString();
  const red = Color(0xFFFF0000);
  const green = Color(0xFF00FF00);
  const blue = Color(0xFF0000FF);
  const black = Color(0xFF000000);
  const white = Color(0xFFFFFFFF);

  group('recentColors.save', () {
    test('adds to the front of positioned and end of chronological', () {
      final recentColors = _newRecentColors();

      recentColors.positioned.value = ['hello'];
      recentColors.chronological.value = ['hello'];

      recentColors.save(black);

      expect(recentColors.positioned.value, [str(black), 'hello']);
      expect(recentColors.chronological.value, ['hello', str(black)]);
    });

    test('does not change position of existing color', () {
      final recentColors = _newRecentColors();

      recentColors.save(black);
      recentColors.save(white);
      expect(recentColors.positioned.value, [str(white), str(black)]);
      expect(recentColors.chronological.value, [str(black), str(white)]);

      recentColors.save(black); // use black again
      expect(recentColors.positioned.value, [str(white), str(black)]);
      expect(recentColors.chronological.value, [str(white), str(black)]);
    });

    test('replaces the oldest color in-place when full', () {
      final recentColors = _newRecentColors();

      recentColors.maxLength.value = 2;

      recentColors.save(red);
      recentColors.save(green);
      expect(recentColors.positioned.value, [str(green), str(red)]);
      expect(recentColors.chronological.value, [str(red), str(green)]);

      recentColors.save(blue);

      // red was the oldest, so its position should be replaced by blue
      expect(recentColors.positioned.value, [str(green), str(blue)]);
      expect(recentColors.chronological.value, [str(green), str(blue)]);
    });

    test('does not resave pinned colors', () {
      final recentColors = _newRecentColors();

      stows.pinnedColors.value = [str(white)];
      recentColors.save(white);

      expect(recentColors.positioned.value, isEmpty);
      expect(recentColors.chronological.value, isEmpty);
    });

    test('does not save preset colors when dontSavePresets is true', () {
      final recentColors = _newRecentColors();
      recentColors.dontSavePresets.value = true;

      final presetColor = ColorBar.colorPresets.first.color;
      recentColors.save(presetColor);

      expect(recentColors.positioned.value, isEmpty);
      expect(recentColors.chronological.value, isEmpty);
    });

    test('saves preset colors when dontSavePresets is false', () {
      final recentColors = _newRecentColors();
      recentColors.dontSavePresets.value = false;

      final presetColor = ColorBar.colorPresets.first.color;
      recentColors.save(presetColor);

      expect(recentColors.positioned.value, isNotEmpty);
      expect(recentColors.chronological.value, isNotEmpty);
    });

    test('saves custom colors even when dontSavePresets is true', () {
      final recentColors = _newRecentColors();
      recentColors.dontSavePresets.value = true;

      const color = Color(0xFF123456);
      recentColors.save(color);

      expect(recentColors.positioned.value, [str(color)]);
      expect(recentColors.chronological.value, [str(color)]);
    });
  });

  group('RecentColors.truncate', () {
    test('truncates to length, respecting chronological order', () {
      final recentColors = _newRecentColors();

      recentColors.save(red);
      recentColors.save(blue);
      recentColors.save(green);
      recentColors.save(white);
      recentColors.save(black);
      recentColors.save(red);
      expect(recentColors.positioned.value.length, 5);

      recentColors.truncate(2);
      expect(recentColors.positioned.value, [str(black), str(red)]);
      expect(recentColors.chronological.value, [str(black), str(red)]);
    });

    test('does nothing if already length', () {
      final recentColors = _newRecentColors();

      recentColors.save(red);
      recentColors.save(blue);
      recentColors.save(green);
      recentColors.save(white);
      recentColors.save(black);
      expect(recentColors.positioned.value.length, 5);

      recentColors.truncate(5);
      expect(recentColors.positioned.value.length, 5);

      recentColors.truncate(100);
      expect(recentColors.positioned.value.length, 5);
    });
  });

  group('RecentColors.remove', () {
    test('pops the first position', () {
      final recentColors = _newRecentColors();
      recentColors.save(red);
      recentColors.save(green);
      recentColors.save(blue);
      recentColors.save(white);
      recentColors.save(black);
      expect(recentColors.chronological.value, [
        str(red),
        str(green),
        str(blue),
        str(white),
        str(black),
      ]);
      expect(recentColors.positioned.value, [
        str(black),
        str(white),
        str(blue),
        str(green),
        str(red),
      ]);

      recentColors.remove(black);
      expect(recentColors.chronological.value, [
        str(red),
        str(green),
        str(blue),
        str(white),
        // black removed
      ]);
      expect(recentColors.positioned.value, [
        // black removed
        str(white),
        str(blue),
        str(green),
        str(red),
      ]);
    });

    test('swaps with the first position for other positions', () {
      final recentColors = _newRecentColors();
      recentColors.save(red);
      recentColors.save(green);
      recentColors.save(blue);
      recentColors.save(white);
      recentColors.save(black);
      expect(recentColors.chronological.value, [
        str(red),
        str(green),
        str(blue),
        str(white),
        str(black),
      ]);
      expect(recentColors.positioned.value, [
        str(black),
        str(white),
        str(blue),
        str(green),
        str(red),
      ]);

      recentColors.remove(green);
      expect(recentColors.chronological.value, [
        str(red),
        // green removed
        str(blue),
        str(white),
        str(black),
      ]);
      expect(recentColors.positioned.value, [
        str(white),
        str(blue),
        str(black), // replacing green
        str(red),
      ]);
    });

    test('does nothing for an absent color', () {
      final recentColors = _newRecentColors();

      recentColors.save(red);
      expect(recentColors.chronological.value, [str(red)]);
      expect(recentColors.positioned.value, [str(red)]);

      recentColors.remove(blue);
      expect(recentColors.chronological.value, [str(red)]);
      expect(recentColors.positioned.value, [str(red)]);
    });
  });
}

RecentColors _newRecentColors() => RecentColors(
  chronological: PlainStow('recentColorsChronological', []),
  positioned: PlainStow('recentColorsPositioned', []),
  dontSavePresets: PlainStow('dontSavePresets', false),
  maxLength: PlainStow('maxLength', 5),
);

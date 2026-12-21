import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/toolbar/color_bar.dart';
import 'package:saber/data/editor/recent_colors.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();

  FlavorConfig.setup();

  setUp(() {
    stows.recentColorsChronological.value = [];
    stows.recentColorsPositioned.value = [];
    stows.pinnedColors.value = [];
    stows.recentColorsDontSavePresets.value = false;
    stows.recentColorsLength.value = 5;
  });

  String str(Color color) => color.toARGB32().toString();
  const red = Color(0xFFFF0000);
  const green = Color(0xFF00FF00);
  const blue = Color(0xFF0000FF);
  const black = Color(0xFF000000);
  const white = Color(0xFFFFFFFF);

  group('RecentColors.onUsed', () {
    test('adds to the front of positioned and end of chronological', () {
      stows.recentColorsPositioned.value = ['hello'];
      stows.recentColorsChronological.value = ['hello'];

      RecentColors.onUsed(black);

      expect(stows.recentColorsPositioned.value, [str(black), 'hello']);
      expect(stows.recentColorsChronological.value, ['hello', str(black)]);
    });

    test('does not change position of existing color', () {
      RecentColors.onUsed(black);
      RecentColors.onUsed(white);
      expect(stows.recentColorsPositioned.value, [str(white), str(black)]);
      expect(stows.recentColorsChronological.value, [str(black), str(white)]);

      RecentColors.onUsed(black); // use black again
      expect(stows.recentColorsPositioned.value, [str(white), str(black)]);
      expect(stows.recentColorsChronological.value, [str(white), str(black)]);
    });

    test('replaces the oldest color in-place when full', () {
      stows.recentColorsLength.value = 2;

      RecentColors.onUsed(red);
      RecentColors.onUsed(green);
      RecentColors.onUsed(blue);

      // red was the oldest, so its position should be replaced by blue
      expect(stows.recentColorsPositioned.value, [str(green), str(blue)]);
      expect(stows.recentColorsChronological.value, [str(green), str(blue)]);
    });

    test('does not resave pinned colors', () {
      stows.pinnedColors.value = [str(white)];
      RecentColors.onUsed(white);

      expect(stows.recentColorsPositioned.value, isEmpty);
      expect(stows.recentColorsChronological.value, isEmpty);
    });

    test('does not save preset colors when dontSavePresets is true', () {
      stows.recentColorsDontSavePresets.value = true;

      final presetColor = ColorBar.colorPresets.first.color;
      RecentColors.onUsed(presetColor);

      expect(stows.recentColorsPositioned.value, isEmpty);
      expect(stows.recentColorsChronological.value, isEmpty);
    });

    test('saves preset colors when dontSavePresets is false', () {
      stows.recentColorsDontSavePresets.value = false;

      final presetColor = ColorBar.colorPresets.first.color;
      RecentColors.onUsed(presetColor);

      expect(stows.recentColorsPositioned.value, isNotEmpty);
      expect(stows.recentColorsChronological.value, isNotEmpty);
    });

    test('saves custom colors even when dontSavePresets is true', () {
      stows.recentColorsDontSavePresets.value = true;

      const color = Color(0xFF123456);
      RecentColors.onUsed(color);

      expect(stows.recentColorsPositioned.value, [str(color)]);
      expect(stows.recentColorsChronological.value, [str(color)]);
    });
  });

  group('RecentColors.truncate', () {
    test('truncates to length, respecting chronological order', () {
      RecentColors.onUsed(red);
      RecentColors.onUsed(blue);
      RecentColors.onUsed(green);
      RecentColors.onUsed(white);
      RecentColors.onUsed(black);
      RecentColors.onUsed(red);
      expect(stows.recentColorsPositioned.value.length, 5);

      RecentColors.truncate(2);
      expect(stows.recentColorsPositioned.value, [str(black), str(red)]);
      expect(stows.recentColorsChronological.value, [str(black), str(red)]);
    });

    test('does nothing if already length', () {
      RecentColors.onUsed(red);
      RecentColors.onUsed(blue);
      RecentColors.onUsed(green);
      RecentColors.onUsed(white);
      RecentColors.onUsed(black);
      expect(stows.recentColorsPositioned.value.length, 5);

      RecentColors.truncate(5);
      expect(stows.recentColorsPositioned.value.length, 5);

      RecentColors.truncate(100);
      expect(stows.recentColorsPositioned.value.length, 5);
    });
  });
}

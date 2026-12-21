import 'package:material_ui/material_ui.dart';
import 'package:saber/components/toolbar/color_bar.dart';
import 'package:saber/data/prefs.dart';

abstract class RecentColors {
  /// Saves a color in the recent colors stows.
  static void onUsed(Color color) {
    if (stows.recentColorsDontSavePresets.value) {
      // Only save custom colors, not the presets
      if (ColorBar.colorPresets.any((preset) => preset.color == color)) {
        return;
      }
    }

    final newColorString = color.toARGB32().toString();

    if (stows.pinnedColors.value.contains(newColorString)) {
      // do nothing, color is already pinned
    } else if (stows.recentColorsPositioned.value.contains(newColorString)) {
      // if it's already a recent color, move it to the top
      stows.recentColorsChronological.value.remove(newColorString);
      stows.recentColorsChronological.value.add(newColorString);
      stows.recentColorsChronological.notifyListeners();
    } else {
      if (stows.recentColorsPositioned.value.length >=
          stows.recentColorsLength.value) {
        // if full, replace the oldest color with the new one
        final removedColorString = stows.recentColorsChronological.value
            .removeAt(0);
        stows.recentColorsChronological.value.add(newColorString);
        final int removedColorPosition = stows.recentColorsPositioned.value
            .indexOf(removedColorString);
        stows.recentColorsPositioned.value[removedColorPosition] =
            newColorString;
      } else {
        // if not full, add the new color to the end
        stows.recentColorsChronological.value.add(newColorString);
        stows.recentColorsPositioned.value.insert(0, newColorString);
      }
      stows.recentColorsChronological.notifyListeners();
      stows.recentColorsPositioned.notifyListeners();
    }
  }

  /// Removes the oldest color
  static String _pop() {
    final removed = stows.recentColorsChronological.value.removeAt(0);
    stows.recentColorsPositioned.value.remove(removed);
    return removed;
  }

  /// Truncates the recent colors lists to [length].
  static void truncate(int length) {
    while (stows.recentColorsPositioned.value.length > length) {
      _pop();
    }
  }
}

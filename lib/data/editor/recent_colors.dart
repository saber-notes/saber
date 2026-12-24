import 'package:flutter/widgets.dart';
import 'package:saber/components/toolbar/color_bar.dart';
import 'package:saber/data/prefs.dart';
import 'package:stow_plain/stow_plain.dart';

class const RecentColors({
  /// Recent colors ordered by usage:
  /// the oldest color is first / newest color is last.
  required final PlainStow<List<String>> chronological,

  /// Recent colors in reverse display order.
  /// When full, a new color takes the slot of an older color.
  required final PlainStow<List<String>> positioned,
  required final PlainStow<bool> dontSavePresets,
  required final PlainStow<int> maxLength,
}) {
  /// Saves a recent color.
  void save(Color color) {
    if (dontSavePresets.value) {
      // Only save custom colors, not the presets
      if (ColorBar.colorPresets.any((preset) => preset.color == color)) {
        return;
      }
    }

    final newColorString = color.toARGB32().toString();

    if (stows.pinnedColors.value.contains(newColorString)) {
      // do nothing, color is already pinned
    } else if (positioned.value.contains(newColorString)) {
      // if it's already a recent color, move it to the top
      chronological.value.remove(newColorString);
      chronological.value.add(newColorString);
      chronological.notifyListeners();
    } else {
      if (positioned.value.length >= maxLength.value) {
        // if full, replace the oldest color with the new one
        final removedColorString = chronological.value.removeAt(0);
        chronological.value.add(newColorString);
        final removedColorPosition = positioned.value.indexOf(
          removedColorString,
        );
        positioned.value[removedColorPosition] = newColorString;
      } else {
        // if not full, add the new color to the end
        chronological.value.add(newColorString);
        positioned.value.insert(0, newColorString);
      }
      chronological.notifyListeners();
      positioned.notifyListeners();
    }
  }

  /// Remove a color from the recent colors.
  void remove(Color color) {
    final colorString = color.toARGB32().toString();
    chronological.value.remove(colorString);

    // Swap-remove with first to preserve positions of other colors.
    final position = positioned.value.indexOf(colorString);
    if (position != -1) {
      if (position != 0) {
        positioned.value[position] = positioned.value[0];
      }
      positioned.value.removeAt(0);
    }

    chronological.notifyListeners();
    positioned.notifyListeners();
  }

  /// Removes the oldest color
  String _pop() {
    final removed = chronological.value.removeAt(0);
    positioned.value.remove(removed);
    return removed;
  }

  /// Truncates the recent colors lists to [length].
  void truncate(int length) {
    while (positioned.value.length > length) {
      _pop();
    }
  }
}

import 'dart:math';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/theming/adaptive_icon.dart';
import 'package:saber/components/toolbar/color_bar.dart';
import 'package:saber/data/extensions/color_extensions.dart';
import 'package:saber/i18n/strings.g.dart';

/// Floating selection actions shown as an overlay on top of the canvas.
///
/// Unlike the old toolbar-embedded bar, this widget floats above the canvas
/// (see [Editor] overlay) so showing/hiding it never resizes the canvas
/// viewport (saber-notes/saber#1857).
///
/// In addition to duplicate/delete, it exposes stroke color editing inline,
/// which previously required opening the separate color bar.
class SelectionBar extends StatelessWidget {
  final VoidCallback duplicateSelection;
  final VoidCallback deleteSelection;
  final ValueChanged<Color> setColor;
  final Color? currentColor;
  final bool invert;

  /// Available width of the canvas the bar floats over. When null, falls
  /// back to the screen width. The Editor overlay passes the canvas width
  /// so the presets cap themselves correctly with a vertical toolbar.
  final double? maxWidth;

  const new({
    super.key,
    required this.duplicateSelection,
    required this.deleteSelection,
    required this.setColor,
    required this.currentColor,
    this.invert = false,
    this.maxWidth,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);

    // Keep the overlay compact: the 10 main presets.
    // Pastels remain available through the regular color bar.
    final presets = ColorBar.colorPresets.take(10).toList();
    // Null for image-only selections (see Select.getDominantStrokeColor).
    final selectedColor = currentColor;

    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(24),
      color: colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: .min,
          children: [
            // Color presets only apply to strokes; hide them for image-only
            // selections where `currentColor` is null and taps are no-ops.
            // The scroll view keeps the 10 dots from overflowing narrow
            // phone canvases and clipping the action buttons.
            if (selectedColor != null)
              ConstrainedBox(
                // Self-bounding (no flex) so this never throws
                // "RenderFlex unbounded + flex" in unbounded parents.
                // Reserve ~160px for buttons + divider + padding;
                // presets scroll past that on narrow phones.
                constraints: BoxConstraints(
                  maxWidth: max(
                    0.0,
                    (maxWidth ??
                            MediaQuery.maybeSizeOf(context)?.width ??
                            800) -
                        160,
                  ),
                ),
                child: SingleChildScrollView(
                  scrollDirection: .horizontal,
                  child: Row(
                    mainAxisSize: .min,
                    children: [
                      for (final preset in presets)
                        _ColorDot(
                          color: preset.color,
                          invert: invert,
                          selected:
                              selectedColor.withAlpha(255).toARGB32() ==
                              preset.color.toARGB32(),
                          tooltip: preset.name,
                          onTap: () => setColor(preset.color),
                        ),
                    ],
                  ),
                ),
              ),
            if (selectedColor != null)
              Container(
                width: 1,
                height: 24,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: colorScheme.onSurface.withValues(alpha: 0.2),
              ),
            IconButton(
              onPressed: duplicateSelection,
              style: TextButton.styleFrom(
                foregroundColor: colorScheme.secondary,
                backgroundColor: Colors.transparent,
                shape: const CircleBorder(),
              ),
              tooltip: t.editor.selectionBar.duplicate,
              icon: const AdaptiveIcon(
                icon: Icons.content_copy,
                cupertinoIcon: CupertinoIcons.doc_on_clipboard,
              ),
            ),
            IconButton(
              onPressed: deleteSelection,
              style: TextButton.styleFrom(
                foregroundColor: colorScheme.secondary,
                backgroundColor: Colors.transparent,
                shape: const CircleBorder(),
              ),
              tooltip: t.editor.selectionBar.delete,
              icon: const AdaptiveIcon(
                icon: Icons.delete,
                cupertinoIcon: CupertinoIcons.delete,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const new({
    required this.color,
    required this.invert,
    required this.selected,
    required this.tooltip,
    required this.onTap,
  });

  final Color color;
  final bool invert;
  final bool selected;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: color.withInversion(invert).withValues(alpha: 1),
              shape: .circle,
              border: Border.all(
                color: selected
                    ? colorScheme.primary
                    : colorScheme.onSurface.withValues(alpha: 0.2),
                width: selected ? 2 : 1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

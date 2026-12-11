import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter_quill/flutter_quill.dart';
import 'package:image/image.dart' as im;
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pool/pool.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_preview.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/is_this_a_test.dart';
import 'package:screenshot/screenshot.dart';

abstract class EditorExporter {
  /// Most* strokes can be drawn to the PDF canvas as vector graphics.
  /// This function returns true if [stroke] is one of those strokes.
  ///
  /// Strokes that can't be drawn as vector graphics include:
  /// - Highlighter strokes, because PDFs don't support transparency
  /// - Pencil strokes, which need a special shader to look correct
  static bool shouldRasterizeStroke(Stroke stroke) {
    return stroke.toolId == .highlighter || stroke.toolId == .pencil;
  }

  /// Parses a 1-based page range like "1, 3-5, 8" into 0-based page indexes.
  ///
  /// Returns `null` when [input] is empty or "all", meaning all [pageCount]
  /// pages should be exported. Otherwise returns the requested indexes with
  /// duplicates removed (order preserved); out-of-range pages and malformed
  /// tokens are ignored. Returns an empty list when nothing valid was found.
  ///
  /// See saber-notes/saber#1852.
  static List<int>? parsePageRange(String input, int pageCount) {
    final trimmed = input.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'all') return null;

    // Allow spaces around hyphens ("1 - 3") without changing tokenization.
    final normalized = trimmed.replaceAll(RegExp(r'\s*-\s*'), '-');

    final indexes = <int>[];
    final seen = <int>{};
    for (final token in normalized.split(RegExp(r'[,;\s]+'))) {
      if (token.isEmpty) continue;
      if (token.contains('-')) {
        final parts = token.split('-');
        if (parts.length != 2) continue;
        final start = int.tryParse(parts[0].trim());
        final end = int.tryParse(parts[1].trim());
        if (start == null || end == null) continue;
        // Clamp before looping so huge ranges can't hang the UI thread.
        var from = start < end ? start : end;
        var to = start < end ? end : start;
        if (from < 1) from = 1;
        if (to > pageCount) to = pageCount;
        for (var p = from; p <= to; p++) {
          if (seen.add(p - 1)) indexes.add(p - 1);
        }
      } else {
        final p = int.tryParse(token.trim());
        if (p == null) continue;
        if (p >= 1 && p <= pageCount && seen.add(p - 1)) {
          indexes.add(p - 1);
        }
      }
    }
    return indexes;
  }

  /// Exports [coreInfo] as a PDF document.
  ///
  /// When [pageIndexes] is provided, only those 0-based pages are exported,
  /// in the given order (duplicates and out-of-range indexes are ignored).
  /// Otherwise all pages are exported.
  ///
  /// Callers must ensure a non-empty page selection: exporting zero pages
  /// yields an invalid empty document.
  ///
  /// See saber-notes/saber#1852.
  static Future<pw.Document> generatePdf(
    EditorCoreInfo coreInfo,
    BuildContext context, {
    List<int>? pageIndexes,
  }) async {
    final bool exportAll = pageIndexes == null;
    final int originalPageCount = coreInfo.pages.length;
    // Decided from the ORIGINAL last page so the trim never depends on
    // the requested order (e.g. "3,1,2" must not drop an explicitly
    // selected non-trailing page).
    final bool originalLastIsEmpty =
        coreInfo.pages.isNotEmpty && coreInfo.pages.last.isEmpty;
    final originalLastPage = coreInfo.pages.isNotEmpty
        ? coreInfo.pages.last
        : null;
    bool isFullRangeExport = exportAll;
    if (!exportAll) {
      // Export only the requested pages (1-based UI, 0-based here),
      // preserving the requested order and dropping duplicates.
      // See saber-notes/saber#1852.
      final seen = <int>{};
      coreInfo = coreInfo.copyWith(
        pages: [
          for (final i in pageIndexes)
            if (i >= 0 && i < coreInfo.pages.length && seen.add(i))
              coreInfo.pages[i],
        ],
      );
      // An explicit range covering every page (e.g. the default "1-N"
      // dialog value) is semantically a full export, so it gets the same
      // trailing-empty-page trim as `exportAll` below.
      // `seen` only holds in-range deduped indexes, so reaching the
      // original count implies the full set {0..N-1}.
      if (seen.length == originalPageCount) isFullRangeExport = true;
    }
    if (isFullRangeExport &&
        originalLastIsEmpty &&
        originalLastPage != null &&
        coreInfo.pages.length > 1) {
      // don't export the empty last page (matched by identity, so a
      // reordered full-range selection drops the right page even if
      // EditorPage ever gains value equality)
      coreInfo = coreInfo.copyWith(
        pages: coreInfo.pages
            .where((page) => !identical(page, originalLastPage))
            .toList(),
      );
    }

    final pdf = pw.Document();

    // screenshot each page
    final pool = Pool((Platform.numberOfProcessors ~/ 2).clamp(1, 4));
    final pageScreenshots = await Future.wait(
      List.generate(
        coreInfo.pages.length,
        (pageIndex) => pool.withResource(() async {
          final uiImage = await screenshotPage(
            coreInfo: coreInfo,
            pageIndex: pageIndex,
          );
          final byteData = await uiImage.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          assert(
            byteData != null,
            'Judging by the code, this should never be null.',
          );
          final imImage = im.Image.fromBytes(
            width: uiImage.width,
            height: uiImage.height,
            bytes: byteData!.buffer,
            order: im.ChannelOrder.rgba,
          );
          uiImage.dispose();
          return imImage;
        }),
      ),
    );

    for (int pageIndex = 0; pageIndex < pageScreenshots.length; ++pageIndex) {
      final page = coreInfo.pages[pageIndex];
      final pageSize = page.size;
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(pageSize.width, pageSize.height),
          build: (pw.Context context) {
            return pw.SizedBox(
              width: pageSize.width,
              height: pageSize.height,
              child: pw.CustomPaint(
                foregroundPainter: (PdfGraphics pdfGraphics, PdfPoint size) {
                  final backgroundColor = PdfColor.fromInt(
                    coreInfo.backgroundColor?.toARGB32() ??
                        InnerCanvas.defaultBackgroundColor.toARGB32(),
                  ).flatten();

                  final strokes = page.strokes.where(
                    (stroke) => !shouldRasterizeStroke(stroke),
                  );
                  for (final stroke in strokes) {
                    final strokeColor = PdfColor.fromInt(
                      stroke.color.toARGB32(),
                    ).flatten(background: backgroundColor);

                    /// Whether we need to fill the shape, or draw its stroke
                    final bool shouldFillShape;
                    if (stroke is CircleStroke) {
                      shouldFillShape = false;
                      pdfGraphics.drawEllipse(
                        stroke.center.dx,
                        pageSize.height - stroke.center.dy,
                        stroke.radius,
                        stroke.radius,
                        clockwise: false,
                      );
                    } else if (stroke is RectangleStroke) {
                      shouldFillShape = false;
                      final strokeSize = stroke.options.size;
                      pdfGraphics.drawRRect(
                        stroke.rect.left,
                        pageSize.height - stroke.rect.bottom,
                        stroke.rect.width,
                        stroke.rect.height,
                        strokeSize / 4,
                        strokeSize / 4,
                      );
                    } else if (stroke.isDot) {
                      // a dot (single-tap / very short stroke, see #1851)
                      shouldFillShape = true;
                      final bounds = stroke.lowQualityPath.getBounds();
                      final radius =
                          max(bounds.size.width, stroke.options.size) / 2;
                      pdfGraphics.drawEllipse(
                        bounds.center.dx,
                        pageSize.height - bounds.center.dy,
                        radius,
                        radius,
                      );
                    } else {
                      shouldFillShape = true;
                      pdfGraphics.drawShape(stroke.toSvgPath());
                    }

                    if (shouldFillShape) {
                      // fill
                      pdfGraphics.setFillColor(strokeColor);
                      pdfGraphics.fillPath();
                    } else {
                      // stroke
                      pdfGraphics.setStrokeColor(strokeColor);
                      pdfGraphics.setLineWidth(stroke.options.size);
                      pdfGraphics.strokePath();
                    }
                  }
                },
                child: pw.Image(
                  pw.ImageImage(pageScreenshots[pageIndex]),
                  width: pageSize.width,
                  height: pageSize.height,
                ),
              ),
            );
          },
        ),
      );
    }

    return pdf;
  }

  /// Returns a screenshot of the page at [pageIndex] in [coreInfo].
  ///
  /// Note that screenshots do not include most* strokes
  /// because they're added separately to the PDF as vector graphics.
  /// See [shouldRasterizeStroke] for more details, or set
  /// [rasterizeAllStrokes] to true to include all strokes in the screenshot.
  ///
  /// You must dispose this image when you're done.
  static Future<ui.Image> screenshotPage({
    required EditorCoreInfo coreInfo,
    required int pageIndex,
    bool rasterizeAllStrokes = false,
    Size? targetSize,
    double? cropHeight,
    double pixelRatio = 2,
  }) async {
    final page = coreInfo.pages[pageIndex].cloneForRasterization(
      rasterizeAllStrokes: rasterizeAllStrokes,
    );

    final imagesToLoad = [
      ?page.backgroundImage,
      ...page.images,
    ].where((image) => !image.loadedIn).toList(growable: false);
    await Future.wait(imagesToLoad.map((image) => image.loadIn()))
        .timeout(const Duration(seconds: 10), onTimeout: () => const []);

    try {
      targetSize ??= page.size;
      coreInfo = coreInfo.copyWith(
        pages: [for (var i = 0; i < coreInfo.pages.length; ++i) page],
      );
      return await ScreenshotController.widgetToUiImage(
        EditorExporterTheme(
          targetSize: targetSize,
          child: CanvasPreview(
            pageIndex: pageIndex,
            height: cropHeight,
            coreInfo: coreInfo,
          ),
        ),
        pixelRatio: pixelRatio,
        targetSize: targetSize,
        delay: isThisATest ? .zero : const Duration(milliseconds: 200),
      );
    } finally {
      for (final image in imagesToLoad) unawaited(image.loadOut());
      page.disposeClonedData();
    }
  }
}

/// Applies a consistent theme to its [child] so that exports
/// look the same regardless of the user's current theme or device.
class EditorExporterTheme extends StatelessWidget {
  const new({super.key, required this.targetSize, required this.child});

  final Size targetSize;
  final Widget child;

  static final theme = ThemeData(
    brightness: .light,
    colorScheme: const ColorScheme.light(
      primary: Colors.blue,
      secondary: Colors.red,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return MediaQuery(
      data: MediaQueryData(size: targetSize),
      child: Localizations(
        // needed to avoid errors with Quill, but not actually used
        locale: const Locale('en', 'US'),
        delegates: const [
          ...GlobalMaterialLocalizations.delegates,
          FlutterQuillLocalizations.delegate,
        ],
        child: Theme(
          data: theme,
          child: DefaultTextStyle(
            style: theme.textTheme.bodyMedium!,
            child: SizedBox(
              width: targetSize.width,
              height: targetSize.height,
              child: FittedBox(
                fit: BoxFit.cover,
                alignment: Alignment.topLeft,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

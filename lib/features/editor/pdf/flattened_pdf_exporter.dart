import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:pdf/pdf.dart' as pdf;

import '../../../core/models/page_elements.dart';
import '../../../core/storage/asset_store.dart';
import '../../library/models/library_models.dart';
import '../canvas/template_paper_painter.dart';
import '../ink/stroke_geometry.dart';
import '../tools/text_box_renderer.dart';
import 'pdf_document_service.dart';

/// Configuration controlling rasterization DPI and paper colors for flattened PDF export.
class FlattenedPdfExportOptions {
  const FlattenedPdfExportOptions({
    this.pdfBackgroundDpi = 216.0,
    this.textLayerDpi = 300.0,
    this.maxRasterDimensionPx = 3600,
    this.paperColor = TemplatePaperRenderer.defaultPaperColor,
    this.ruleColor = TemplatePaperRenderer.defaultRuleColor,
  });

  final double pdfBackgroundDpi;
  final double textLayerDpi;
  final int maxRasterDimensionPx;
  final Color paperColor;
  final Color ruleColor;

  double get effectivePdfBackgroundDpi =>
      pdfBackgroundDpi.isFinite ? pdfBackgroundDpi.clamp(144.0, 300.0) : 216.0;

  double get effectiveTextLayerDpi =>
      textLayerDpi.isFinite ? textLayerDpi.clamp(144.0, 300.0) : 300.0;
}

/// Callback that rasterizes a page's [TextElement] boxes into a transparent RGBA bitmap.
typedef TextLayerRasterizer = Future<PdfRenderedBitmap?> Function({
  required Size pageSizePt,
  required List<TextElement> textBoxes,
  required double dpi,
});

/// Default Flutter-engine text rasterizer preserving Thai shaping and Emoji glyphs.
Future<PdfRenderedBitmap?> defaultFlutterTextLayerRasterizer({
  required Size pageSizePt,
  required List<TextElement> textBoxes,
  required double dpi,
}) async {
  if (textBoxes.isEmpty) {
    return null;
  }
  if (!pageSizePt.width.isFinite ||
      !pageSizePt.height.isFinite ||
      pageSizePt.width <= 0 ||
      pageSizePt.height <= 0) {
    return null;
  }

  final safeDpi = dpi.isFinite ? dpi.clamp(144.0, 300.0) : 300.0;
  var scale = safeDpi / 72.0;
  final longestPx = math.max(pageSizePt.width, pageSizePt.height) * scale;
  if (longestPx > 3600.0) {
    scale *= 3600.0 / longestPx;
  }

  final widthPx = math.max(1, (pageSizePt.width * scale).round());
  final heightPx = math.max(1, (pageSizePt.height * scale).round());

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.scale(scale, scale);

  for (final box in textBoxes) {
    TextBoxRenderer.paint(canvas, box);
  }

  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(widthPx, heightPx);
    final byteData =
        await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    if (byteData == null) {
      return null;
    }
    return PdfRenderedBitmap(
      widthPx: widthPx,
      heightPx: heightPx,
      rgbaBytes: byteData.buffer.asUint8List(),
    );
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

/// Exports a [NotebookDocument] into a flattened PDF with vector templates,
/// 216–300 DPI PDF backgrounds, vector ink/shapes with `BlendMode.multiply`
/// highlighter layering, embedded images, and 300 DPI shaped Thai/Emoji text.
class FlattenedPdfExporter {
  FlattenedPdfExporter({
    required this.assetStore,
    required this.pdfService,
    TextLayerRasterizer? textLayerRasterizer,
  }) : _textLayerRasterizer =
            textLayerRasterizer ?? defaultFlutterTextLayerRasterizer;

  static const double _opaqueHighlighterFallbackAlpha = 0.45;
  static const double _ellipseKappa = 0.5522847498307936;

  final AssetStore assetStore;
  final PdfDocumentService pdfService;
  final TextLayerRasterizer _textLayerRasterizer;

  Future<Uint8List> exportNotebook(
    NotebookDocument document, {
    FlattenedPdfExportOptions options = const FlattenedPdfExportOptions(),
  }) async {
    final outDoc = pdf.PdfDocument();
    final openHandles = <String, PdfDocumentHandle>{};

    try {
      for (final page in document.pages) {
        final w = page.sizePt.width;
        final h = page.sizePt.height;
        if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) {
          continue;
        }

        final pdfPage = pdf.PdfPage(
          outDoc,
          pageFormat: pdf.PdfPageFormat(w, h, marginAll: 0),
        );
        final g = pdfPage.getGraphics();

        g.saveContext();
        g.drawRect(0, 0, w, h);
        g.clipPath();

        // 1. Background layer (high-DPI PDF raster or pure vector template).
        await _paintBackground(
          outDoc: outDoc,
          g: g,
          page: page,
          openHandles: openHandles,
          options: options,
        );

        final highlighterStrokes = <Stroke>[];
        final opaqueStrokes = <Stroke>[];
        for (final stroke in page.content.strokes) {
          if (stroke.toolType == ToolType.highlighter) {
            highlighterStrokes.add(stroke);
          } else if (stroke.toolType == ToolType.pen) {
            opaqueStrokes.add(stroke);
          }
        }

        final highlighterShapes = <ShapeElement>[];
        final opaqueShapes = <ShapeElement>[];
        for (final shape in page.content.shapes) {
          if (shape.isHighlighter) {
            highlighterShapes.add(shape);
          } else {
            opaqueShapes.add(shape);
          }
        }

        // 2. Highlighter layer beneath opaque ink using PDF /BM /Multiply.
        if (highlighterStrokes.isNotEmpty || highlighterShapes.isNotEmpty) {
          for (final stroke in highlighterStrokes) {
            _paintHighlighterStroke(g, stroke, pageHeightPt: h);
          }
          for (final shape in highlighterShapes) {
            _paintShape(g, shape, pageHeightPt: h, isHighlighter: true);
          }
        }

        // 3. Opaque ink strokes & opaque vector shapes.
        if (opaqueStrokes.isNotEmpty || opaqueShapes.isNotEmpty) {
          g.saveContext();
          g.setGraphicState(
            const pdf.PdfGraphicState(
              blendMode: pdf.PdfBlendMode.normal,
              strokeOpacity: 1.0,
              fillOpacity: 1.0,
            ),
          );
          for (final stroke in opaqueStrokes) {
            _paintInkStroke(g, stroke, pageHeightPt: h);
          }
          for (final shape in opaqueShapes) {
            _paintShape(g, shape, pageHeightPt: h, isHighlighter: false);
          }
          g.restoreContext();
        }

        // 4. Embedded images (forward-compatible for M4).
        if (page.content.images.isNotEmpty) {
          await _paintImages(
            outDoc: outDoc,
            g: g,
            images: page.content.images,
            pageHeightPt: h,
          );
        }

        // 5. Shaped text layer at 300 DPI (forward-compatible for M4).
        if (page.content.textBoxes.isNotEmpty) {
          final textBitmap = await _textLayerRasterizer(
            pageSizePt: Size(w, h),
            textBoxes: page.content.textBoxes,
            dpi: options.effectiveTextLayerDpi,
          );
          if (textBitmap != null) {
            final textImage = pdf.PdfImage(
              outDoc,
              image: textBitmap.rgbaBytes,
              width: textBitmap.widthPx,
              height: textBitmap.heightPx,
              alpha: true,
            );
            g.drawImage(textImage, 0, 0, w, h);
          }
        }

        g.restoreContext();
      }
      return await outDoc.save();
    } finally {
      for (final handle in openHandles.values) {
        try {
          await handle.dispose();
        } catch (_) {
          // Ensure every opened document handle is released.
        }
      }
    }
  }

  Future<void> _paintBackground({
    required pdf.PdfDocument outDoc,
    required pdf.PdfGraphics g,
    required EditorPageState page,
    required Map<String, PdfDocumentHandle> openHandles,
    required FlattenedPdfExportOptions options,
  }) async {
    final w = page.sizePt.width;
    final h = page.sizePt.height;

    if (page.isPdfPage) {
      g.setFillColor(const pdf.PdfColor(1.0, 1.0, 1.0));
      g.drawRect(0, 0, w, h);
      g.fillPath();

      final assetId = page.pdfAssetId!;
      var handle = openHandles[assetId];
      if (handle == null) {
        final pdfFile = assetStore.resolvePdfFile(assetId);
        if (!await pdfFile.exists()) {
          throw InvalidPdfException(
            'Source PDF asset "$assetId" is missing from local storage.',
          );
        }
        handle = await pdfService.openFile(pdfFile);
        openHandles[assetId] = handle;
      }

      final scale = options.effectivePdfBackgroundDpi / 72.0;
      var targetW = w * scale;
      var targetH = h * scale;
      final longest = math.max(targetW, targetH);
      final maxDim = math.max(1, options.maxRasterDimensionPx);
      if (longest > maxDim) {
        final clampFactor = maxDim / longest;
        targetW *= clampFactor;
        targetH *= clampFactor;
      }

      final bitmap = await handle.renderPageBitmap(
        pageNumber: page.pdfPageIndex!,
        widthPx: math.max(1, targetW.round()),
        heightPx: math.max(1, targetH.round()),
      );
      if (bitmap == null) {
        return;
      }

      final bgImage = pdf.PdfImage(
        outDoc,
        image: bitmap.toRgbBytesOpaqueWhite(),
        width: bitmap.widthPx,
        height: bitmap.heightPx,
        alpha: false,
      );
      g.drawImage(bgImage, 0, 0, w, h);
      return;
    }

    // Vector template background matching TemplatePaperRenderer constants.
    g.setFillColor(_toOpaquePdfColor(options.paperColor.toARGB32()));
    g.drawRect(0, 0, w, h);
    g.fillPath();

    final ruleColor = _toOpaquePdfColor(options.ruleColor.toARGB32());
    switch (page.template) {
      case PaperTemplate.blank:
        break;
      case PaperTemplate.ruled:
        g.setStrokeColor(ruleColor);
        g.setLineWidth(0.75);
        final startY = h >=
                TemplatePaperRenderer.ruledTopMarginPt +
                    TemplatePaperRenderer.ruledSpacingPt
            ? TemplatePaperRenderer.ruledTopMarginPt
            : TemplatePaperRenderer.ruledSpacingPt;
        for (var y = startY; y < h; y += TemplatePaperRenderer.ruledSpacingPt) {
          final py = _pdfY(y, h);
          g.drawLine(0, py, w, py);
          g.strokePath();
        }
        if (w > TemplatePaperRenderer.ruledLeftMarginPt) {
          g.setLineWidth(1.0);
          g.drawLine(
            TemplatePaperRenderer.ruledLeftMarginPt,
            0,
            TemplatePaperRenderer.ruledLeftMarginPt,
            h,
          );
          g.strokePath();
        }
      case PaperTemplate.grid:
        g.setStrokeColor(ruleColor);
        g.setLineWidth(0.75);
        for (var x = TemplatePaperRenderer.gridSpacingPt;
            x < w;
            x += TemplatePaperRenderer.gridSpacingPt) {
          g.drawLine(x, 0, x, h);
          g.strokePath();
        }
        for (var y = TemplatePaperRenderer.gridSpacingPt;
            y < h;
            y += TemplatePaperRenderer.gridSpacingPt) {
          final py = _pdfY(y, h);
          g.drawLine(0, py, w, py);
          g.strokePath();
        }
      case PaperTemplate.dotted:
        g.setFillColor(ruleColor);
        final r = TemplatePaperRenderer.dotRadiusPt;
        for (var y = TemplatePaperRenderer.dotSpacingPt;
            y < h;
            y += TemplatePaperRenderer.dotSpacingPt) {
          final py = _pdfY(y, h);
          for (var x = TemplatePaperRenderer.dotSpacingPt;
              x < w;
              x += TemplatePaperRenderer.dotSpacingPt) {
            g.drawEllipse(x, py, r, r);
          }
        }
        g.fillPath();
    }
  }

  void _paintHighlighterStroke(
    pdf.PdfGraphics g,
    Stroke stroke, {
    required double pageHeightPt,
  }) {
    if (stroke.points.isEmpty ||
        !stroke.baseWidthPt.isFinite ||
        stroke.baseWidthPt <= 0) {
      return;
    }

    final segments = StrokeGeometry.buildCenterlineSegments(
      stroke.points,
      isHighlighter: true,
    );
    if (segments.isEmpty) return;

    final alpha = _resolveHighlighterAlpha(stroke.colorArgb);
    g.saveContext();
    g.setGraphicState(
      pdf.PdfGraphicState(
        blendMode: pdf.PdfBlendMode.multiply,
        strokeOpacity: alpha,
        fillOpacity: alpha,
      ),
    );
    g.setStrokeColor(_toOpaquePdfColor(stroke.colorArgb));
    g.setLineWidth(stroke.baseWidthPt);
    g.setLineCap(pdf.PdfLineCap.square);
    g.setLineJoin(pdf.PdfLineJoin.round);
    _traceQuadraticSegments(g, segments, pageHeightPt);
    g.strokePath();
    g.restoreContext();
  }

  void _paintInkStroke(
    pdf.PdfGraphics g,
    Stroke stroke, {
    required double pageHeightPt,
  }) {
    if (stroke.points.isEmpty ||
        !stroke.baseWidthPt.isFinite ||
        stroke.baseWidthPt <= 0) {
      return;
    }

    final color = _toOpaquePdfColor(stroke.colorArgb);
    final alpha = _normalizedAlpha(stroke.colorArgb);

    g.saveContext();
    if (alpha < 1.0) {
      g.setGraphicState(
        pdf.PdfGraphicState(
          blendMode: pdf.PdfBlendMode.normal,
          strokeOpacity: alpha,
          fillOpacity: alpha,
        ),
      );
    }

    if (stroke.penKind == PenKind.fountain) {
      final geometry = StrokeGeometry.buildFountainOutlineGeometry(
        stroke.points,
        stroke.baseWidthPt,
      );
      if (geometry.isEmpty) {
        g.restoreContext();
        return;
      }
      g.setFillColor(color);
      if (geometry.dotCenter != null && geometry.dotRadius != null) {
        g.drawEllipse(
          geometry.dotCenter!.dx,
          _pdfY(geometry.dotCenter!.dy, pageHeightPt),
          geometry.dotRadius!,
          geometry.dotRadius!,
        );
        g.fillPath();
      } else {
        final polygon = geometry.polygon;
        g.moveTo(polygon.first.dx, _pdfY(polygon.first.dy, pageHeightPt));
        for (var i = 1; i < polygon.length; i++) {
          g.lineTo(polygon[i].dx, _pdfY(polygon[i].dy, pageHeightPt));
        }
        g.closePath();
        g.fillPath();
      }
      g.restoreContext();
      return;
    }

    final segments = StrokeGeometry.buildCenterlineSegments(stroke.points);
    if (segments.isEmpty) {
      g.restoreContext();
      return;
    }
    g.setStrokeColor(color);
    g.setLineWidth(stroke.baseWidthPt);
    g.setLineCap(pdf.PdfLineCap.round);
    g.setLineJoin(pdf.PdfLineJoin.round);
    _traceQuadraticSegments(g, segments, pageHeightPt);
    g.strokePath();
    g.restoreContext();
  }

  void _paintShape(
    pdf.PdfGraphics g,
    ShapeElement shape, {
    required double pageHeightPt,
    required bool isHighlighter,
  }) {
    if (!shape.strokeWidthPt.isFinite || shape.strokeWidthPt <= 0) return;

    final left = math.min(shape.start.dx, shape.end.dx);
    final right = math.max(shape.start.dx, shape.end.dx);
    final top = math.min(shape.start.dy, shape.end.dy);
    final bottom = math.max(shape.start.dy, shape.end.dy);
    final rectW = right - left;
    final rectH = bottom - top;

    final alpha = isHighlighter
        ? _resolveHighlighterAlpha(shape.colorArgb)
        : _normalizedAlpha(shape.colorArgb);

    g.saveContext();
    if (isHighlighter || alpha < 1.0) {
      g.setGraphicState(
        pdf.PdfGraphicState(
          blendMode: isHighlighter
              ? pdf.PdfBlendMode.multiply
              : pdf.PdfBlendMode.normal,
          strokeOpacity: alpha,
          fillOpacity: alpha,
        ),
      );
    }

    g.setStrokeColor(_toOpaquePdfColor(shape.colorArgb));
    g.setLineWidth(shape.strokeWidthPt);
    g.setLineCap(
      isHighlighter ? pdf.PdfLineCap.square : pdf.PdfLineCap.round,
    );
    g.setLineJoin(pdf.PdfLineJoin.round);

    switch (shape.kind) {
      case ShapeKind.line:
        g.drawLine(
          shape.start.dx,
          _pdfY(shape.start.dy, pageHeightPt),
          shape.end.dx,
          _pdfY(shape.end.dy, pageHeightPt),
        );
      case ShapeKind.rectangle:
        g.drawRect(left, _pdfY(bottom, pageHeightPt), rectW, rectH);
      case ShapeKind.ellipse:
        final rx = rectW * 0.5;
        final ry = rectH * 0.5;
        final cx = left + rx;
        final cy = _pdfY(top + ry, pageHeightPt);
        _traceEllipse(g, cx, cy, rx, ry);
      case ShapeKind.triangle:
        // Matches CommittedPageRenderer vertex order.
        final centerX = (left + right) * 0.5;
        g.moveTo(centerX, _pdfY(top, pageHeightPt));
        g.lineTo(right, _pdfY(bottom, pageHeightPt));
        g.lineTo(left, _pdfY(bottom, pageHeightPt));
        g.closePath();
    }
    g.strokePath();
    g.restoreContext();
  }

  Future<void> _paintImages({
    required pdf.PdfDocument outDoc,
    required pdf.PdfGraphics g,
    required List<ImageElement> images,
    required double pageHeightPt,
  }) async {
    for (final item in images) {
      if (!item.widthPt.isFinite ||
          !item.heightPt.isFinite ||
          item.widthPt <= 0 ||
          item.heightPt <= 0) {
        continue;
      }
      final file = assetStore.resolveImageFile(item.assetId);
      if (file == null || !await file.exists()) {
        continue;
      }
      final bytes = await file.readAsBytes();
      final pdfImage = await _decodePdfImage(outDoc, bytes);
      if (pdfImage == null) {
        continue;
      }
      final cx = item.x + item.widthPt * 0.5;
      final cyPdf = _pdfY(item.y + item.heightPt * 0.5, pageHeightPt);

      g.saveContext();
      final transform = Matrix4.identity()
        ..translateByDouble(cx, cyPdf, 0.0, 1.0)
        ..rotateZ(-item.rotationRad);
      g.setTransform(transform);
      g.drawImage(
        pdfImage,
        -item.widthPt * 0.5,
        -item.heightPt * 0.5,
        item.widthPt,
        item.heightPt,
      );
      g.restoreContext();
    }
  }

  Future<pdf.PdfImage?> _decodePdfImage(
    pdf.PdfDocument outDoc,
    Uint8List bytes,
  ) async {
    try {
      return pdf.PdfImage.file(outDoc, bytes: bytes);
    } catch (_) {
      // Fallback via Flutter image codec for formats dart_pdf cannot parse
      // natively (such as WebP, HEIC, or GIF).
      ui.Codec? codec;
      ui.Image? image;
      try {
        codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        image = frame.image;
        final data =
            await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
        if (data == null) {
          return null;
        }
        return pdf.PdfImage(
          outDoc,
          image: data.buffer.asUint8List(),
          width: image.width,
          height: image.height,
          alpha: true,
        );
      } catch (_) {
        return null;
      } finally {
        image?.dispose();
        codec?.dispose();
      }
    }
  }

  void _traceQuadraticSegments(
    pdf.PdfGraphics g,
    List<QuadraticCurveSegment> segments,
    double pageHeightPt,
  ) {
    final first = segments.first;
    g.moveTo(first.start.dx, _pdfY(first.start.dy, pageHeightPt));
    if (segments.length == 1) {
      g.lineTo(first.end.dx, _pdfY(first.end.dy, pageHeightPt));
      return;
    }

    for (var i = 0; i < segments.length - 1; i++) {
      final seg = segments[i];
      // Exact algebraic elevation from quadratic (p0, c, p2) to cubic (c1, c2, p2).
      final c1x = seg.start.dx + (seg.control.dx - seg.start.dx) * (2.0 / 3.0);
      final c1y = seg.start.dy + (seg.control.dy - seg.start.dy) * (2.0 / 3.0);
      final c2x = seg.end.dx + (seg.control.dx - seg.end.dx) * (2.0 / 3.0);
      final c2y = seg.end.dy + (seg.control.dy - seg.end.dy) * (2.0 / 3.0);
      g.curveTo(
        c1x,
        _pdfY(c1y, pageHeightPt),
        c2x,
        _pdfY(c2y, pageHeightPt),
        seg.end.dx,
        _pdfY(seg.end.dy, pageHeightPt),
      );
    }
    final last = segments.last;
    g.lineTo(last.end.dx, _pdfY(last.end.dy, pageHeightPt));
  }

  void _traceEllipse(
    pdf.PdfGraphics g,
    double cx,
    double cy,
    double rx,
    double ry,
  ) {
    final ox = rx * _ellipseKappa;
    final oy = ry * _ellipseKappa;
    g.moveTo(cx - rx, cy);
    g.curveTo(cx - rx, cy + oy, cx - ox, cy + ry, cx, cy + ry);
    g.curveTo(cx + ox, cy + ry, cx + rx, cy + oy, cx + rx, cy);
    g.curveTo(cx + rx, cy - oy, cx + ox, cy - ry, cx, cy - ry);
    g.curveTo(cx - ox, cy - ry, cx - rx, cy - oy, cx - rx, cy);
    g.closePath();
  }

  static double _pdfY(double flutterY, double pageHeightPt) =>
      pageHeightPt - flutterY;

  static double _normalizedAlpha(int colorArgb) =>
      ((colorArgb >>> 24) & 0xFF) / 255.0;

  static double _resolveHighlighterAlpha(int colorArgb) {
    if ((colorArgb >>> 24) == 0xFF) {
      return _opaqueHighlighterFallbackAlpha;
    }
    return _normalizedAlpha(colorArgb);
  }

  static pdf.PdfColor _toOpaquePdfColor(int colorArgb) {
    final r = ((colorArgb >>> 16) & 0xFF) / 255.0;
    final gr = ((colorArgb >>> 8) & 0xFF) / 255.0;
    final b = (colorArgb & 0xFF) / 255.0;
    return pdf.PdfColor(r, gr, b);
  }
}

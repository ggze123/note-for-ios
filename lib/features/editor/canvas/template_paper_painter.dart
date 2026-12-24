import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import '../../../core/geometry/page_coordinate_transform.dart';
import '../../../core/models/page_elements.dart';
import '../ink/stroke_geometry.dart';
import '../tools/text_box_renderer.dart';

/// Paints light-tone v1 paper backgrounds and guide lines in logical PDF points.
class TemplatePaperRenderer {
  const TemplatePaperRenderer._();

  static const Color defaultPaperColor = Color(0xFFFFFEFA);
  static const Color defaultRuleColor = Color(0xFFD9E1DC);

  static const double ruledSpacingPt = 24.0;
  static const double ruledTopMarginPt = 48.0;
  static const double ruledLeftMarginPt = 56.0;
  static const double gridSpacingPt = 20.0;
  static const double dotSpacingPt = 20.0;
  static const double dotRadiusPt = 1.0;
  static const double _ruleStrokeWidthPt = 0.75;
  static const double _marginStrokeWidthPt = 1.0;

  /// Paints the paper base and [template] pattern into `(0, 0) .. pageSizePt`.
  static void paint(
    Canvas canvas,
    Size pageSizePt,
    PaperTemplate template, {
    Color paperColor = defaultPaperColor,
    Color ruleColor = defaultRuleColor,
  }) {
    if (!pageSizePt.width.isFinite ||
        !pageSizePt.height.isFinite ||
        pageSizePt.width <= 0 ||
        pageSizePt.height <= 0) {
      return;
    }

    final bounds = Offset.zero & pageSizePt;
    canvas.save();
    canvas.clipRect(bounds);

    final basePaint = Paint()
      ..color = paperColor
      ..style = PaintingStyle.fill;
    canvas.drawRect(bounds, basePaint);

    switch (template) {
      case PaperTemplate.blank:
        break;
      case PaperTemplate.ruled:
        _paintRuled(canvas, pageSizePt, ruleColor);
      case PaperTemplate.grid:
        _paintGrid(canvas, pageSizePt, ruleColor);
      case PaperTemplate.dotted:
        _paintDotted(canvas, pageSizePt, ruleColor);
    }

    canvas.restore();
  }

  static void _paintRuled(Canvas canvas, Size pageSizePt, Color ruleColor) {
    final linePaint = Paint()
      ..color = ruleColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = _ruleStrokeWidthPt
      ..isAntiAlias = true;

    final startY = pageSizePt.height >= ruledTopMarginPt + ruledSpacingPt
        ? ruledTopMarginPt
        : ruledSpacingPt;
    for (var y = startY; y < pageSizePt.height; y += ruledSpacingPt) {
      canvas.drawLine(Offset(0, y), Offset(pageSizePt.width, y), linePaint);
    }

    if (pageSizePt.width > ruledLeftMarginPt) {
      final marginPaint = Paint()
        ..color = ruleColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = _marginStrokeWidthPt
        ..isAntiAlias = true;
      canvas.drawLine(
        const Offset(ruledLeftMarginPt, 0),
        Offset(ruledLeftMarginPt, pageSizePt.height),
        marginPaint,
      );
    }
  }

  static void _paintGrid(Canvas canvas, Size pageSizePt, Color ruleColor) {
    final linePaint = Paint()
      ..color = ruleColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = _ruleStrokeWidthPt
      ..isAntiAlias = true;

    for (var x = gridSpacingPt; x < pageSizePt.width; x += gridSpacingPt) {
      canvas.drawLine(Offset(x, 0), Offset(x, pageSizePt.height), linePaint);
    }
    for (var y = gridSpacingPt; y < pageSizePt.height; y += gridSpacingPt) {
      canvas.drawLine(Offset(0, y), Offset(pageSizePt.width, y), linePaint);
    }
  }

  static void _paintDotted(Canvas canvas, Size pageSizePt, Color ruleColor) {
    final points = <Offset>[];
    for (var y = dotSpacingPt; y < pageSizePt.height; y += dotSpacingPt) {
      for (var x = dotSpacingPt; x < pageSizePt.width; x += dotSpacingPt) {
        points.add(Offset(x, y));
      }
    }
    if (points.isEmpty) return;

    final dotPaint = Paint()
      ..color = ruleColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = dotRadiusPt * 2
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawPoints(ui.PointMode.points, points, dotPaint);
  }
}

/// Renders committed page content with dedicated multiply highlighter layering.
class CommittedPageRenderer {
  const CommittedPageRenderer._();

  static const int defaultMaxRasterDimensionPx = 4096;
  static const double _opaqueHighlighterFallbackAlpha = 0.45;

  /// Computes bounded integer pixel dimensions for [sizePt] at [pixelRatio],
  /// preserving aspect ratio when capped to [maxDimensionPx].
  static ({int widthPx, int heightPx}) computeRasterDimensions(
    PageSizePt sizePt,
    double pixelRatio, {
    int maxDimensionPx = defaultMaxRasterDimensionPx,
  }) {
    final safeMax = math.max(1, maxDimensionPx);
    final rawW = sizePt.width * pixelRatio;
    final rawH = sizePt.height * pixelRatio;
    if (!rawW.isFinite || !rawH.isFinite || rawW <= 0 || rawH <= 0) {
      return (widthPx: 1, heightPx: 1);
    }
    final longest = math.max(rawW, rawH);
    if (longest > safeMax) {
      final scale = safeMax / longest;
      return (
        widthPx: math.max(1, (rawW * scale).round()),
        heightPx: math.max(1, (rawH * scale).round()),
      );
    }
    return (
      widthPx: math.max(1, rawW.ceil()),
      heightPx: math.max(1, rawH.ceil()),
    );
  }

  /// Paints [page] into [canvas] in logical PDF-point coordinates.
  ///
  /// Strict draw order:
  /// 1. [TemplatePaperRenderer.paint] or PDF background image
  /// 2. Dedicated `BlendMode.multiply` layer with highlighter strokes and shapes
  /// 3. Opaque ink strokes and opaque shapes on top
  /// 4. Embedded images (`ImageElement`)
  /// 5. Shaped text boxes (`TextElement` via [TextBoxRenderer])
  static void paintToCanvas(
    Canvas canvas,
    EditorPageState page, {
    Color paperColor = TemplatePaperRenderer.defaultPaperColor,
    Color ruleColor = TemplatePaperRenderer.defaultRuleColor,
    ui.Image? pdfBackgroundImage,
    Map<String, ui.Image> decodedImages = const <String, ui.Image>{},
    Set<String> hiddenStrokeIds = const <String>{},
    Set<String> hiddenShapeIds = const <String>{},
    Set<String> hiddenTextBoxIds = const <String>{},
    Set<String> hiddenImageIds = const <String>{},
  }) {
    final pageSize = page.sizePt.toSize;
    if (!pageSize.width.isFinite ||
        !pageSize.height.isFinite ||
        pageSize.width <= 0 ||
        pageSize.height <= 0) {
      return;
    }

    final pageBounds = Offset.zero & pageSize;
    canvas.save();
    canvas.clipRect(pageBounds);

    if (page.isPdfPage) {
      final basePaint = Paint()
        ..color = paperColor
        ..style = PaintingStyle.fill;
      canvas.drawRect(pageBounds, basePaint);
      if (pdfBackgroundImage != null &&
          pdfBackgroundImage.width > 0 &&
          pdfBackgroundImage.height > 0) {
        final srcRect = Rect.fromLTWH(
          0,
          0,
          pdfBackgroundImage.width.toDouble(),
          pdfBackgroundImage.height.toDouble(),
        );
        canvas.drawImageRect(
          pdfBackgroundImage,
          srcRect,
          pageBounds,
          Paint()
            ..filterQuality = FilterQuality.high
            ..isAntiAlias = true,
        );
      }
    } else {
      TemplatePaperRenderer.paint(
        canvas,
        pageSize,
        page.template,
        paperColor: paperColor,
        ruleColor: ruleColor,
      );
    }

    final highlighterStrokes = <Stroke>[];
    final opaqueStrokes = <Stroke>[];
    for (final stroke in page.content.strokes) {
      if (hiddenStrokeIds.contains(stroke.id)) continue;
      if (stroke.toolType == ToolType.highlighter) {
        highlighterStrokes.add(stroke);
      } else if (stroke.toolType == ToolType.pen) {
        opaqueStrokes.add(stroke);
      }
    }

    final highlighterShapes = <ShapeElement>[];
    final opaqueShapes = <ShapeElement>[];
    for (final shape in page.content.shapes) {
      if (hiddenShapeIds.contains(shape.id)) continue;
      if (shape.isHighlighter) {
        highlighterShapes.add(shape);
      } else {
        opaqueShapes.add(shape);
      }
    }

    if (highlighterStrokes.isNotEmpty || highlighterShapes.isNotEmpty) {
      canvas.saveLayer(pageBounds, Paint()..blendMode = BlendMode.multiply);
      for (final stroke in highlighterStrokes) {
        paintHighlighterStroke(canvas, stroke);
      }
      for (final shape in highlighterShapes) {
        paintShape(canvas, shape, isHighlighter: true);
      }
      canvas.restore();
    }

    for (final stroke in opaqueStrokes) {
      paintInkStroke(canvas, stroke);
    }
    for (final shape in opaqueShapes) {
      paintShape(canvas, shape, isHighlighter: false);
    }

    for (final item in page.content.images) {
      if (hiddenImageIds.contains(item.id)) continue;
      paintImageElement(
        canvas,
        item,
        image: decodedImages[item.assetId],
        placeholderBorderColor: ruleColor,
      );
    }

    for (final box in page.content.textBoxes) {
      if (hiddenTextBoxIds.contains(box.id)) continue;
      TextBoxRenderer.paint(canvas, box);
    }

    canvas.restore();
  }

  /// Rasterizes [page] at [pixelRatio] and disposes the intermediate picture.
  static Future<ui.Image> rasterize(
    EditorPageState page, {
    required double pixelRatio,
    int maxDimensionPx = defaultMaxRasterDimensionPx,
    Color paperColor = TemplatePaperRenderer.defaultPaperColor,
    Color ruleColor = TemplatePaperRenderer.defaultRuleColor,
    ui.Image? pdfBackgroundImage,
    Map<String, ui.Image> decodedImages = const <String, ui.Image>{},
    Set<String> hiddenStrokeIds = const <String>{},
    Set<String> hiddenShapeIds = const <String>{},
    Set<String> hiddenTextBoxIds = const <String>{},
    Set<String> hiddenImageIds = const <String>{},
  }) async {
    if (!pixelRatio.isFinite || pixelRatio <= 0) {
      throw ArgumentError.value(
        pixelRatio,
        'pixelRatio',
        'Must be finite and greater than zero.',
      );
    }

    final dims = computeRasterDimensions(
      page.sizePt,
      pixelRatio,
      maxDimensionPx: maxDimensionPx,
    );
    final widthPx = dims.widthPx;
    final heightPx = dims.heightPx;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    // Fill fractional ceiling pixels so scaled page edges never show a translucent seam.
    canvas.drawColor(paperColor, ui.BlendMode.src);
    final scaleX =
        (page.sizePt.width.isFinite && page.sizePt.width > 0)
            ? widthPx / page.sizePt.width
            : pixelRatio;
    final scaleY =
        (page.sizePt.height.isFinite && page.sizePt.height > 0)
            ? heightPx / page.sizePt.height
            : pixelRatio;
    canvas.scale(scaleX, scaleY);
    paintToCanvas(
      canvas,
      page,
      paperColor: paperColor,
      ruleColor: ruleColor,
      pdfBackgroundImage: pdfBackgroundImage,
      decodedImages: decodedImages,
      hiddenStrokeIds: hiddenStrokeIds,
      hiddenShapeIds: hiddenShapeIds,
      hiddenTextBoxIds: hiddenTextBoxIds,
      hiddenImageIds: hiddenImageIds,
    );

    final picture = recorder.endRecording();
    try {
      return await picture.toImage(widthPx, heightPx);
    } finally {
      picture.dispose();
    }
  }

  /// Draws a single highlighter stroke using square caps and round joins.
  ///
  /// Callers are responsible for wrapping this in a `BlendMode.multiply` layer.
  static void paintHighlighterStroke(Canvas canvas, Stroke stroke) {
    if (stroke.points.isEmpty ||
        !stroke.baseWidthPt.isFinite ||
        stroke.baseWidthPt <= 0) {
      return;
    }

    final path = StrokeGeometry.buildHighlighterPath(stroke.points);
    final paint = Paint()
      ..color = _resolveHighlighterColor(stroke.colorArgb)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke.baseWidthPt
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(path, paint);
  }

  /// Draws a single opaque ink stroke (`fountain` polygon or `ballpoint` path).
  static void paintInkStroke(Canvas canvas, Stroke stroke) {
    if (stroke.points.isEmpty ||
        !stroke.baseWidthPt.isFinite ||
        stroke.baseWidthPt <= 0) {
      return;
    }

    if (stroke.penKind == PenKind.fountain) {
      final path = StrokeGeometry.buildFountainOutlinePath(
        stroke.points,
        stroke.baseWidthPt,
      );
      final paint = Paint()
        ..color = Color(stroke.colorArgb)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      canvas.drawPath(path, paint);
      return;
    }

    final path = StrokeGeometry.buildBallpointPath(stroke.points);
    final paint = Paint()
      ..color = Color(stroke.colorArgb)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke.baseWidthPt
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(path, paint);
  }

  /// Paints a single [ImageElement] with rotation around its center, or a
  /// subtle placeholder border while [image] is loading or unavailable.
  static void paintImageElement(
    Canvas canvas,
    ImageElement item, {
    required ui.Image? image,
    Color placeholderBorderColor = TemplatePaperRenderer.defaultRuleColor,
  }) {
    if (!item.widthPt.isFinite ||
        !item.heightPt.isFinite ||
        item.widthPt <= 0 ||
        item.heightPt <= 0) {
      return;
    }

    final center = item.center;
    final dstRect = Rect.fromCenter(
      center: Offset.zero,
      width: item.widthPt,
      height: item.heightPt,
    );

    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (item.rotationRad != 0.0) {
      canvas.rotate(item.rotationRad);
    }
    if (image != null && image.width > 0 && image.height > 0) {
      final srcRect = Rect.fromLTWH(
        0,
        0,
        image.width.toDouble(),
        image.height.toDouble(),
      );
      canvas.drawImageRect(
        image,
        srcRect,
        dstRect,
        Paint()
          ..filterQuality = FilterQuality.high
          ..isAntiAlias = true,
      );
    } else {
      final fillPaint = Paint()
        ..color = placeholderBorderColor.withValues(alpha: 0.18)
        ..style = PaintingStyle.fill;
      final borderPaint = Paint()
        ..color = placeholderBorderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawRect(dstRect, fillPaint);
      canvas.drawRect(dstRect, borderPaint);
    }
    canvas.restore();
  }

  /// Paints a single parametric [ShapeElement] in page-local PDF points.
  static void paintShape(
    Canvas canvas,
    ShapeElement shape, {
    required bool isHighlighter,
  }) {
    if (!shape.strokeWidthPt.isFinite || shape.strokeWidthPt <= 0) return;

    final path = _buildShapePath(shape);
    final paint = Paint()
      ..color = isHighlighter
          ? _resolveHighlighterColor(shape.colorArgb)
          : Color(shape.colorArgb)
      ..style = PaintingStyle.stroke
      ..strokeWidth = shape.strokeWidthPt
      ..strokeCap = isHighlighter ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(path, paint);
  }

  static Path _buildShapePath(ShapeElement shape) {
    final rect = Rect.fromLTRB(
      math.min(shape.start.dx, shape.end.dx),
      math.min(shape.start.dy, shape.end.dy),
      math.max(shape.start.dx, shape.end.dx),
      math.max(shape.start.dy, shape.end.dy),
    );

    switch (shape.kind) {
      case ShapeKind.line:
        return Path()
          ..moveTo(shape.start.dx, shape.start.dy)
          ..lineTo(shape.end.dx, shape.end.dy);
      case ShapeKind.rectangle:
        return Path()..addRect(rect);
      case ShapeKind.ellipse:
        return Path()..addOval(rect);
      case ShapeKind.triangle:
        // Matches EraserEngine._shapeHitsEraser vertex contract pixel-for-pixel.
        return Path()
          ..moveTo(rect.center.dx, rect.top)
          ..lineTo(rect.right, rect.bottom)
          ..lineTo(rect.left, rect.bottom)
          ..close();
    }
  }

  static Color _resolveHighlighterColor(int colorArgb) {
    final color = Color(colorArgb);
    if ((colorArgb >>> 24) == 0xFF) {
      return color.withValues(alpha: _opaqueHighlighterFallbackAlpha);
    }
    return color;
  }
}

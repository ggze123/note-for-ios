import 'dart:math' as math;

import 'package:flutter/rendering.dart';

import '../../../core/models/page_elements.dart';
import 'template_paper_painter.dart';

/// Paints only the single in-progress stroke or snapped Hold-to-Shape preview
/// directly onto the live canvas layer.
class ActiveStrokePainter extends CustomPainter {
  const ActiveStrokePainter({
    required this.activeStroke,
    required this.scale,
    this.activeShape,
  });

  final Stroke? activeStroke;
  final ShapeElement? activeShape;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = activeStroke;
    final shape = activeShape;
    if ((stroke == null || stroke.points.isEmpty) && shape == null) return;
    if (!scale.isFinite || scale <= 0) return;
    if (size.isEmpty || !size.width.isFinite || !size.height.isFinite) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(scale, scale);

    if (shape != null) {
      if (shape.strokeWidthPt.isFinite && shape.strokeWidthPt > 0) {
        if (shape.isHighlighter) {
          final layerBounds = shape.boundingBox.inflate(
            math.max(shape.strokeWidthPt, 2.0),
          );
          if (layerBounds.isFinite && !layerBounds.isEmpty) {
            canvas.saveLayer(
              layerBounds,
              Paint()..blendMode = BlendMode.multiply,
            );
            CommittedPageRenderer.paintShape(
              canvas,
              shape,
              isHighlighter: true,
            );
            canvas.restore();
          }
        } else {
          CommittedPageRenderer.paintShape(
            canvas,
            shape,
            isHighlighter: false,
          );
        }
      }
      canvas.restore();
      return;
    }

    if (stroke != null &&
        stroke.points.isNotEmpty &&
        stroke.baseWidthPt.isFinite &&
        stroke.baseWidthPt > 0) {
      if (stroke.toolType == ToolType.highlighter) {
        final layerBounds = stroke.boundingBox.inflate(
          math.max(stroke.baseWidthPt, 2.0),
        );
        if (layerBounds.isFinite && !layerBounds.isEmpty) {
          canvas.saveLayer(
            layerBounds,
            Paint()..blendMode = BlendMode.multiply,
          );
          CommittedPageRenderer.paintHighlighterStroke(canvas, stroke);
          canvas.restore();
        }
      } else if (stroke.toolType == ToolType.pen) {
        CommittedPageRenderer.paintInkStroke(canvas, stroke);
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant ActiveStrokePainter oldDelegate) {
    return oldDelegate.activeStroke != activeStroke ||
        oldDelegate.activeShape != activeShape ||
        oldDelegate.scale != scale;
  }
}

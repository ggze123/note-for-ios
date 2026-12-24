import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../../../core/models/page_elements.dart';

/// Shared Flutter-engine text layout and painting helper for [TextElement] boxes.
///
/// Used identically by on-screen canvas rendering, 300 DPI PDF export, Lasso
/// hit-testing, and Text Box selection so Thai shaping and Emoji metrics match
/// everywhere.
class TextBoxRenderer {
  const TextBoxRenderer._();

  /// Resolves serialized alignment string to [TextAlign].
  static TextAlign resolveTextAlign(String textAlign) {
    return switch (textAlign) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.left,
    };
  }

  /// Builds and lays out a [TextPainter] for [box]. Callers must call `dispose()`.
  static TextPainter buildTextPainter(TextElement box) {
    final painter = TextPainter(
      text: TextSpan(
        text: box.text,
        style: TextStyle(
          color: Color(box.colorArgb),
          fontSize: box.fontSizePt.isFinite && box.fontSizePt > 0
              ? box.fontSizePt
              : 18.0,
          fontWeight: box.isBold ? FontWeight.w700 : FontWeight.w400,
          fontStyle: box.isItalic ? FontStyle.italic : FontStyle.normal,
          height: 1.35,
        ),
      ),
      textAlign: resolveTextAlign(box.textAlign),
      textDirection: TextDirection.ltr,
    );
    painter.layout(
      minWidth: math.max(1.0, box.widthPt.isFinite ? box.widthPt : 1.0),
      maxWidth: math.max(1.0, box.widthPt.isFinite ? box.widthPt : 1.0),
    );
    return painter;
  }

  /// Computes the tight visual rectangle of [box] in page-local PDF points.
  static Rect measureBounds(TextElement box) {
    final width = math.max(1.0, box.widthPt.isFinite ? box.widthPt : 1.0);
    final minHeight =
        (box.fontSizePt.isFinite && box.fontSizePt > 0 ? box.fontSizePt : 18.0) *
            1.4;
    if (box.text.isEmpty) {
      return Rect.fromLTWH(box.x, box.y, width, minHeight);
    }
    final painter = buildTextPainter(box);
    try {
      return Rect.fromLTWH(
        box.x,
        box.y,
        width,
        math.max(minHeight, painter.height),
      );
    } finally {
      painter.dispose();
    }
  }

  /// Paints [box] onto [canvas] at `(box.x, box.y)`.
  static void paint(Canvas canvas, TextElement box) {
    if (box.text.isEmpty) return;
    final painter = buildTextPainter(box);
    try {
      painter.paint(canvas, Offset(box.x, box.y));
    } finally {
      painter.dispose();
    }
  }
}

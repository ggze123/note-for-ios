import 'dart:math' as math;
import 'dart:ui';

import '../../../core/models/page_elements.dart';
import 'text_box_renderer.dart';

bool _setsEqual(Set<String> a, Set<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  return a.containsAll(b);
}

/// Immutable single-page lasso selection referencing elements by ID.
class LassoSelection {
  LassoSelection({
    required this.pageId,
    required Set<String> strokeIds,
    required Set<String> shapeIds,
    required Set<String> textBoxIds,
    required Set<String> imageIds,
    required this.boundsPt,
  })  : strokeIds = Set<String>.unmodifiable(strokeIds),
        shapeIds = Set<String>.unmodifiable(shapeIds),
        textBoxIds = Set<String>.unmodifiable(textBoxIds),
        imageIds = Set<String>.unmodifiable(imageIds);

  final String pageId;
  final Set<String> strokeIds;
  final Set<String> shapeIds;
  final Set<String> textBoxIds;
  final Set<String> imageIds;
  final Rect boundsPt;

  bool get isEmpty =>
      strokeIds.isEmpty &&
      shapeIds.isEmpty &&
      textBoxIds.isEmpty &&
      imageIds.isEmpty;

  bool get isNotEmpty => !isEmpty;

  bool get hasRecolorableElements =>
      strokeIds.isNotEmpty || shapeIds.isNotEmpty || textBoxIds.isNotEmpty;

  int get totalCount =>
      strokeIds.length + shapeIds.length + textBoxIds.length + imageIds.length;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LassoSelection &&
          pageId == other.pageId &&
          boundsPt == other.boundsPt &&
          _setsEqual(strokeIds, other.strokeIds) &&
          _setsEqual(shapeIds, other.shapeIds) &&
          _setsEqual(textBoxIds, other.textBoxIds) &&
          _setsEqual(imageIds, other.imageIds);

  @override
  int get hashCode => Object.hash(
        pageId,
        boundsPt,
        Object.hashAllUnordered(strokeIds),
        Object.hashAllUnordered(shapeIds),
        Object.hashAllUnordered(textBoxIds),
        Object.hashAllUnordered(imageIds),
      );
}

/// Pure-Dart single-page Lasso hit-testing and bulk transformation engine.
class LassoEngine {
  const LassoEngine();

  static const double minScaleFactor = 0.2;
  static const double maxScaleFactor = 5.0;
  static const int _highlighterAlphaByte = 0x73;

  /// Selects all elements on [pageId] inside the freehand [polygonPt] using
  /// bounding-box pre-filtering followed by ray-casting point-in-polygon tests.
  LassoSelection? select({
    required String pageId,
    required PageContent content,
    required List<Offset> polygonPt,
  }) {
    if (polygonPt.length < 3) return null;

    final lassoBounds = _polygonBounds(polygonPt);
    final strokeIds = <String>{};
    final shapeIds = <String>{};
    final textBoxIds = <String>{};
    final imageIds = <String>{};

    for (final stroke in content.strokes) {
      if (stroke.points.isEmpty) continue;
      final bounds = stroke.boundingBox;
      if (!bounds.overlaps(lassoBounds)) continue;
      if (_pointInPolygon(bounds.center, polygonPt) ||
          stroke.points.any((pt) => _pointInPolygon(pt.offset, polygonPt))) {
        strokeIds.add(stroke.id);
      }
    }

    for (final shape in content.shapes) {
      final bounds = shape.boundingBox;
      if (!bounds.overlaps(lassoBounds)) continue;
      final samples = _shapeSamplePoints(shape);
      if (samples.any((pt) => _pointInPolygon(pt, polygonPt))) {
        shapeIds.add(shape.id);
      }
    }

    for (final box in content.textBoxes) {
      final bounds = TextBoxRenderer.measureBounds(box);
      if (!bounds.overlaps(lassoBounds)) continue;
      final samples = <Offset>[
        bounds.center,
        bounds.topLeft,
        bounds.topRight,
        bounds.bottomRight,
        bounds.bottomLeft,
      ];
      if (samples.any((pt) => _pointInPolygon(pt, polygonPt))) {
        textBoxIds.add(box.id);
      }
    }

    for (final image in content.images) {
      final bounds = image.boundingBox;
      if (!bounds.overlaps(lassoBounds)) continue;
      final samples = <Offset>[image.center, ...image.rotatedCorners];
      if (samples.any((pt) => _pointInPolygon(pt, polygonPt))) {
        imageIds.add(image.id);
      }
    }

    if (strokeIds.isEmpty &&
        shapeIds.isEmpty &&
        textBoxIds.isEmpty &&
        imageIds.isEmpty) {
      return null;
    }

    final provisional = LassoSelection(
      pageId: pageId,
      strokeIds: strokeIds,
      shapeIds: shapeIds,
      textBoxIds: textBoxIds,
      imageIds: imageIds,
      boundsPt: Rect.zero,
    );
    return LassoSelection(
      pageId: pageId,
      strokeIds: strokeIds,
      shapeIds: shapeIds,
      textBoxIds: textBoxIds,
      imageIds: imageIds,
      boundsPt: computeBounds(content, provisional),
    );
  }

  /// Computes the tight union bounding box of all elements referenced by [selection].
  Rect computeBounds(PageContent content, LassoSelection selection) {
    Rect? union;
    void include(Rect rect) {
      union = union == null ? rect : union!.expandToInclude(rect);
    }

    for (final stroke in content.strokes) {
      if (selection.strokeIds.contains(stroke.id) && stroke.points.isNotEmpty) {
        include(stroke.boundingBox);
      }
    }
    for (final shape in content.shapes) {
      if (selection.shapeIds.contains(shape.id)) {
        include(shape.boundingBox);
      }
    }
    for (final box in content.textBoxes) {
      if (selection.textBoxIds.contains(box.id)) {
        include(TextBoxRenderer.measureBounds(box));
      }
    }
    for (final image in content.images) {
      if (selection.imageIds.contains(image.id)) {
        include(image.boundingBox);
      }
    }
    return union ?? Rect.zero;
  }

  /// Translates every selected element in [content] by [deltaPt].
  (PageContent, LassoSelection) translate(
    PageContent content,
    LassoSelection selection,
    Offset deltaPt,
  ) {
    if (selection.isEmpty ||
        !deltaPt.dx.isFinite ||
        !deltaPt.dy.isFinite ||
        deltaPt == Offset.zero) {
      return (content, selection);
    }

    final strokes = content.strokes.map((stroke) {
      if (!selection.strokeIds.contains(stroke.id)) return stroke;
      return stroke.copyWith(
        points: stroke.points
            .map(
              (pt) => StrokePoint(
                x: pt.x + deltaPt.dx,
                y: pt.y + deltaPt.dy,
                pressure: pt.pressure,
                tilt: pt.tilt,
                orientation: pt.orientation,
                timestampMs: pt.timestampMs,
              ),
            )
            .toList(growable: false),
      );
    }).toList(growable: false);

    final shapes = content.shapes.map((shape) {
      if (!selection.shapeIds.contains(shape.id)) return shape;
      return shape.copyWith(
        start: shape.start + deltaPt,
        end: shape.end + deltaPt,
      );
    }).toList(growable: false);

    final textBoxes = content.textBoxes.map((box) {
      if (!selection.textBoxIds.contains(box.id)) return box;
      return box.copyWith(x: box.x + deltaPt.dx, y: box.y + deltaPt.dy);
    }).toList(growable: false);

    final images = content.images.map((image) {
      if (!selection.imageIds.contains(image.id)) return image;
      return image.copyWith(x: image.x + deltaPt.dx, y: image.y + deltaPt.dy);
    }).toList(growable: false);

    final updated = content.copyWith(
      strokes: strokes,
      shapes: shapes,
      textBoxes: textBoxes,
      images: images,
    );
    return (
      updated,
      LassoSelection(
        pageId: selection.pageId,
        strokeIds: selection.strokeIds,
        shapeIds: selection.shapeIds,
        textBoxIds: selection.textBoxIds,
        imageIds: selection.imageIds,
        boundsPt: computeBounds(updated, selection),
      ),
    );
  }

  /// Uniformly scales every selected element around [anchorPt] by [scaleFactor].
  (PageContent, LassoSelection) scale(
    PageContent content,
    LassoSelection selection, {
    required Offset anchorPt,
    required double scaleFactor,
  }) {
    if (selection.isEmpty ||
        !scaleFactor.isFinite ||
        !anchorPt.dx.isFinite ||
        !anchorPt.dy.isFinite) {
      return (content, selection);
    }
    final factor = scaleFactor.clamp(minScaleFactor, maxScaleFactor);
    if ((factor - 1.0).abs() < 1e-4) {
      return (content, selection);
    }

    Offset scalePoint(Offset p) => Offset(
          anchorPt.dx + (p.dx - anchorPt.dx) * factor,
          anchorPt.dy + (p.dy - anchorPt.dy) * factor,
        );

    final strokes = content.strokes.map((stroke) {
      if (!selection.strokeIds.contains(stroke.id)) return stroke;
      return stroke.copyWith(
        baseWidthPt: (stroke.baseWidthPt * factor).clamp(0.5, 48.0),
        points: stroke.points.map((pt) {
          final next = scalePoint(pt.offset);
          return StrokePoint(
            x: next.dx,
            y: next.dy,
            pressure: pt.pressure,
            tilt: pt.tilt,
            orientation: pt.orientation,
            timestampMs: pt.timestampMs,
          );
        }).toList(growable: false),
      );
    }).toList(growable: false);

    final shapes = content.shapes.map((shape) {
      if (!selection.shapeIds.contains(shape.id)) return shape;
      return shape.copyWith(
        strokeWidthPt: (shape.strokeWidthPt * factor).clamp(0.5, 48.0),
        start: scalePoint(shape.start),
        end: scalePoint(shape.end),
      );
    }).toList(growable: false);

    final textBoxes = content.textBoxes.map((box) {
      if (!selection.textBoxIds.contains(box.id)) return box;
      final nextOrigin = scalePoint(Offset(box.x, box.y));
      return box.copyWith(
        x: nextOrigin.dx,
        y: nextOrigin.dy,
        widthPt: math.max(48.0, box.widthPt * factor),
        fontSizePt: (box.fontSizePt * factor).clamp(8.0, 96.0),
      );
    }).toList(growable: false);

    final images = content.images.map((image) {
      if (!selection.imageIds.contains(image.id)) return image;
      final nextCenter = scalePoint(image.center);
      final aspect = image.heightPt > 0 ? image.widthPt / image.heightPt : 1.0;
      var nextW = image.widthPt * factor;
      var nextH = image.heightPt * factor;
      if (nextW < 24.0 || nextH < 24.0) {
        if (aspect >= 1.0) {
          nextH = 24.0;
          nextW = nextH * aspect;
        } else {
          nextW = 24.0;
          nextH = nextW / aspect;
        }
      }
      return image.copyWith(
        x: nextCenter.dx - nextW * 0.5,
        y: nextCenter.dy - nextH * 0.5,
        widthPt: nextW,
        heightPt: nextH,
      );
    }).toList(growable: false);

    final updated = content.copyWith(
      strokes: strokes,
      shapes: shapes,
      textBoxes: textBoxes,
      images: images,
    );
    return (
      updated,
      LassoSelection(
        pageId: selection.pageId,
        strokeIds: selection.strokeIds,
        shapeIds: selection.shapeIds,
        textBoxIds: selection.textBoxIds,
        imageIds: selection.imageIds,
        boundsPt: computeBounds(updated, selection),
      ),
    );
  }

  /// Recolors selected strokes, shapes, and text boxes. Images are untouched.
  ///
  /// Preserves semi-transparent highlighter alpha (`0x73`) when given an opaque color.
  PageContent recolor(
    PageContent content,
    LassoSelection selection,
    int colorArgb,
  ) {
    if (!selection.hasRecolorableElements) return content;

    final rgbMask = colorArgb & 0x00FFFFFF;
    final isInputOpaque = (colorArgb >>> 24) == 0xFF;
    final highlighterColor =
        isInputOpaque ? ((_highlighterAlphaByte << 24) | rgbMask) : colorArgb;
    final opaqueColor = (0xFF << 24) | rgbMask;

    final strokes = content.strokes.map((stroke) {
      if (!selection.strokeIds.contains(stroke.id)) return stroke;
      final nextColor = stroke.toolType == ToolType.highlighter
          ? highlighterColor
          : opaqueColor;
      return stroke.copyWith(colorArgb: nextColor);
    }).toList(growable: false);

    final shapes = content.shapes.map((shape) {
      if (!selection.shapeIds.contains(shape.id)) return shape;
      final nextColor = shape.isHighlighter ? highlighterColor : opaqueColor;
      return shape.copyWith(colorArgb: nextColor);
    }).toList(growable: false);

    final textBoxes = content.textBoxes.map((box) {
      if (!selection.textBoxIds.contains(box.id)) return box;
      return box.copyWith(colorArgb: opaqueColor);
    }).toList(growable: false);

    return content.copyWith(
      strokes: strokes,
      shapes: shapes,
      textBoxes: textBoxes,
    );
  }

  /// Duplicates all selected elements with fresh IDs shifted by [offsetPt] and
  /// returns updated [PageContent] plus a selection targeting the copies.
  (PageContent, LassoSelection) duplicate(
    PageContent content,
    LassoSelection selection, {
    required String Function() nextId,
    Offset offsetPt = const Offset(16, 16),
    Size? pageSizePt,
  }) {
    if (selection.isEmpty) return (content, selection);

    var effectiveOffset = offsetPt;
    if (pageSizePt != null && !selection.boundsPt.isEmpty) {
      final b = selection.boundsPt;
      if (b.right + effectiveOffset.dx > pageSizePt.width &&
          b.left - offsetPt.dx >= 0) {
        effectiveOffset = Offset(-offsetPt.dx.abs(), effectiveOffset.dy);
      }
      if (b.bottom + effectiveOffset.dy > pageSizePt.height &&
          b.top - offsetPt.dy >= 0) {
        effectiveOffset = Offset(effectiveOffset.dx, -offsetPt.dy.abs());
      }
    }

    final newStrokes = <Stroke>[...content.strokes];
    final newStrokeIds = <String>{};
    for (final stroke in content.strokes) {
      if (!selection.strokeIds.contains(stroke.id)) continue;
      final id = nextId();
      newStrokeIds.add(id);
      newStrokes.add(
        stroke.copyWith(
          id: id,
          points: stroke.points
              .map(
                (pt) => StrokePoint(
                  x: pt.x + effectiveOffset.dx,
                  y: pt.y + effectiveOffset.dy,
                  pressure: pt.pressure,
                  tilt: pt.tilt,
                  orientation: pt.orientation,
                  timestampMs: pt.timestampMs,
                ),
              )
              .toList(growable: false),
        ),
      );
    }

    final newShapes = <ShapeElement>[...content.shapes];
    final newShapeIds = <String>{};
    for (final shape in content.shapes) {
      if (!selection.shapeIds.contains(shape.id)) continue;
      final id = nextId();
      newShapeIds.add(id);
      newShapes.add(
        shape.copyWith(
          id: id,
          start: shape.start + effectiveOffset,
          end: shape.end + effectiveOffset,
        ),
      );
    }

    final newTextBoxes = <TextElement>[...content.textBoxes];
    final newTextBoxIds = <String>{};
    for (final box in content.textBoxes) {
      if (!selection.textBoxIds.contains(box.id)) continue;
      final id = nextId();
      newTextBoxIds.add(id);
      newTextBoxes.add(
        box.copyWith(
          id: id,
          x: box.x + effectiveOffset.dx,
          y: box.y + effectiveOffset.dy,
        ),
      );
    }

    final newImages = <ImageElement>[...content.images];
    final newImageIds = <String>{};
    for (final image in content.images) {
      if (!selection.imageIds.contains(image.id)) continue;
      final id = nextId();
      newImageIds.add(id);
      newImages.add(
        image.copyWith(
          id: id,
          x: image.x + effectiveOffset.dx,
          y: image.y + effectiveOffset.dy,
        ),
      );
    }

    final updated = content.copyWith(
      strokes: newStrokes,
      shapes: newShapes,
      textBoxes: newTextBoxes,
      images: newImages,
    );
    final nextSelection = LassoSelection(
      pageId: selection.pageId,
      strokeIds: newStrokeIds,
      shapeIds: newShapeIds,
      textBoxIds: newTextBoxIds,
      imageIds: newImageIds,
      boundsPt: Rect.zero,
    );
    return (
      updated,
      LassoSelection(
        pageId: selection.pageId,
        strokeIds: newStrokeIds,
        shapeIds: newShapeIds,
        textBoxIds: newTextBoxIds,
        imageIds: newImageIds,
        boundsPt: computeBounds(updated, nextSelection),
      ),
    );
  }

  /// Removes every selected element from [content].
  PageContent delete(PageContent content, LassoSelection selection) {
    if (selection.isEmpty) return content;
    return content.copyWith(
      strokes: content.strokes
          .where((stroke) => !selection.strokeIds.contains(stroke.id))
          .toList(growable: false),
      shapes: content.shapes
          .where((shape) => !selection.shapeIds.contains(shape.id))
          .toList(growable: false),
      textBoxes: content.textBoxes
          .where((box) => !selection.textBoxIds.contains(box.id))
          .toList(growable: false),
      images: content.images
          .where((image) => !selection.imageIds.contains(image.id))
          .toList(growable: false),
    );
  }

  List<Offset> _shapeSamplePoints(ShapeElement shape) {
    final rect = Rect.fromLTRB(
      math.min(shape.start.dx, shape.end.dx),
      math.min(shape.start.dy, shape.end.dy),
      math.max(shape.start.dx, shape.end.dx),
      math.max(shape.start.dy, shape.end.dy),
    );
    return switch (shape.kind) {
      ShapeKind.line => <Offset>[
          shape.start,
          shape.end,
          Offset.lerp(shape.start, shape.end, 0.5)!,
        ],
      ShapeKind.rectangle => <Offset>[
          rect.center,
          rect.topLeft,
          rect.topRight,
          rect.bottomRight,
          rect.bottomLeft,
        ],
      ShapeKind.triangle => <Offset>[
          rect.center,
          Offset(rect.center.dx, rect.top),
          rect.bottomRight,
          rect.bottomLeft,
        ],
      ShapeKind.ellipse => <Offset>[
          rect.center,
          Offset(rect.center.dx, rect.top),
          Offset(rect.right, rect.center.dy),
          Offset(rect.center.dx, rect.bottom),
          Offset(rect.left, rect.center.dy),
        ],
    };
  }

  Rect _polygonBounds(List<Offset> polygon) {
    var minX = polygon.first.dx;
    var minY = polygon.first.dy;
    var maxX = minX;
    var maxY = minY;
    for (var i = 1; i < polygon.length; i++) {
      final p = polygon[i];
      if (p.dx < minX) minX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy > maxY) maxY = p.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  bool _pointInPolygon(Offset point, List<Offset> polygon) {
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final xi = polygon[i].dx;
      final yi = polygon[i].dy;
      final xj = polygon[j].dx;
      final yj = polygon[j].dy;
      final intersects = ((yi > point.dy) != (yj > point.dy)) &&
          (point.dx < (xj - xi) * (point.dy - yi) / (yj - yi) + xi);
      if (intersects) {
        inside = !inside;
      }
    }
    return inside;
  }
}

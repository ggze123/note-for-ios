import 'dart:math' as math;
import 'dart:ui';

import '../../../core/models/page_elements.dart';

/// Immutable output produced by [EraserEngine.erase].
class EraserResult {
  const EraserResult({
    required this.updatedContent,
    required this.didChange,
  });

  final PageContent updatedContent;
  final bool didChange;
}

/// Vector eraser supporting whole-stroke removal and exact polyline splitting.
class EraserEngine {
  const EraserEngine();

  static const double _paramEpsilon = 1e-12;
  static const double _mergeParamEpsilon = 1e-9;
  static const double _boundsEpsilon = 1e-9;
  static const double _lengthEpsilon = 1e-9;
  static const double _degenerateSq = 1e-18;
  static const double _minSegmentLength = 1e-4;
  static const int _minEllipseSegments = 64;
  static const int _maxEllipseSegments = 256;

  /// Applies the eraser polyline in PDF points to [content] without mutating
  /// input collections or elements.
  ///
  /// Both [EraserMode.stroke] and [EraserMode.partial] remove intersected
  /// [ShapeElement]s whole. In [EraserMode.partial], intersected [Stroke]s are
  /// analytically split against the swept eraser capsules and surviving runs
  /// with at least 2 points receive fresh IDs from [nextId].
  EraserResult erase({
    required PageContent content,
    required List<Offset> eraserPathPt,
    required double eraserRadiusPt,
    required EraserMode mode,
    required String Function() nextId,
  }) {
    if (eraserPathPt.isEmpty || eraserRadiusPt < 0 || !eraserRadiusPt.isFinite) {
      return EraserResult(updatedContent: content, didChange: false);
    }

    final eraserSegments = _buildEraserSegments(eraserPathPt, eraserRadiusPt);
    final eraserBounds = _computeEraserBounds(eraserPathPt, eraserRadiusPt);

    var didChange = false;
    final updatedStrokes = <Stroke>[];

    for (final stroke in content.strokes) {
      if (stroke.points.isEmpty ||
          !_boundsMayOverlap(stroke.boundingBox, eraserBounds)) {
        updatedStrokes.add(stroke);
        continue;
      }

      final halfStroke = math.max(0.0, stroke.baseWidthPt) * 0.5;
      final threshold = eraserRadiusPt + halfStroke;

      if (mode == EraserMode.stroke) {
        if (_strokeHitsEraser(
          stroke: stroke,
          eraserSegments: eraserSegments,
          eraserBounds: eraserBounds,
          halfStroke: halfStroke,
          threshold: threshold,
        )) {
          didChange = true;
        } else {
          updatedStrokes.add(stroke);
        }
      } else {
        final splitResult = _splitStroke(
          stroke: stroke,
          eraserSegments: eraserSegments,
          eraserBounds: eraserBounds,
          halfStroke: halfStroke,
          threshold: threshold,
          nextId: nextId,
        );
        if (splitResult.didModify) {
          didChange = true;
        }
        updatedStrokes.addAll(splitResult.strokes);
      }
    }

    final updatedShapes = <ShapeElement>[];
    for (final shape in content.shapes) {
      if (!_boundsMayOverlap(shape.boundingBox, eraserBounds)) {
        updatedShapes.add(shape);
        continue;
      }

      final halfStroke = math.max(0.0, shape.strokeWidthPt) * 0.5;
      final threshold = eraserRadiusPt + halfStroke;
      if (_shapeHitsEraser(
        shape: shape,
        eraserSegments: eraserSegments,
        eraserBounds: eraserBounds,
        halfStroke: halfStroke,
        threshold: threshold,
      )) {
        didChange = true;
      } else {
        updatedShapes.add(shape);
      }
    }

    if (!didChange) {
      return EraserResult(updatedContent: content, didChange: false);
    }

    return EraserResult(
      updatedContent: content.copyWith(
        strokes: updatedStrokes,
        shapes: updatedShapes,
      ),
      didChange: true,
    );
  }

  List<_EraserSegment> _buildEraserSegments(
    List<Offset> path,
    double radius,
  ) {
    if (path.length == 1) {
      final p = path.first;
      return <_EraserSegment>[
        _EraserSegment(
          start: p,
          end: p,
          length: 0.0,
          bounds: Rect.fromLTRB(
            p.dx - radius,
            p.dy - radius,
            p.dx + radius,
            p.dy + radius,
          ),
        ),
      ];
    }

    final segments = <_EraserSegment>[];
    for (var i = 0; i < path.length - 1; i++) {
      final a = path[i];
      final b = path[i + 1];
      final dx = b.dx - a.dx;
      final dy = b.dy - a.dy;
      final length = math.sqrt(dx * dx + dy * dy);
      segments.add(
        _EraserSegment(
          start: a,
          end: b,
          length: length,
          bounds: Rect.fromLTRB(
            math.min(a.dx, b.dx) - radius,
            math.min(a.dy, b.dy) - radius,
            math.max(a.dx, b.dx) + radius,
            math.max(a.dy, b.dy) + radius,
          ),
        ),
      );
    }
    return segments;
  }

  Rect _computeEraserBounds(List<Offset> path, double radius) {
    var minX = path.first.dx;
    var minY = path.first.dy;
    var maxX = minX;
    var maxY = minY;
    for (var i = 1; i < path.length; i++) {
      final p = path[i];
      if (p.dx < minX) minX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy > maxY) maxY = p.dy;
    }
    return Rect.fromLTRB(
      minX - radius,
      minY - radius,
      maxX + radius,
      maxY + radius,
    );
  }

  bool _strokeHitsEraser({
    required Stroke stroke,
    required List<_EraserSegment> eraserSegments,
    required Rect eraserBounds,
    required double halfStroke,
    required double threshold,
  }) {
    final thresholdSq = threshold * threshold;
    if (stroke.points.length == 1) {
      return _pointHitsEraser(
        point: stroke.points.first.offset,
        eraserSegments: eraserSegments,
        thresholdSq: thresholdSq,
      );
    }

    for (var i = 0; i < stroke.points.length - 1; i++) {
      final a = stroke.points[i].offset;
      final b = stroke.points[i + 1].offset;
      if (_segmentHitsEraser(
        a: a,
        b: b,
        eraserSegments: eraserSegments,
        eraserBounds: eraserBounds,
        halfStroke: halfStroke,
        thresholdSq: thresholdSq,
      )) {
        return true;
      }
    }
    return false;
  }

  _SplitStrokeResult _splitStroke({
    required Stroke stroke,
    required List<_EraserSegment> eraserSegments,
    required Rect eraserBounds,
    required double halfStroke,
    required double threshold,
    required String Function() nextId,
  }) {
    if (stroke.points.length == 1) {
      final hit = _pointHitsEraser(
        point: stroke.points.first.offset,
        eraserSegments: eraserSegments,
        thresholdSq: threshold * threshold,
      );
      return hit
          ? const _SplitStrokeResult(strokes: <Stroke>[], didModify: true)
          : _SplitStrokeResult(strokes: <Stroke>[stroke], didModify: false);
    }

    final completedRuns = <List<StrokePoint>>[];
    List<StrokePoint>? currentRun;
    var modified = false;

    for (var i = 0; i < stroke.points.length - 1; i++) {
      final p0 = stroke.points[i];
      final p1 = stroke.points[i + 1];
      final cuts = _segmentCutIntervals(
        a: p0.offset,
        b: p1.offset,
        eraserSegments: eraserSegments,
        eraserBounds: eraserBounds,
        halfStroke: halfStroke,
        threshold: threshold,
      );

      if (cuts.isEmpty) {
        if (currentRun == null) {
          currentRun = <StrokePoint>[p0, p1];
        } else {
          currentRun.add(p1);
        }
        continue;
      }

      modified = true;
      final startErased = cuts.first.start <= _paramEpsilon;
      final endErased = cuts.last.end >= 1.0 - _paramEpsilon;
      var cursor = 0.0;

      if (startErased) {
        _flushRun(completedRuns, currentRun);
        currentRun = null;
        cursor = cuts.first.end;
      }

      final firstCutIndex = startErased ? 1 : 0;
      for (var c = firstCutIndex; c < cuts.length; c++) {
        final cut = cuts[c];
        final endPt = _lerpStrokePoint(p0, p1, cut.start);
        if (currentRun == null) {
          final startPt = _lerpStrokePoint(p0, p1, cursor);
          currentRun = <StrokePoint>[startPt];
          if (_distance(startPt.offset, endPt.offset) > _minSegmentLength) {
            currentRun.add(endPt);
          }
        } else if (_distance(currentRun.last.offset, endPt.offset) >
            _minSegmentLength) {
          currentRun.add(endPt);
        }
        _flushRun(completedRuns, currentRun);
        currentRun = null;
        cursor = cut.end;
      }

      if (!endErased) {
        final startPt = _lerpStrokePoint(p0, p1, cursor);
        if (currentRun == null) {
          currentRun = <StrokePoint>[startPt];
        } else if (_distance(currentRun.last.offset, startPt.offset) >
            _minSegmentLength) {
          currentRun.add(startPt);
        }
        if (_distance(currentRun.last.offset, p1.offset) > _minSegmentLength) {
          currentRun.add(p1);
        }
      }
    }

    _flushRun(completedRuns, currentRun);

    if (!modified) {
      return _SplitStrokeResult(strokes: <Stroke>[stroke], didModify: false);
    }

    final splitStrokes = <Stroke>[
      for (final run in completedRuns)
        stroke.copyWith(id: nextId(), points: run),
    ];
    return _SplitStrokeResult(strokes: splitStrokes, didModify: true);
  }

  void _flushRun(
    List<List<StrokePoint>> completedRuns,
    List<StrokePoint>? run,
  ) {
    if (run != null && run.length >= 2) {
      completedRuns.add(run);
    }
  }

  List<_Interval> _segmentCutIntervals({
    required Offset a,
    required Offset b,
    required List<_EraserSegment> eraserSegments,
    required Rect eraserBounds,
    required double halfStroke,
    required double threshold,
  }) {
    final segBounds = _segmentBounds(a, b, halfStroke);
    if (!_boundsMayOverlap(segBounds, eraserBounds)) {
      return const <_Interval>[];
    }

    final rawIntervals = <_Interval>[];
    for (final eraserSeg in eraserSegments) {
      if (!_boundsMayOverlap(segBounds, eraserSeg.bounds)) {
        continue;
      }
      final interval = _segmentCapsuleInterval(
        a: a,
        b: b,
        c: eraserSeg.start,
        d: eraserSeg.end,
        capsuleLength: eraserSeg.length,
        radius: threshold,
      );
      if (interval != null) {
        rawIntervals.add(interval);
      }
    }

    if (rawIntervals.isEmpty) {
      return const <_Interval>[];
    }

    rawIntervals.sort((x, y) => x.start.compareTo(y.start));
    final merged = <_Interval>[];
    var current = rawIntervals.first;
    for (var i = 1; i < rawIntervals.length; i++) {
      final next = rawIntervals[i];
      if (next.start <= current.end + _mergeParamEpsilon) {
        current = _Interval(
          current.start,
          math.max(current.end, next.end),
        );
      } else {
        if (!_isBoundaryGraze(current)) {
          merged.add(current);
        }
        current = next;
      }
    }
    if (!_isBoundaryGraze(current)) {
      merged.add(current);
    }
    return merged;
  }

  bool _isBoundaryGraze(_Interval interval) {
    final touchesStart =
        interval.start <= _paramEpsilon && interval.end <= _paramEpsilon;
    final touchesEnd = interval.end >= 1.0 - _paramEpsilon &&
        interval.start >= 1.0 - _paramEpsilon;
    return touchesStart || touchesEnd;
  }

  _Interval? _segmentCapsuleInterval({
    required Offset a,
    required Offset b,
    required Offset c,
    required Offset d,
    required double capsuleLength,
    required double radius,
  }) {
    final v = Offset(b.dx - a.dx, b.dy - a.dy);
    var minStart = double.infinity;
    var maxEnd = double.negativeInfinity;

    void include(_Interval? interval) {
      if (interval == null) return;
      if (interval.start < minStart) minStart = interval.start;
      if (interval.end > maxEnd) maxEnd = interval.end;
    }

    include(_segmentDiskInterval(a, v, c, radius));
    if (capsuleLength > _lengthEpsilon) {
      include(_segmentDiskInterval(a, v, d, radius));
      include(_segmentRectInterval(a, v, c, d, capsuleLength, radius));
    }

    if (minStart > maxEnd) return null;
    return _Interval(minStart, maxEnd);
  }

  _Interval? _segmentDiskInterval(
    Offset a,
    Offset v,
    Offset center,
    double radius,
  ) {
    final mx = a.dx - center.dx;
    final my = a.dy - center.dy;
    final qa = v.dx * v.dx + v.dy * v.dy;
    final qc = mx * mx + my * my - radius * radius;

    if (qa <= _degenerateSq) {
      return qc <= 0.0 ? const _Interval(0.0, 1.0) : null;
    }

    final hb = mx * v.dx + my * v.dy;
    final disc = hb * hb - qa * qc;
    if (disc < 0.0) return null;

    final sqrtDisc = math.sqrt(disc);
    final t0 = (-hb - sqrtDisc) / qa;
    final t1 = (-hb + sqrtDisc) / qa;
    final start = math.max(0.0, t0);
    final end = math.min(1.0, t1);
    if (start > end) return null;
    return _Interval(start, end);
  }

  _Interval? _segmentRectInterval(
    Offset a,
    Offset v,
    Offset c,
    Offset d,
    double length,
    double radius,
  ) {
    final ux = (d.dx - c.dx) / length;
    final uy = (d.dy - c.dy) / length;
    final nx = -uy;
    final ny = ux;

    final mx = a.dx - c.dx;
    final my = a.dy - c.dy;

    final s0 = mx * ux + my * uy;
    final sv = v.dx * ux + v.dy * uy;
    final w0 = mx * nx + my * ny;
    final wv = v.dx * nx + v.dy * ny;

    var tMin = 0.0;
    var tMax = 1.0;

    bool clip(double p0, double pv, double low, double high) {
      if (pv.abs() <= _degenerateSq) {
        return p0 >= low && p0 <= high;
      }
      var c0 = (low - p0) / pv;
      var c1 = (high - p0) / pv;
      if (c0 > c1) {
        final tmp = c0;
        c0 = c1;
        c1 = tmp;
      }
      if (c0 > tMin) tMin = c0;
      if (c1 < tMax) tMax = c1;
      return tMin <= tMax;
    }

    if (!clip(s0, sv, 0.0, length)) return null;
    if (!clip(w0, wv, -radius, radius)) return null;
    return _Interval(tMin, tMax);
  }

  bool _shapeHitsEraser({
    required ShapeElement shape,
    required List<_EraserSegment> eraserSegments,
    required Rect eraserBounds,
    required double halfStroke,
    required double threshold,
  }) {
    final thresholdSq = threshold * threshold;
    final rect = Rect.fromLTRB(
      math.min(shape.start.dx, shape.end.dx),
      math.min(shape.start.dy, shape.end.dy),
      math.max(shape.start.dx, shape.end.dx),
      math.max(shape.start.dy, shape.end.dy),
    );

    switch (shape.kind) {
      case ShapeKind.line:
        return _segmentHitsEraser(
          a: shape.start,
          b: shape.end,
          eraserSegments: eraserSegments,
          eraserBounds: eraserBounds,
          halfStroke: halfStroke,
          thresholdSq: thresholdSq,
        );
      case ShapeKind.rectangle:
        final tl = rect.topLeft;
        final tr = rect.topRight;
        final br = rect.bottomRight;
        final bl = rect.bottomLeft;
        return _anyEdgeHitsEraser(
          vertices: <Offset>[tl, tr, br, bl],
          eraserSegments: eraserSegments,
          eraserBounds: eraserBounds,
          halfStroke: halfStroke,
          thresholdSq: thresholdSq,
        );
      case ShapeKind.triangle:
        final apex = Offset(rect.center.dx, rect.top);
        final br = rect.bottomRight;
        final bl = rect.bottomLeft;
        return _anyEdgeHitsEraser(
          vertices: <Offset>[apex, br, bl],
          eraserSegments: eraserSegments,
          eraserBounds: eraserBounds,
          halfStroke: halfStroke,
          thresholdSq: thresholdSq,
        );
      case ShapeKind.ellipse:
        final rx = rect.width * 0.5;
        final ry = rect.height * 0.5;
        if (rx <= _lengthEpsilon && ry <= _lengthEpsilon) {
          return _pointHitsEraser(
            point: rect.center,
            eraserSegments: eraserSegments,
            thresholdSq: thresholdSq,
          );
        }
        if (rx <= _lengthEpsilon || ry <= _lengthEpsilon) {
          return _segmentHitsEraser(
            a: rect.topLeft,
            b: rect.bottomRight,
            eraserSegments: eraserSegments,
            eraserBounds: eraserBounds,
            halfStroke: halfStroke,
            thresholdSq: thresholdSq,
          );
        }
        final center = rect.center;
        final segmentCount =
            (2.0 * math.pi * math.max(rx, ry) / 8.0)
                .ceil()
                .clamp(_minEllipseSegments, _maxEllipseSegments);
        final step = (2.0 * math.pi) / segmentCount;
        var prev = Offset(center.dx + rx, center.dy);
        for (var i = 1; i <= segmentCount; i++) {
          final angle = i == segmentCount ? 0.0 : step * i;
          final next = Offset(
            center.dx + rx * math.cos(angle),
            center.dy + ry * math.sin(angle),
          );
          if (_segmentHitsEraser(
            a: prev,
            b: next,
            eraserSegments: eraserSegments,
            eraserBounds: eraserBounds,
            halfStroke: halfStroke,
            thresholdSq: thresholdSq,
          )) {
            return true;
          }
          prev = next;
        }
        return false;
    }
  }

  bool _anyEdgeHitsEraser({
    required List<Offset> vertices,
    required List<_EraserSegment> eraserSegments,
    required Rect eraserBounds,
    required double halfStroke,
    required double thresholdSq,
  }) {
    for (var i = 0; i < vertices.length; i++) {
      final a = vertices[i];
      final b = vertices[(i + 1) % vertices.length];
      if (_segmentHitsEraser(
        a: a,
        b: b,
        eraserSegments: eraserSegments,
        eraserBounds: eraserBounds,
        halfStroke: halfStroke,
        thresholdSq: thresholdSq,
      )) {
        return true;
      }
    }
    return false;
  }

  bool _pointHitsEraser({
    required Offset point,
    required List<_EraserSegment> eraserSegments,
    required double thresholdSq,
  }) {
    for (final eraserSeg in eraserSegments) {
      if (_distanceSquaredPointToSegment(point, eraserSeg.start, eraserSeg.end) <=
          thresholdSq) {
        return true;
      }
    }
    return false;
  }

  bool _segmentHitsEraser({
    required Offset a,
    required Offset b,
    required List<_EraserSegment> eraserSegments,
    required Rect eraserBounds,
    required double halfStroke,
    required double thresholdSq,
  }) {
    final segBounds = _segmentBounds(a, b, halfStroke);
    if (!_boundsMayOverlap(segBounds, eraserBounds)) {
      return false;
    }

    for (final eraserSeg in eraserSegments) {
      if (!_boundsMayOverlap(segBounds, eraserSeg.bounds)) {
        continue;
      }
      if (_distanceSquaredSegmentToSegment(
            a,
            b,
            eraserSeg.start,
            eraserSeg.end,
          ) <=
          thresholdSq) {
        return true;
      }
    }
    return false;
  }

  Rect _segmentBounds(Offset a, Offset b, double padding) {
    return Rect.fromLTRB(
      math.min(a.dx, b.dx) - padding,
      math.min(a.dy, b.dy) - padding,
      math.max(a.dx, b.dx) + padding,
      math.max(a.dy, b.dy) + padding,
    );
  }

  bool _boundsMayOverlap(Rect a, Rect b) {
    return a.left <= b.right + _boundsEpsilon &&
        a.right >= b.left - _boundsEpsilon &&
        a.top <= b.bottom + _boundsEpsilon &&
        a.bottom >= b.top - _boundsEpsilon;
  }

  double _distanceSquaredSegmentToSegment(
    Offset a,
    Offset b,
    Offset c,
    Offset d,
  ) {
    if (_segmentsProperlyIntersect(a, b, c, d)) {
      return 0.0;
    }
    var minDistSq = _distanceSquaredPointToSegment(a, c, d);
    final d2 = _distanceSquaredPointToSegment(b, c, d);
    if (d2 < minDistSq) minDistSq = d2;
    final d3 = _distanceSquaredPointToSegment(c, a, b);
    if (d3 < minDistSq) minDistSq = d3;
    final d4 = _distanceSquaredPointToSegment(d, a, b);
    if (d4 < minDistSq) minDistSq = d4;
    return minDistSq;
  }

  bool _segmentsProperlyIntersect(Offset a, Offset b, Offset c, Offset d) {
    final o1 = _cross(a, b, c);
    final o2 = _cross(a, b, d);
    final o3 = _cross(c, d, a);
    final o4 = _cross(c, d, b);
    return ((o1 > 0 && o2 < 0) || (o1 < 0 && o2 > 0)) &&
        ((o3 > 0 && o4 < 0) || (o3 < 0 && o4 > 0));
  }

  double _cross(Offset a, Offset b, Offset c) {
    return (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
  }

  double _distanceSquaredPointToSegment(Offset p, Offset a, Offset b) {
    final abx = b.dx - a.dx;
    final aby = b.dy - a.dy;
    final lenSq = abx * abx + aby * aby;
    if (lenSq <= _degenerateSq) {
      final dx = p.dx - a.dx;
      final dy = p.dy - a.dy;
      return dx * dx + dy * dy;
    }
    final t =
        (((p.dx - a.dx) * abx + (p.dy - a.dy) * aby) / lenSq).clamp(0.0, 1.0);
    final cx = a.dx + abx * t;
    final cy = a.dy + aby * t;
    final dx = p.dx - cx;
    final dy = p.dy - cy;
    return dx * dx + dy * dy;
  }

  double _distance(Offset a, Offset b) {
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    return math.sqrt(dx * dx + dy * dy);
  }

  StrokePoint _lerpStrokePoint(StrokePoint a, StrokePoint b, double t) {
    if (t <= 0.0) return a;
    if (t >= 1.0) return b;
    return StrokePoint(
      x: a.x + (b.x - a.x) * t,
      y: a.y + (b.y - a.y) * t,
      pressure: a.pressure + (b.pressure - a.pressure) * t,
      tilt: a.tilt + (b.tilt - a.tilt) * t,
      orientation: a.orientation + (b.orientation - a.orientation) * t,
      timestampMs: (a.timestampMs + (b.timestampMs - a.timestampMs) * t).round(),
    );
  }
}

class _EraserSegment {
  const _EraserSegment({
    required this.start,
    required this.end,
    required this.length,
    required this.bounds,
  });

  final Offset start;
  final Offset end;
  final double length;
  final Rect bounds;
}

class _Interval {
  const _Interval(this.start, this.end);

  final double start;
  final double end;
}

class _SplitStrokeResult {
  const _SplitStrokeResult({
    required this.strokes,
    required this.didModify,
  });

  final List<Stroke> strokes;
  final bool didModify;
}

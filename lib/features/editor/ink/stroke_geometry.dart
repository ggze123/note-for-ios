import 'dart:math' as math;
import 'dart:ui';

import '../../../core/models/page_elements.dart';

/// Immutable variable-width fountain outline geometry shared by Flutter canvas
/// rendering and vector PDF export.
class FountainOutlineGeometry {
  const FountainOutlineGeometry({
    this.polygon = const <Offset>[],
    this.dotCenter,
    this.dotRadius,
  });

  final List<Offset> polygon;
  final Offset? dotCenter;
  final double? dotRadius;

  bool get isEmpty => polygon.isEmpty && dotCenter == null;
}

/// Immutable quadratic Bezier segment shared by Flutter canvas rendering and
/// vector PDF export.
class QuadraticCurveSegment {
  const QuadraticCurveSegment({
    required this.start,
    required this.control,
    required this.end,
  });

  final Offset start;
  final Offset control;
  final Offset end;
}

/// Pure geometry helpers for converting sampled [StrokePoint] lists into
/// smoothed curves, constant-width paths, and variable-width fountain ribbons.
class StrokeGeometry {
  const StrokeGeometry._();

  static const double _minPressure = 0.18;
  static const double _maxPressure = 1.0;
  static const double _defaultPressure = 0.55;
  static const double _minSegmentLength = 1e-4;
  static const double _minDotRadius = 0.5;
  static const double _minHalfWidth = 0.15;
  static const double _endTaperFactor = 0.72;
  static const double _shoulderTaperFactor = 0.88;
  static const int _bezierSubdivisions = 4;
  static const Offset _defaultNormal = Offset(0.0, -1.0);

  /// Returns midpoint-smoothed curve samples starting at the first point and
  /// ending at the last point.
  static List<Offset> smoothMidpoints(List<StrokePoint> points) {
    if (points.isEmpty) return const <Offset>[];
    if (points.length == 1) return <Offset>[points.first.offset];
    if (points.length == 2) {
      return <Offset>[points[0].offset, points[1].offset];
    }

    final samples = <Offset>[points.first.offset];
    for (var i = 0; i < points.length - 1; i++) {
      final current = points[i];
      final next = points[i + 1];
      samples.add(Offset((current.x + next.x) * 0.5, (current.y + next.y) * 0.5));
    }
    samples.add(points.last.offset);
    return samples;
  }

  /// Builds quadratic midpoint centerline segments shared by ballpoint and
  /// highlighter renderers (both Flutter canvas and PDF vector export).
  static List<QuadraticCurveSegment> buildCenterlineSegments(
    List<StrokePoint> points, {
    bool isHighlighter = false,
  }) {
    if (points.isEmpty) return const <QuadraticCurveSegment>[];
    final deduped = _deduplicatePoints(points);
    if (deduped.length == 1) {
      final p = deduped.first.position;
      final start = isHighlighter
          ? Offset(p.dx - 0.1, p.dy - 0.0005)
          : Offset(p.dx - 0.005, p.dy - 0.005);
      final end = isHighlighter
          ? Offset(p.dx + 0.1, p.dy + 0.0005)
          : Offset(p.dx + 0.005, p.dy + 0.005);
      return <QuadraticCurveSegment>[
        QuadraticCurveSegment(start: start, control: p, end: end),
      ];
    }
    if (deduped.length == 2) {
      final start = deduped[0].position;
      final end = deduped[1].position;
      final midpoint = Offset(
        (start.dx + end.dx) * 0.5,
        (start.dy + end.dy) * 0.5,
      );
      return <QuadraticCurveSegment>[
        QuadraticCurveSegment(start: start, control: midpoint, end: end),
      ];
    }

    final segments = <QuadraticCurveSegment>[];
    var segmentStart = deduped.first.position;
    for (var i = 1; i < deduped.length - 1; i++) {
      final current = deduped[i].position;
      final next = deduped[i + 1].position;
      final mid = Offset(
        (current.dx + next.dx) * 0.5,
        (current.dy + next.dy) * 0.5,
      );
      segments.add(
        QuadraticCurveSegment(start: segmentStart, control: current, end: mid),
      );
      segmentStart = mid;
    }
    final last = deduped.last.position;
    final tailMid = Offset(
      (segmentStart.dx + last.dx) * 0.5,
      (segmentStart.dy + last.dy) * 0.5,
    );
    segments.add(
      QuadraticCurveSegment(start: segmentStart, control: tailMid, end: last),
    );
    return segments;
  }

  /// Builds a quadratic Bezier midpoint centerline path for ballpoint strokes.
  ///
  /// Single-point taps (or strokes whose points collapse to a single location)
  /// emit a tiny centered segment so stroking with [StrokeCap.round] draws a
  /// crisp round dot with non-empty bounds.
  static Path buildBallpointPath(List<StrokePoint> points) {
    return _pathFromSegments(buildCenterlineSegments(points));
  }

  /// Builds a smooth centerline path intended to be stroked with a flat or
  /// square cap for highlighters.
  ///
  /// Single-point taps (or strokes whose points collapse to a single location)
  /// emit a short nearly horizontal centered segment so flat/square caps
  /// produce a visible mark with non-empty bounds.
  static Path buildHighlighterPath(List<StrokePoint> points) {
    return _pathFromSegments(
      buildCenterlineSegments(points, isHighlighter: true),
    );
  }

  /// Builds a closed variable-width outline geometry for fountain pen strokes.
  static FountainOutlineGeometry buildFountainOutlineGeometry(
    List<StrokePoint> points,
    double baseWidthPt,
  ) {
    if (points.isEmpty) return const FountainOutlineGeometry();

    final safeBaseWidth =
        (baseWidthPt.isFinite && baseWidthPt > 0.0) ? baseWidthPt : 0.0;
    final deduped = _deduplicatePoints(points);

    if (deduped.length == 1) {
      final single = deduped.first;
      final radius =
          math.max(safeBaseWidth * 0.5 * single.pressure, _minDotRadius);
      return FountainOutlineGeometry(
        dotCenter: single.position,
        dotRadius: radius,
      );
    }

    final samples = _sampleCurve(deduped);
    final leftEdge = <Offset>[];
    final rightEdge = <Offset>[];
    var fallbackNormal = _defaultNormal;

    for (var i = 0; i < samples.length; i++) {
      final sample = samples[i];
      final normal = _computeVertexNormal(samples, i, fallbackNormal);
      fallbackNormal = normal;

      final taper = _endTaper(i, samples.length);
      final halfWidth = math.max(
        safeBaseWidth * 0.5 * sample.pressure * taper,
        _minHalfWidth,
      );
      final offset = Offset(normal.dx * halfWidth, normal.dy * halfWidth);
      leftEdge.add(sample.position + offset);
      rightEdge.add(sample.position - offset);
    }

    final polygon = <Offset>[
      ...leftEdge,
      for (var i = rightEdge.length - 1; i >= 0; i--) rightEdge[i],
    ];
    return FountainOutlineGeometry(polygon: List<Offset>.unmodifiable(polygon));
  }

  /// Builds a closed variable-width outline ribbon for fountain pen strokes.
  ///
  /// Returns an empty [Path] for 0 points and a filled circle for a single-point
  /// tap (or strokes whose points collapse to a single location).
  static Path buildFountainOutlinePath(
    List<StrokePoint> points,
    double baseWidthPt,
  ) {
    final geometry = buildFountainOutlineGeometry(points, baseWidthPt);
    if (geometry.isEmpty) return Path();
    if (geometry.dotCenter != null && geometry.dotRadius != null) {
      return Path()
        ..addOval(
          Rect.fromCircle(
            center: geometry.dotCenter!,
            radius: geometry.dotRadius!,
          ),
        );
    }

    final polygon = geometry.polygon;
    final path = Path()..moveTo(polygon.first.dx, polygon.first.dy);
    for (var i = 1; i < polygon.length; i++) {
      path.lineTo(polygon[i].dx, polygon[i].dy);
    }
    path.close();
    return path;
  }

  static Path _pathFromSegments(List<QuadraticCurveSegment> segments) {
    if (segments.isEmpty) return Path();
    final path = Path()
      ..moveTo(segments.first.start.dx, segments.first.start.dy);
    if (segments.length == 1) {
      final only = segments.first;
      path.lineTo(only.end.dx, only.end.dy);
      return path;
    }

    for (var i = 0; i < segments.length - 1; i++) {
      final seg = segments[i];
      path.quadraticBezierTo(
        seg.control.dx,
        seg.control.dy,
        seg.end.dx,
        seg.end.dy,
      );
    }
    final last = segments.last;
    path.lineTo(last.end.dx, last.end.dy);
    return path;
  }

  static List<_WeightedPoint> _deduplicatePoints(List<StrokePoint> points) {
    final result = <_WeightedPoint>[
      _WeightedPoint(points.first.offset, _safePressure(points.first.pressure)),
    ];

    for (var i = 1; i < points.length; i++) {
      final candidatePos = points[i].offset;
      final candidatePressure = _safePressure(points[i].pressure);
      final last = result.last;
      final dist = (candidatePos - last.position).distance;
      if (!dist.isFinite || dist < _minSegmentLength) {
        if (candidatePressure > last.pressure) {
          result[result.length - 1] =
              _WeightedPoint(last.position, candidatePressure);
        }
        continue;
      }
      result.add(_WeightedPoint(candidatePos, candidatePressure));
    }

    return result;
  }

  static List<_WeightedPoint> _sampleCurve(List<_WeightedPoint> points) {
    if (points.length == 2) {
      return <_WeightedPoint>[
        points[0],
        _midpoint(points[0], points[1]),
        points[1],
      ];
    }

    final samples = <_WeightedPoint>[points.first];
    var start = points.first;
    for (var i = 1; i < points.length - 1; i++) {
      final control = points[i];
      final end = (i == points.length - 2)
          ? points.last
          : _midpoint(control, points[i + 1]);
      for (var step = 1; step <= _bezierSubdivisions; step++) {
        final t = step / _bezierSubdivisions;
        samples.add(_evalQuadratic(start, control, end, t));
      }
      start = end;
    }
    return samples;
  }

  static _WeightedPoint _midpoint(_WeightedPoint a, _WeightedPoint b) {
    return _WeightedPoint(
      Offset(
        (a.position.dx + b.position.dx) * 0.5,
        (a.position.dy + b.position.dy) * 0.5,
      ),
      (a.pressure + b.pressure) * 0.5,
    );
  }

  static _WeightedPoint _evalQuadratic(
    _WeightedPoint p0,
    _WeightedPoint p1,
    _WeightedPoint p2,
    double t,
  ) {
    final mt = 1.0 - t;
    final w0 = mt * mt;
    final w1 = 2.0 * mt * t;
    final w2 = t * t;
    return _WeightedPoint(
      Offset(
        w0 * p0.position.dx + w1 * p1.position.dx + w2 * p2.position.dx,
        w0 * p0.position.dy + w1 * p1.position.dy + w2 * p2.position.dy,
      ),
      _safePressure(w0 * p0.pressure + w1 * p1.pressure + w2 * p2.pressure),
    );
  }

  static Offset _computeVertexNormal(
    List<_WeightedPoint> samples,
    int index,
    Offset fallback,
  ) {
    if (index == 0) {
      return _safeUnitNormal(
        samples[1].position - samples[0].position,
        fallback,
      );
    }
    if (index == samples.length - 1) {
      return _safeUnitNormal(
        samples[index].position - samples[index - 1].position,
        fallback,
      );
    }

    final incoming = _safeUnitNormal(
      samples[index].position - samples[index - 1].position,
      fallback,
    );
    final outgoing = _safeUnitNormal(
      samples[index + 1].position - samples[index].position,
      incoming,
    );
    final sum = Offset(incoming.dx + outgoing.dx, incoming.dy + outgoing.dy);
    final sumLen = sum.distance;
    if (!sumLen.isFinite || sumLen < 1e-6) {
      return incoming;
    }
    return Offset(sum.dx / sumLen, sum.dy / sumLen);
  }

  static Offset _safeUnitNormal(Offset delta, Offset fallback) {
    final len = delta.distance;
    if (!len.isFinite || len < 1e-6) return fallback;
    return Offset(-delta.dy / len, delta.dx / len);
  }

  static double _endTaper(int index, int count) {
    final distFromEnd = math.min(index, count - 1 - index);
    if (distFromEnd == 0) return _endTaperFactor;
    if (count >= 6 && distFromEnd == 1) return _shoulderTaperFactor;
    return 1.0;
  }

  static double _safePressure(double pressure) {
    if (!pressure.isFinite) return _defaultPressure;
    return pressure.clamp(_minPressure, _maxPressure);
  }
}

class _WeightedPoint {
  const _WeightedPoint(this.position, this.pressure);

  final Offset position;
  final double pressure;
}

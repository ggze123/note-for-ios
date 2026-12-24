import 'dart:math' as math;
import 'dart:ui';

import '../../../core/models/page_elements.dart';

/// Geometric primitive detected from a freehand stroke during Hold-to-Shape.
class RecognizedShape {
  const RecognizedShape({
    required this.kind,
    required this.start,
    required this.end,
  });

  final ShapeKind kind;
  final Offset start;
  final Offset end;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RecognizedShape &&
          kind == other.kind &&
          start == other.start &&
          end == other.end;

  @override
  int get hashCode => Object.hash(kind, start, end);
}

/// Pure-Dart geometric classifier for Hold-to-Shape snapping.
///
/// Recognizes straight lines, rectangles/squares, ellipses/circles, and upright
/// triangles matching [CommittedPageRenderer] and [EraserEngine] geometry.
class ShapeRecognizer {
  const ShapeRecognizer._();

  /// Maximum pointer drift allowed while holding still to trigger snapping.
  static const double holdRadiusPt = 8.0;

  /// Dwell duration before an active stroke snaps into a vector primitive.
  static const Duration holdDuration = Duration(milliseconds: 450);

  /// Minimum stroke path length required before snapping is attempted.
  static const double minStrokeLengthPt = 16.0;

  static const double _minBboxSpanPt = 12.0;
  static const double _minHalfSpanPt = 4.0;

  /// Attempts to classify [points] into a [RecognizedShape], or returns `null`
  /// when the stroke is too short, open and curved, or too irregular.
  static RecognizedShape? recognize(List<StrokePoint> points) {
    if (points.length < 4) return null;

    final raw = <Offset>[
      for (final point in points)
        if (point.x.isFinite && point.y.isFinite) point.offset,
    ];
    if (raw.length < 4) return null;

    var minX = raw.first.dx;
    var minY = raw.first.dy;
    var maxX = minX;
    var maxY = minY;
    var arcLength = 0.0;

    for (var i = 1; i < raw.length; i++) {
      final p = raw[i];
      if (p.dx < minX) minX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy > maxY) maxY = p.dy;
      arcLength += (p - raw[i - 1]).distance;
    }

    final width = maxX - minX;
    final height = maxY - minY;
    final maxSpan = math.max(width, height);
    if (arcLength < minStrokeLengthPt || maxSpan < _minBboxSpanPt) {
      return null;
    }

    final first = raw.first;
    final last = raw.last;
    final chordLen = (last - first).distance;

    // 1. Straight line check (works before closed-loop check).
    if (chordLen >= minStrokeLengthPt && chordLen / arcLength >= 0.85) {
      final maxDeviation = _maxPerpendicularDistance(raw, first, last);
      if (maxDeviation <= math.max(6.0, chordLen * 0.08)) {
        return RecognizedShape(
          kind: ShapeKind.line,
          start: first,
          end: last,
        );
      }
    }

    // 2. Closed contour check.
    final diag = math.sqrt(width * width + height * height);
    if (chordLen > math.max(24.0, diag * 0.35)) {
      return null;
    }

    final rx = width * 0.5;
    final ry = height * 0.5;
    final minHalf = math.min(rx, ry);
    if (minHalf < _minHalfSpanPt) {
      return null;
    }

    final bbox = Rect.fromLTRB(minX, minY, maxX, maxY);
    final center = bbox.center;

    // 3. Simplify closed loop via Douglas-Peucker + collinearity pruning.
    final epsilon = (diag * 0.06).clamp(4.0, 18.0);
    final simplified = _simplifyClosedLoop(raw, epsilon: epsilon, diag: diag);

    // 4. Score stroke samples against canonical shapes inside bbox.
    var ellipseErrSum = 0.0;
    var maxEllipseErr = 0.0;
    var rectDistSum = 0.0;
    var triDistSum = 0.0;

    final tl = bbox.topLeft;
    final tr = bbox.topRight;
    final br = bbox.bottomRight;
    final bl = bbox.bottomLeft;
    final apex = Offset(center.dx, bbox.top);

    for (final p in raw) {
      final nx = (p.dx - center.dx) / rx;
      final ny = (p.dy - center.dy) / ry;
      final radialErr = (math.sqrt(nx * nx + ny * ny) - 1.0).abs();
      ellipseErrSum += radialErr;
      if (radialErr > maxEllipseErr) {
        maxEllipseErr = radialErr;
      }

      final rectDist = _minDistToPolygonEdges(p, <Offset>[tl, tr, br, bl]);
      rectDistSum += rectDist;

      final triDist = _minDistToPolygonEdges(p, <Offset>[apex, br, bl]);
      triDistSum += triDist;
    }

    final count = raw.length.toDouble();
    final ellipseErr = ellipseErrSum / count;
    final rectErr = (rectDistSum / count) / minHalf;
    final triErr = (triDistSum / count) / minHalf;

    final vertexCount = simplified.length;

    // Triangle (3 dominant corners or strongly best upright-triangle fit).
    if ((vertexCount == 3 &&
            triErr <= 0.28 &&
            triErr <= rectErr * 1.05 &&
            triErr <= ellipseErr * 1.15) ||
        (triErr <= 0.20 &&
            triErr < rectErr * 0.82 &&
            triErr < ellipseErr * 0.82)) {
      return RecognizedShape(
        kind: ShapeKind.triangle,
        start: tl,
        end: br,
      );
    }

    // Rectangle / Square (4 dominant corners or strongly best rectangle fit).
    if ((vertexCount == 4 &&
            rectErr <= 0.25 &&
            rectErr < ellipseErr * 1.10) ||
        (rectErr <= 0.18 && rectErr < ellipseErr * 0.85)) {
      return RecognizedShape(
        kind: ShapeKind.rectangle,
        start: tl,
        end: br,
      );
    }

    // Ellipse / Circle.
    if (ellipseErr <= 0.22 && maxEllipseErr <= 0.45) {
      return RecognizedShape(
        kind: ShapeKind.ellipse,
        start: tl,
        end: br,
      );
    }

    return null;
  }

  static List<Offset> _simplifyClosedLoop(
    List<Offset> raw, {
    required double epsilon,
    required double diag,
  }) {
    var simplified = _douglasPeucker(raw, epsilon);
    if (simplified.length > 1 &&
        (simplified.first - simplified.last).distance <=
            math.max(12.0, diag * 0.12)) {
      simplified = simplified.sublist(0, simplified.length - 1);
    }
    return _pruneCollinearVertices(simplified, minTurnRadians: 22 * math.pi / 180);
  }

  static List<Offset> _douglasPeucker(List<Offset> points, double epsilon) {
    if (points.length <= 2) {
      return List<Offset>.of(points);
    }
    var maxDist = 0.0;
    var splitIndex = 0;
    final start = points.first;
    final end = points.last;

    for (var i = 1; i < points.length - 1; i++) {
      final dist = _perpendicularDistance(points[i], start, end);
      if (dist > maxDist) {
        maxDist = dist;
        splitIndex = i;
      }
    }

    if (maxDist > epsilon) {
      final left = _douglasPeucker(points.sublist(0, splitIndex + 1), epsilon);
      final right = _douglasPeucker(points.sublist(splitIndex), epsilon);
      return <Offset>[...left.sublist(0, left.length - 1), ...right];
    }
    return <Offset>[start, end];
  }

  static List<Offset> _pruneCollinearVertices(
    List<Offset> vertices, {
    required double minTurnRadians,
  }) {
    final result = List<Offset>.of(vertices);
    var changed = true;
    while (changed && result.length > 3) {
      changed = false;
      for (var i = 0; i < result.length; i++) {
        final prev = result[(i - 1 + result.length) % result.length];
        final curr = result[i];
        final next = result[(i + 1) % result.length];
        final v1 = curr - prev;
        final v2 = next - curr;
        final l1 = v1.distance;
        final l2 = v2.distance;
        if (l1 < 1e-4 || l2 < 1e-4) {
          result.removeAt(i);
          changed = true;
          break;
        }
        final cosTheta =
            ((v1.dx * v2.dx + v1.dy * v2.dy) / (l1 * l2)).clamp(-1.0, 1.0);
        final turnAngle = math.acos(cosTheta);
        if (turnAngle < minTurnRadians) {
          result.removeAt(i);
          changed = true;
          break;
        }
      }
    }
    return result;
  }

  static double _maxPerpendicularDistance(
    List<Offset> points,
    Offset start,
    Offset end,
  ) {
    var maxDist = 0.0;
    for (var i = 1; i < points.length - 1; i++) {
      final dist = _perpendicularDistance(points[i], start, end);
      if (dist > maxDist) {
        maxDist = dist;
      }
    }
    return maxDist;
  }

  static double _perpendicularDistance(Offset p, Offset a, Offset b) {
    final abx = b.dx - a.dx;
    final aby = b.dy - a.dy;
    final lenSq = abx * abx + aby * aby;
    if (lenSq <= 1e-12) {
      return (p - a).distance;
    }
    final t =
        (((p.dx - a.dx) * abx + (p.dy - a.dy) * aby) / lenSq).clamp(0.0, 1.0);
    final projX = a.dx + abx * t;
    final projY = a.dy + aby * t;
    return math.sqrt(
      (p.dx - projX) * (p.dx - projX) + (p.dy - projY) * (p.dy - projY),
    );
  }

  static double _minDistToPolygonEdges(Offset p, List<Offset> vertices) {
    var minDist = double.infinity;
    for (var i = 0; i < vertices.length; i++) {
      final d = _perpendicularDistance(
        p,
        vertices[i],
        vertices[(i + 1) % vertices.length],
      );
      if (d < minDist) {
        minDist = d;
      }
    }
    return minDist;
  }
}

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/features/editor/ink/adaptive_pressure_resolver.dart';
import 'package:noteeiei/features/editor/ink/stroke_geometry.dart';

StrokePoint _pt(
  double x,
  double y, {
  double pressure = 0.55,
  double tilt = 0.0,
  double orientation = 0.0,
  int timestampMs = 0,
}) {
  return StrokePoint(
    x: x,
    y: y,
    pressure: pressure,
    tilt: tilt,
    orientation: orientation,
    timestampMs: timestampMs,
  );
}

void _expectFiniteBounds(Rect bounds) {
  expect(bounds.left.isFinite, isTrue);
  expect(bounds.top.isFinite, isTrue);
  expect(bounds.right.isFinite, isTrue);
  expect(bounds.bottom.isFinite, isTrue);
  expect(bounds.width.isNaN, isFalse);
  expect(bounds.height.isNaN, isFalse);
}

void main() {
  group('AdaptivePressureResolver', () {
    const resolver = AdaptivePressureResolver();

    test('isVaryingHardwarePressure detects real stylus range only', () {
      expect(
        AdaptivePressureResolver.isVaryingHardwarePressure(
          kind: PointerDeviceKind.stylus,
          pressure: 0.5,
          pressureMin: 0.0,
          pressureMax: 1.0,
        ),
        isTrue,
      );
      expect(
        AdaptivePressureResolver.isVaryingHardwarePressure(
          kind: PointerDeviceKind.invertedStylus,
          pressure: 0.5,
          pressureMin: 0.0,
          pressureMax: 1.0,
        ),
        isTrue,
      );
      expect(
        AdaptivePressureResolver.isVaryingHardwarePressure(
          kind: PointerDeviceKind.mouse,
          pressure: 0.5,
          pressureMin: 0.0,
          pressureMax: 1.0,
        ),
        isFalse,
      );
      expect(
        AdaptivePressureResolver.isVaryingHardwarePressure(
          kind: PointerDeviceKind.touch,
          pressure: 0.5,
          pressureMin: 0.0,
          pressureMax: 1.0,
        ),
        isFalse,
      );
      expect(
        AdaptivePressureResolver.isVaryingHardwarePressure(
          kind: PointerDeviceKind.stylus,
          pressure: 1.0,
          pressureMin: 1.0,
          pressureMax: 1.0,
        ),
        isFalse,
      );
      expect(
        AdaptivePressureResolver.isVaryingHardwarePressure(
          kind: PointerDeviceKind.stylus,
          pressure: 0.5,
          pressureMin: 0.5,
          pressureMax: 0.505,
        ),
        isFalse,
      );
      expect(
        AdaptivePressureResolver.isVaryingHardwarePressure(
          kind: PointerDeviceKind.stylus,
          pressure: 0.5,
          pressureMin: 1.0,
          pressureMax: 0.5,
        ),
        isFalse,
      );
      expect(
        AdaptivePressureResolver.isVaryingHardwarePressure(
          kind: PointerDeviceKind.stylus,
          pressure: double.nan,
          pressureMin: 0.0,
          pressureMax: 1.0,
        ),
        isFalse,
      );
      expect(
        AdaptivePressureResolver.isVaryingHardwarePressure(
          kind: PointerDeviceKind.stylus,
          pressure: 0.5,
          pressureMin: 0.0,
          pressureMax: double.infinity,
        ),
        isFalse,
      );
      expect(
        AdaptivePressureResolver.isVaryingHardwarePressure(
          kind: PointerDeviceKind.stylus,
          pressure: 0.5,
          pressureMin: -1e308,
          pressureMax: 1e308,
        ),
        isFalse,
      );
    });

    test('USB-C Apple Pencil constant pressure falls back to velocity', () {
      final slow = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 1.0,
        pressureMin: 1.0,
        pressureMax: 1.0,
        previousPoint: const Offset(10, 10),
        currentPoint: const Offset(12, 10),
        dtMs: 50,
      );
      final fast = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 1.0,
        pressureMin: 1.0,
        pressureMax: 1.0,
        previousPoint: const Offset(10, 10),
        currentPoint: const Offset(70, 10),
        dtMs: 16,
      );

      expect(slow, inInclusiveRange(0.18, 1.0));
      expect(fast, inInclusiveRange(0.18, 1.0));
      expect(slow, greaterThan(fast));

      final smoothedSlow = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 1.0,
        pressureMin: 1.0,
        pressureMax: 1.0,
        previousPoint: const Offset(10, 10),
        currentPoint: const Offset(12, 10),
        dtMs: 50,
        previousResolvedPressure: 0.55,
      );
      final smoothedFast = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 1.0,
        pressureMin: 1.0,
        pressureMax: 1.0,
        previousPoint: const Offset(10, 10),
        currentPoint: const Offset(70, 10),
        dtMs: 16,
        previousResolvedPressure: 0.55,
      );

      expect(smoothedSlow, greaterThan(0.55));
      expect(smoothedFast, lessThan(0.55));
      expect(smoothedSlow, greaterThan(smoothedFast));
      expect(smoothedSlow, lessThan(slow));
      expect(smoothedFast, greaterThan(fast));
    });

    test('mouse input uses velocity fallback even with pressure range', () {
      final slow = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.mouse,
        rawPressure: 0.95,
        pressureMin: 0.0,
        pressureMax: 1.0,
        previousPoint: const Offset(0, 0),
        currentPoint: const Offset(2, 0),
        dtMs: 50,
      );
      final fast = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.mouse,
        rawPressure: 0.95,
        pressureMin: 0.0,
        pressureMax: 1.0,
        previousPoint: const Offset(0, 0),
        currentPoint: const Offset(60, 0),
        dtMs: 16,
      );

      expect(slow, greaterThan(fast));
      expect(slow, inInclusiveRange(0.18, 1.0));
      expect(fast, inInclusiveRange(0.18, 1.0));
    });

    test('guards zero or negative dtMs, null previousPoint, and non-finite inputs', () {
      final zeroDt = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 1.0,
        pressureMin: 1.0,
        pressureMax: 1.0,
        previousPoint: const Offset(10, 10),
        currentPoint: const Offset(20, 10),
        dtMs: 0,
      );
      final negativeDt = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 1.0,
        pressureMin: 1.0,
        pressureMax: 1.0,
        previousPoint: const Offset(10, 10),
        currentPoint: const Offset(20, 10),
        dtMs: -5,
        previousResolvedPressure: 0.72,
      );
      final nullPrevious = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.mouse,
        rawPressure: 0.5,
        pressureMin: 0.0,
        pressureMax: 1.0,
        previousPoint: null,
        currentPoint: const Offset(20, 10),
        dtMs: 16,
      );
      final nanRaw = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: double.nan,
        pressureMin: 0.0,
        pressureMax: 1.0,
        previousPoint: const Offset(10, 10),
        currentPoint: const Offset(20, 10),
        dtMs: 0,
      );
      final infMax = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 0.5,
        pressureMin: 0.0,
        pressureMax: double.infinity,
        previousPoint: const Offset(10, 10),
        currentPoint: const Offset(20, 10),
        dtMs: 0,
      );

      for (final value in <double>[zeroDt, negativeDt, nullPrevious, nanRaw, infMax]) {
        expect(value.isNaN, isFalse);
        expect(value.isFinite, isTrue);
        expect(value, inInclusiveRange(0.18, 1.0));
      }
      expect(zeroDt, closeTo(0.55, 1e-6));
      expect(negativeDt, closeTo(0.72, 1e-6));
      expect(nullPrevious, closeTo(0.55, 1e-6));
      expect(nanRaw, closeTo(0.55, 1e-6));
      expect(infMax, closeTo(0.55, 1e-6));
    });

    test('hardware stylus pressure maps normalized range and clamps to [0.18, 1.0]', () {
      final heavy = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 0.9,
        pressureMin: 0.0,
        pressureMax: 1.0,
        previousPoint: const Offset(0, 0),
        currentPoint: const Offset(60, 0),
        dtMs: 16,
      );
      final light = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 0.25,
        pressureMin: 0.0,
        pressureMax: 1.0,
        previousPoint: const Offset(0, 0),
        currentPoint: const Offset(2, 0),
        dtMs: 50,
      );
      final minClamped = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 0.0,
        pressureMin: 0.0,
        pressureMax: 1.0,
        previousPoint: null,
        currentPoint: Offset.zero,
        dtMs: 0,
      );
      final maxClamped = resolver.resolveNormalizedPressure(
        kind: PointerDeviceKind.stylus,
        rawPressure: 1.5,
        pressureMin: 0.0,
        pressureMax: 1.0,
        previousPoint: null,
        currentPoint: Offset.zero,
        dtMs: 0,
      );

      expect(heavy, closeTo(0.9, 1e-6));
      expect(light, closeTo(0.25, 1e-6));
      expect(heavy, greaterThan(light));
      expect(minClamped, closeTo(0.18, 1e-6));
      expect(maxClamped, closeTo(1.0, 1e-6));
    });
  });

  group('StrokeGeometry', () {
    test('returns empty bounds for empty point lists', () {
      expect(StrokeGeometry.buildFountainOutlinePath(const [], 3.0).getBounds(), Rect.zero);
      expect(StrokeGeometry.buildBallpointPath(const []).getBounds(), Rect.zero);
      expect(StrokeGeometry.buildHighlighterPath(const []).getBounds(), Rect.zero);
    });

    test('renders non-empty centered bounds for single-point tap dot', () {
      final dot = <StrokePoint>[_pt(120.0, 240.0, pressure: 0.8)];

      final fountainBounds = StrokeGeometry.buildFountainOutlinePath(dot, 4.0).getBounds();
      _expectFiniteBounds(fountainBounds);
      expect(fountainBounds.isEmpty, isFalse);
      expect(fountainBounds.center.dx, closeTo(120.0, 1e-3));
      expect(fountainBounds.center.dy, closeTo(240.0, 1e-3));
      expect(fountainBounds.width, closeTo(3.2, 1e-3));
      expect(fountainBounds.height, closeTo(3.2, 1e-3));

      final tinyDot = <StrokePoint>[_pt(50.0, 60.0, pressure: 0.2)];
      final tinyFountainBounds = StrokeGeometry.buildFountainOutlinePath(tinyDot, 1.0).getBounds();
      expect(tinyFountainBounds.width, closeTo(1.0, 1e-3));
      expect(tinyFountainBounds.height, closeTo(1.0, 1e-3));

      final ballpointBounds = StrokeGeometry.buildBallpointPath(dot).getBounds();
      _expectFiniteBounds(ballpointBounds);
      expect(ballpointBounds.isEmpty, isFalse);
      expect(ballpointBounds.center.dx, closeTo(120.0, 1e-3));
      expect(ballpointBounds.center.dy, closeTo(240.0, 1e-3));

      final highlighterBounds = StrokeGeometry.buildHighlighterPath(dot).getBounds();
      _expectFiniteBounds(highlighterBounds);
      expect(highlighterBounds.isEmpty, isFalse);
      expect(highlighterBounds.center.dx, closeTo(120.0, 1e-3));
      expect(highlighterBounds.center.dy, closeTo(240.0, 1e-3));
    });

    test('handles duplicate consecutive points without NaN bounds', () {
      final withDuplicates = <StrokePoint>[
        _pt(10.0, 20.0, pressure: 0.6),
        _pt(10.0, 20.0, pressure: 0.6),
        _pt(40.0, 20.0, pressure: 0.7),
        _pt(40.0, 20.0, pressure: 0.8),
        _pt(80.0, 50.0, pressure: 0.5),
        _pt(80.0, 50.0, pressure: 0.5),
      ];

      _expectFiniteBounds(StrokeGeometry.buildFountainOutlinePath(withDuplicates, 4.0).getBounds());
      _expectFiniteBounds(StrokeGeometry.buildBallpointPath(withDuplicates).getBounds());
      _expectFiniteBounds(StrokeGeometry.buildHighlighterPath(withDuplicates).getBounds());

      final allIdentical = <StrokePoint>[
        _pt(30.0, 30.0, pressure: 0.7),
        _pt(30.0, 30.0, pressure: 0.7),
        _pt(30.0, 30.0, pressure: 0.7),
      ];
      final identicalFountain = StrokeGeometry.buildFountainOutlinePath(allIdentical, 4.0).getBounds();
      _expectFiniteBounds(identicalFountain);
      expect(identicalFountain.isEmpty, isFalse);
      final identicalBallpoint = StrokeGeometry.buildBallpointPath(allIdentical).getBounds();
      _expectFiniteBounds(identicalBallpoint);
      expect(identicalBallpoint.isEmpty, isFalse);
      expect(identicalBallpoint.center.dx, closeTo(30.0, 1e-3));
      expect(identicalBallpoint.center.dy, closeTo(30.0, 1e-3));
      final identicalHighlighter = StrokeGeometry.buildHighlighterPath(allIdentical).getBounds();
      _expectFiniteBounds(identicalHighlighter);
      expect(identicalHighlighter.isEmpty, isFalse);
      expect(identicalHighlighter.center.dx, closeTo(30.0, 1e-3));
      expect(identicalHighlighter.center.dy, closeTo(30.0, 1e-3));

      final cleanLine = <StrokePoint>[
        _pt(0.0, 0.0),
        _pt(50.0, 0.0),
        _pt(100.0, 50.0),
      ];
      final trailingDuplicates = <StrokePoint>[
        ...cleanLine,
        _pt(100.0, 50.0),
        _pt(100.0, 50.0),
      ];
      final cleanMetric = StrokeGeometry.buildHighlighterPath(cleanLine).computeMetrics().single;
      final dupMetric = StrokeGeometry.buildHighlighterPath(trailingDuplicates).computeMetrics().single;
      expect(dupMetric.length, closeTo(cleanMetric.length, 1e-6));
      final endTangent = dupMetric.getTangentForOffset(dupMetric.length);
      expect(endTangent, isNotNull);
      expect(endTangent!.vector.distance, closeTo(1.0, 1e-6));
    });

    test('fountain outline is strictly taller with higher pressure', () {
      final highPressure = <StrokePoint>[
        _pt(0.0, 100.0, pressure: 0.95),
        _pt(50.0, 100.0, pressure: 0.95),
        _pt(100.0, 100.0, pressure: 0.95),
      ];
      final lowPressure = <StrokePoint>[
        _pt(0.0, 100.0, pressure: 0.25),
        _pt(50.0, 100.0, pressure: 0.25),
        _pt(100.0, 100.0, pressure: 0.25),
      ];

      final highBounds = StrokeGeometry.buildFountainOutlinePath(highPressure, 6.0).getBounds();
      final lowBounds = StrokeGeometry.buildFountainOutlinePath(lowPressure, 6.0).getBounds();

      _expectFiniteBounds(highBounds);
      _expectFiniteBounds(lowBounds);
      expect(highBounds.height, greaterThan(lowBounds.height));
    });

    test('smoothMidpoints handles 0, 1, 2, and 4-point L-shaped stroke', () {
      expect(StrokeGeometry.smoothMidpoints(const []), isEmpty);

      final p0 = _pt(0.0, 0.0);
      final p1 = _pt(0.0, 100.0);
      final p2 = _pt(100.0, 100.0);
      final p3 = _pt(100.0, 200.0);

      expect(StrokeGeometry.smoothMidpoints([p0]), [const Offset(0.0, 0.0)]);
      expect(
        StrokeGeometry.smoothMidpoints([p0, p1]),
        [const Offset(0.0, 0.0), const Offset(0.0, 100.0)],
      );

      final smoothed = StrokeGeometry.smoothMidpoints([p0, p1, p2, p3]);
      expect(smoothed.first, const Offset(0.0, 0.0));
      expect(smoothed.last, const Offset(100.0, 200.0));
      expect(smoothed.length, 5);
      expect(smoothed[1], const Offset(0.0, 50.0));
      expect(smoothed[2], const Offset(50.0, 100.0));
      expect(smoothed[3], const Offset(100.0, 150.0));
    });

    test('buildFountainOutlineGeometry handles empty, dot, and multi-point strokes', () {
      expect(
        StrokeGeometry.buildFountainOutlineGeometry(const [], 4.0).isEmpty,
        isTrue,
      );

      final dot = StrokeGeometry.buildFountainOutlineGeometry(
        [_pt(10.0, 20.0, pressure: 0.8)],
        6.0,
      );
      expect(dot.isEmpty, isFalse);
      expect(dot.polygon, isEmpty);
      expect(dot.dotCenter, const Offset(10.0, 20.0));
      expect(dot.dotRadius, closeTo(2.4, 1e-6));

      final ribbon = StrokeGeometry.buildFountainOutlineGeometry(
        [_pt(0.0, 10.0), _pt(20.0, 10.0), _pt(40.0, 20.0)],
        6.0,
      );
      expect(ribbon.isEmpty, isFalse);
      expect(ribbon.dotCenter, isNull);
      expect(ribbon.dotRadius, isNull);
      expect(ribbon.polygon.length, greaterThanOrEqualTo(6));
    });

    test('buildCenterlineSegments handles empty, single-point, 2-point, and multi-point strokes', () {
      expect(StrokeGeometry.buildCenterlineSegments(const []), isEmpty);

      final bpDot = StrokeGeometry.buildCenterlineSegments([_pt(10.0, 20.0)]);
      expect(bpDot.length, 1);
      expect(bpDot.first.start, const Offset(9.995, 19.995));
      expect(bpDot.first.end, const Offset(10.005, 20.005));

      final hlDot = StrokeGeometry.buildCenterlineSegments(
        [_pt(10.0, 20.0)],
        isHighlighter: true,
      );
      expect(hlDot.length, 1);
      expect(hlDot.first.start, const Offset(9.9, 19.9995));
      expect(hlDot.first.end, const Offset(10.1, 20.0005));

      final line = StrokeGeometry.buildCenterlineSegments([
        _pt(0.0, 0.0),
        _pt(20.0, 10.0),
      ]);
      expect(line.length, 1);
      expect(line.first.start, const Offset(0.0, 0.0));
      expect(line.first.control, const Offset(10.0, 5.0));
      expect(line.first.end, const Offset(20.0, 10.0));

      final curve = StrokeGeometry.buildCenterlineSegments([
        _pt(0.0, 0.0),
        _pt(20.0, 40.0),
        _pt(40.0, 0.0),
        _pt(60.0, 40.0),
      ]);
      expect(curve.length, 3);
      expect(curve[0].start, const Offset(0.0, 0.0));
      expect(curve[0].control, const Offset(20.0, 40.0));
      expect(curve[0].end, const Offset(30.0, 20.0));
      expect(curve[1].start, const Offset(30.0, 20.0));
      expect(curve[1].control, const Offset(40.0, 0.0));
      expect(curve[1].end, const Offset(50.0, 20.0));
      expect(curve[2].start, const Offset(50.0, 20.0));
      expect(curve[2].end, const Offset(60.0, 40.0));
    });
  });
}

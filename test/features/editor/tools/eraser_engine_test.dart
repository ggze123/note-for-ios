import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/features/editor/tools/eraser_engine.dart';

StrokePoint _pt(
  double x,
  double y, {
  double pressure = 0.5,
  double tilt = 0.25,
  double orientation = 1.0,
  int timestampMs = 1000,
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

String Function() _idSequence([String prefix = 'id']) {
  var counter = 0;
  return () {
    counter += 1;
    return '$prefix-$counter';
  };
}

void main() {
  const engine = EraserEngine();

  group('Guards and no-op behavior', () {
    test('returns unchanged when eraserPathPt is empty', () {
      final stroke = Stroke(
        id: 's1',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF112233,
        baseWidthPt: 4.0,
        points: <StrokePoint>[_pt(0, 50), _pt(200, 50)],
      );
      final content = PageContent(strokes: <Stroke>[stroke]);
      var idCalls = 0;

      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: () => 'new-${++idCalls}',
      );

      expect(result.didChange, isFalse);
      expect(result.updatedContent, equals(content));
      expect(result.updatedContent.strokes.single.id, 's1');
      expect(idCalls, 0);
    });

    test('returns unchanged when eraserRadiusPt is negative', () {
      final stroke = Stroke(
        id: 's1',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF000000,
        baseWidthPt: 2.0,
        points: <StrokePoint>[_pt(0, 50), _pt(200, 50)],
      );
      final content = PageContent(strokes: <Stroke>[stroke]);
      var idCalls = 0;

      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(100, 0), Offset(100, 100)],
        eraserRadiusPt: -1.0,
        mode: EraserMode.stroke,
        nextId: () => 'new-${++idCalls}',
      );

      expect(result.didChange, isFalse);
      expect(result.updatedContent, equals(content));
      expect(idCalls, 0);
    });

    test('eraser missing all elements returns didChange false and keeps IDs', () {
      final stroke = Stroke(
        id: 's1',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF123456,
        baseWidthPt: 3.0,
        points: <StrokePoint>[_pt(0, 20), _pt(100, 20)],
      );
      const shape = ShapeElement(
        id: 'sh1',
        kind: ShapeKind.rectangle,
        colorArgb: 0xFF222222,
        strokeWidthPt: 2.0,
        isHighlighter: false,
        start: Offset(20, 100),
        end: Offset(120, 200),
      );
      final content = PageContent(
        strokes: <Stroke>[stroke],
        shapes: <ShapeElement>[shape],
      );
      var idCalls = 0;

      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(300, 300), Offset(350, 350)],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: () => 'new-${++idCalls}',
      );

      expect(result.didChange, isFalse);
      expect(result.updatedContent.strokes.single.id, 's1');
      expect(result.updatedContent.shapes.single.id, 'sh1');
      expect(idCalls, 0);
    });

    test('preserves textBoxes and images when erasing strokes', () {
      final stroke = Stroke(
        id: 's1',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF000000,
        baseWidthPt: 2.0,
        points: <StrokePoint>[_pt(0, 50), _pt(100, 50)],
      );
      const textBox = TextElement(
        id: 't1',
        text: 'Keep me',
        x: 10,
        y: 10,
        widthPt: 120,
        fontSizePt: 14,
        colorArgb: 0xFF000000,
        isBold: false,
        isItalic: false,
        textAlign: 'left',
      );
      const image = ImageElement(
        id: 'img1',
        assetId: 'asset-1',
        x: 10,
        y: 30,
        widthPt: 80,
        heightPt: 60,
        rotationRad: 0.0,
      );
      final content = PageContent(
        strokes: <Stroke>[stroke],
        textBoxes: const <TextElement>[textBox],
        images: const <ImageElement>[image],
      );

      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(50, 0), Offset(50, 100)],
        eraserRadiusPt: 8.0,
        mode: EraserMode.stroke,
        nextId: _idSequence(),
      );

      expect(result.didChange, isTrue);
      expect(result.updatedContent.strokes, isEmpty);
      expect(result.updatedContent.textBoxes, equals(content.textBoxes));
      expect(result.updatedContent.images, equals(content.images));
    });
  });

  group('Stroke mode erasing', () {
    test('deletes touched horizontal stroke and leaves parallel stroke intact',
        () {
      final hitStroke = Stroke(
        id: 'hit',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF111111,
        baseWidthPt: 4.0,
        points: <StrokePoint>[_pt(0, 50), _pt(200, 50)],
      );
      final untouchedStroke = Stroke(
        id: 'keep',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF0055AA,
        baseWidthPt: 2.0,
        points: <StrokePoint>[_pt(0, 120), _pt(200, 120)],
      );
      final content = PageContent(
        strokes: <Stroke>[hitStroke, untouchedStroke],
      );

      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(80, 40), Offset(120, 60)],
        eraserRadiusPt: 8.0,
        mode: EraserMode.stroke,
        nextId: _idSequence(),
      );

      expect(result.didChange, isTrue);
      expect(result.updatedContent.strokes.length, 1);
      expect(result.updatedContent.strokes.single.id, 'keep');
      expect(result.updatedContent.strokes.single, equals(untouchedStroke));
    });

    test('uses eraserRadiusPt + stroke.baseWidthPt * 0.5 as hit threshold', () {
      final stroke = Stroke(
        id: 'thick',
        toolType: ToolType.highlighter,
        colorArgb: 0x66FFFF00,
        baseWidthPt: 10.0,
        points: <StrokePoint>[_pt(0, 50), _pt(200, 50)],
      );
      final content = PageContent(strokes: <Stroke>[stroke]);

      // Distance from eraser path to centerline is 9pt; threshold is 5 + 5 = 10pt.
      final hit = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(100, 59)],
        eraserRadiusPt: 5.0,
        mode: EraserMode.stroke,
        nextId: _idSequence(),
      );
      expect(hit.didChange, isTrue);
      expect(hit.updatedContent.strokes, isEmpty);

      // Distance is 10.1pt > 10pt threshold -> miss.
      final miss = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(100, 60.1)],
        eraserRadiusPt: 5.0,
        mode: EraserMode.stroke,
        nextId: _idSequence(),
      );
      expect(miss.didChange, isFalse);
      expect(miss.updatedContent.strokes.single.id, 'thick');
    });
  });

  group('Shape element deletion', () {
    final shapeCases = <({
      String name,
      ShapeElement shape,
      List<Offset> hitPath,
      List<Offset>? hollowInteriorMiss,
    })>[
      (
        name: 'line',
        shape: const ShapeElement(
          id: 'line-1',
          kind: ShapeKind.line,
          colorArgb: 0xFF000000,
          strokeWidthPt: 2.0,
          isHighlighter: false,
          start: Offset(20, 20),
          end: Offset(180, 100),
        ),
        hitPath: const <Offset>[Offset(100, 20), Offset(100, 100)],
        hollowInteriorMiss: null,
      ),
      (
        name: 'rectangle',
        shape: const ShapeElement(
          id: 'rect-1',
          kind: ShapeKind.rectangle,
          colorArgb: 0xFF000000,
          strokeWidthPt: 2.0,
          isHighlighter: false,
          start: Offset(20, 20),
          end: Offset(180, 140),
        ),
        hitPath: const <Offset>[Offset(100, 5), Offset(100, 35)],
        hollowInteriorMiss: const <Offset>[Offset(100, 80)],
      ),
      (
        name: 'ellipse',
        shape: const ShapeElement(
          id: 'ellipse-1',
          kind: ShapeKind.ellipse,
          colorArgb: 0xFF000000,
          strokeWidthPt: 2.0,
          isHighlighter: false,
          start: Offset(20, 20),
          end: Offset(180, 140),
        ),
        hitPath: const <Offset>[Offset(100, 5), Offset(100, 35)],
        hollowInteriorMiss: const <Offset>[Offset(100, 80)],
      ),
      (
        name: 'triangle',
        shape: const ShapeElement(
          id: 'tri-1',
          kind: ShapeKind.triangle,
          colorArgb: 0xFF000000,
          strokeWidthPt: 2.0,
          isHighlighter: false,
          start: Offset(20, 20),
          end: Offset(180, 140),
        ),
        // Crosses the right slanted edge from apex (100, 20) to (180, 140).
        hitPath: const <Offset>[Offset(110, 80), Offset(170, 80)],
        hollowInteriorMiss: const <Offset>[Offset(100, 100)],
      ),
    ];

    for (final mode in EraserMode.values) {
      for (final c in shapeCases) {
        test('${mode.name} mode deletes intersected ${c.name} whole', () {
          final content = PageContent(shapes: <ShapeElement>[c.shape]);

          final result = engine.erase(
            content: content,
            eraserPathPt: c.hitPath,
            eraserRadiusPt: 6.0,
            mode: mode,
            nextId: _idSequence(),
          );

          expect(result.didChange, isTrue);
          expect(result.updatedContent.shapes, isEmpty);
          expect(result.updatedContent.strokes, isEmpty);
        });

        if (c.hollowInteriorMiss != null) {
          test(
              '${mode.name} mode leaves ${c.name} intact when touching hollow interior',
              () {
            final content = PageContent(shapes: <ShapeElement>[c.shape]);

            final result = engine.erase(
              content: content,
              eraserPathPt: c.hollowInteriorMiss!,
              eraserRadiusPt: 6.0,
              mode: mode,
              nextId: _idSequence(),
            );

            expect(result.didChange, isFalse);
            expect(result.updatedContent.shapes.single, equals(c.shape));
          });
        }
      }
    }

    test('deletes reversed-drag triangle when crossing edge', () {
      const reversedTriangle = ShapeElement(
        id: 'tri-rev',
        kind: ShapeKind.triangle,
        colorArgb: 0xFF333333,
        strokeWidthPt: 2.0,
        isHighlighter: false,
        start: Offset(180, 140),
        end: Offset(20, 20),
      );
      final content = PageContent(shapes: const <ShapeElement>[reversedTriangle]);

      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(30, 80), Offset(90, 80)],
        eraserRadiusPt: 5.0,
        mode: EraserMode.partial,
        nextId: _idSequence(),
      );

      expect(result.didChange, isTrue);
      expect(result.updatedContent.shapes, isEmpty);
    });
  });

  group('Partial mode true vector splitting', () {
    test(
        'slicing across middle of a 2-point horizontal stroke produces 2 fresh sub-strokes preserving style and gap',
        () {
      final stroke = Stroke(
        id: 'orig',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF1A2B3C,
        baseWidthPt: 4.0,
        points: <StrokePoint>[
          _pt(0, 50, pressure: 0.2, tilt: 0.4, orientation: 1.2, timestampMs: 1000),
          _pt(200, 50, pressure: 0.8, tilt: 0.6, orientation: 1.8, timestampMs: 2000),
        ],
      );
      final content = PageContent(strokes: <Stroke>[stroke]);

      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(100, 20), Offset(100, 80)],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: _idSequence('split'),
      );

      expect(result.didChange, isTrue);
      expect(result.updatedContent.strokes.length, 2);

      final left = result.updatedContent.strokes[0];
      final right = result.updatedContent.strokes[1];

      expect(left.id, isNot('orig'));
      expect(right.id, isNot('orig'));
      expect(left.id, isNot(right.id));
      expect(left.id, 'split-1');
      expect(right.id, 'split-2');

      for (final piece in <Stroke>[left, right]) {
        expect(piece.toolType, ToolType.pen);
        expect(piece.penKind, PenKind.fountain);
        expect(piece.colorArgb, 0xFF1A2B3C);
        expect(piece.baseWidthPt, 4.0);
        expect(piece.points.length, greaterThanOrEqualTo(2));
      }

      // Effective radius = eraserRadiusPt (10) + baseWidthPt * 0.5 (2) = 12.
      expect(left.points.first.x, closeTo(0.0, 1e-6));
      expect(left.points.last.x, closeTo(88.0, 1e-6));
      expect(right.points.first.x, closeTo(112.0, 1e-6));
      expect(right.points.last.x, closeTo(200.0, 1e-6));
      expect(right.points.first.x - left.points.last.x, greaterThanOrEqualTo(20.0));

      // Verify interpolated pressure, tilt, orientation, and timestampMs at t=0.44 and t=0.56.
      expect(left.points.last.pressure, closeTo(0.2 + 0.6 * 0.44, 1e-6));
      expect(left.points.last.tilt, closeTo(0.4 + 0.2 * 0.44, 1e-6));
      expect(left.points.last.orientation, closeTo(1.2 + 0.6 * 0.44, 1e-6));
      expect(left.points.last.timestampMs, 1440);

      expect(right.points.first.pressure, closeTo(0.2 + 0.6 * 0.56, 1e-6));
      expect(right.points.first.tilt, closeTo(0.4 + 0.2 * 0.56, 1e-6));
      expect(right.points.first.orientation, closeTo(1.2 + 0.6 * 0.56, 1e-6));
      expect(right.points.first.timestampMs, 1560);
    });

    test('slicing a 2-point stroke in 2 separate places produces 3 valid sub-strokes',
        () {
      final stroke = Stroke(
        id: 'orig',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF000000,
        baseWidthPt: 4.0,
        points: <StrokePoint>[_pt(0, 50), _pt(200, 50)],
      );
      final content = PageContent(strokes: <Stroke>[stroke]);

      // U-shaped eraser path crossing y=50 at x=60 and x=140.
      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[
          Offset(60, 20),
          Offset(60, 90),
          Offset(140, 90),
          Offset(140, 20),
        ],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: _idSequence('tri'),
      );

      expect(result.didChange, isTrue);
      expect(result.updatedContent.strokes.length, 3);
      expect(
        result.updatedContent.strokes.map((s) => s.id).toSet().length,
        3,
      );
      expect(
        result.updatedContent.strokes.any((s) => s.id == 'orig'),
        isFalse,
      );

      expect(result.updatedContent.strokes[0].points.first.x, closeTo(0, 1e-6));
      expect(result.updatedContent.strokes[0].points.last.x, closeTo(48, 1e-6));
      expect(result.updatedContent.strokes[1].points.first.x, closeTo(72, 1e-6));
      expect(result.updatedContent.strokes[1].points.last.x, closeTo(128, 1e-6));
      expect(result.updatedContent.strokes[2].points.first.x, closeTo(152, 1e-6));
      expect(result.updatedContent.strokes[2].points.last.x, closeTo(200, 1e-6));
    });

    test('slicing near an endpoint drops degenerate < 2-point stubs', () {
      final stroke = Stroke(
        id: 'orig',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF000000,
        baseWidthPt: 4.0,
        points: <StrokePoint>[
          _pt(0, 50),
          _pt(10, 50),
          _pt(100, 50),
          _pt(200, 50),
        ],
      );
      final content = PageContent(strokes: <Stroke>[stroke]);

      // Covers x in [-7, 17] at start and x in [188, 212] at end.
      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(5, 50)],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: _idSequence('trim'),
      );

      expect(result.didChange, isTrue);
      expect(result.updatedContent.strokes.length, 1);
      final remaining = result.updatedContent.strokes.single;
      expect(remaining.id, 'trim-1');
      expect(remaining.points.length, 3);
      expect(remaining.points.first.x, closeTo(17.0, 1e-6));
      expect(remaining.points.last.x, closeTo(200.0, 1e-6));

      // Also slice right at the end so the remaining stub is microscopic.
      final endTrim = engine.erase(
        content: result.updatedContent,
        eraserPathPt: const <Offset>[Offset(195, 50)],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: _idSequence('end'),
      );
      expect(endTrim.didChange, isTrue);
      expect(endTrim.updatedContent.strokes.length, 1);
      expect(endTrim.updatedContent.strokes.single.points.length, 3);
      expect(endTrim.updatedContent.strokes.single.points.first.x, closeTo(17.0, 1e-6));
      expect(endTrim.updatedContent.strokes.single.points.last.x, closeTo(183.0, 1e-6));
    });

    test('slicing leaving a microscopic endpoint stub drops the stub cleanly', () {
      final stroke = Stroke(
        id: 'micro',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF000000,
        baseWidthPt: 4.0,
        points: <StrokePoint>[_pt(0, 50), _pt(200, 50)],
      );
      // Effective radius = 10 + 2 = 12, leaving a 0.00001pt stub at x=0.
      final result = engine.erase(
        content: PageContent(strokes: <Stroke>[stroke]),
        eraserPathPt: const <Offset>[Offset(12.00001, 50)],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: _idSequence('m'),
      );

      expect(result.didChange, isTrue);
      expect(result.updatedContent.strokes.length, 1);
      expect(result.updatedContent.strokes.single.points.length, 2);
      expect(
        result.updatedContent.strokes.single.points.first.x,
        closeTo(24.00001, 1e-5),
      );
      expect(result.updatedContent.strokes.single.points.last.x, closeTo(200.0, 1e-6));
    });

    test('re-erasing a diagonal stroke at exact same spot stays idempotent', () {
      final stroke = Stroke(
        id: 'diag',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF000000,
        baseWidthPt: 4.0,
        points: <StrokePoint>[_pt(0, 0), _pt(100, 100)],
      );
      final first = engine.erase(
        content: PageContent(strokes: <Stroke>[stroke]),
        eraserPathPt: const <Offset>[Offset(50, 50)],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: _idSequence('d1'),
      );
      expect(first.didChange, isTrue);
      expect(first.updatedContent.strokes.length, 2);

      var secondCalls = 0;
      final second = engine.erase(
        content: first.updatedContent,
        eraserPathPt: const <Offset>[Offset(50, 50)],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: () => 'd2-${++secondCalls}',
      );
      expect(second.didChange, isFalse);
      expect(secondCalls, 0);
    });

    test('erasing entire stroke in partial mode removes it completely', () {
      final stroke = Stroke(
        id: 'short',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF000000,
        baseWidthPt: 2.0,
        points: <StrokePoint>[_pt(40, 50), _pt(60, 50)],
      );
      final content = PageContent(strokes: <Stroke>[stroke]);

      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(50, 50)],
        eraserRadiusPt: 20.0,
        mode: EraserMode.partial,
        nextId: _idSequence(),
      );

      expect(result.didChange, isTrue);
      expect(result.updatedContent.strokes, isEmpty);
    });

    test('does not mutate input PageContent lists or original strokes', () {
      final hitStroke = Stroke(
        id: 's1',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF112233,
        baseWidthPt: 4.0,
        points: <StrokePoint>[_pt(0, 50), _pt(200, 50)],
      );
      final keepStroke = Stroke(
        id: 's2',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF445566,
        baseWidthPt: 2.0,
        points: <StrokePoint>[_pt(0, 150), _pt(200, 150)],
      );
      const hitShape = ShapeElement(
        id: 'sh1',
        kind: ShapeKind.rectangle,
        colorArgb: 0xFF000000,
        strokeWidthPt: 2.0,
        isHighlighter: false,
        start: Offset(20, 20),
        end: Offset(80, 80),
      );
      final content = PageContent(
        strokes: <Stroke>[hitStroke, keepStroke],
        shapes: const <ShapeElement>[hitShape],
      );
      final strokesSnapshot = List<Stroke>.of(content.strokes);
      final shapesSnapshot = List<ShapeElement>.of(content.shapes);
      final pointsSnapshot = List<StrokePoint>.of(hitStroke.points);

      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(100, 10), Offset(100, 90)],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: _idSequence('new'),
      );

      expect(result.didChange, isTrue);
      expect(content.strokes, equals(strokesSnapshot));
      expect(content.shapes, equals(shapesSnapshot));
      expect(hitStroke.points, equals(pointsSnapshot));
      // Untouched stroke keeps its original ID.
      expect(result.updatedContent.strokes.any((s) => s.id == 's2'), isTrue);
    });

    test('single-point tap eraser deletes hit single-point stroke and splits crossing stroke',
        () {
      final hitDot = Stroke(
        id: 'dot-hit',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF000000,
        baseWidthPt: 3.0,
        points: <StrokePoint>[_pt(100, 50)],
      );
      final untouchedDot = Stroke(
        id: 'dot-keep',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF000000,
        baseWidthPt: 3.0,
        points: <StrokePoint>[_pt(250, 250)],
      );
      final crossingStroke = Stroke(
        id: 'line',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF111111,
        baseWidthPt: 2.0,
        points: <StrokePoint>[_pt(0, 50), _pt(200, 50)],
      );
      final content = PageContent(
        strokes: <Stroke>[hitDot, untouchedDot, crossingStroke],
      );

      final result = engine.erase(
        content: content,
        eraserPathPt: const <Offset>[Offset(100, 50)],
        eraserRadiusPt: 8.0,
        mode: EraserMode.partial,
        nextId: _idSequence('tap'),
      );

      expect(result.didChange, isTrue);
      // Expect untouchedDot (original ID) + 2 split pieces from crossingStroke.
      expect(result.updatedContent.strokes.length, 3);
      expect(result.updatedContent.strokes[0].id, 'dot-keep');
      expect(result.updatedContent.strokes[0].points.length, 1);
      expect(result.updatedContent.strokes[1].id, 'tap-1');
      expect(result.updatedContent.strokes[2].id, 'tap-2');
      expect(result.updatedContent.strokes[1].points.last.x, closeTo(91.0, 1e-6));
      expect(result.updatedContent.strokes[2].points.first.x, closeTo(109.0, 1e-6));
    });

    test('re-erasing exact same spot does not spuriously change IDs or report didChange',
        () {
      final stroke = Stroke(
        id: 'orig',
        toolType: ToolType.pen,
        penKind: PenKind.fountain,
        colorArgb: 0xFF000000,
        baseWidthPt: 4.0,
        points: <StrokePoint>[_pt(0, 50), _pt(200, 50)],
      );
      final first = engine.erase(
        content: PageContent(strokes: <Stroke>[stroke]),
        eraserPathPt: const <Offset>[Offset(100, 50)],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: _idSequence('pass1'),
      );
      expect(first.didChange, isTrue);
      final idsAfterFirst = first.updatedContent.strokes.map((s) => s.id).toList();

      var secondIdCalls = 0;
      final second = engine.erase(
        content: first.updatedContent,
        eraserPathPt: const <Offset>[Offset(100, 50)],
        eraserRadiusPt: 10.0,
        mode: EraserMode.partial,
        nextId: () => 'pass2-${++secondIdCalls}',
      );

      expect(second.didChange, isFalse);
      expect(second.updatedContent.strokes.map((s) => s.id).toList(), idsAfterFirst);
      expect(secondIdCalls, 0);
    });

    test('zero-width razor crossing interior of a segment still splits cleanly', () {
      final stroke = Stroke(
        id: 'razor',
        toolType: ToolType.pen,
        penKind: PenKind.ballpoint,
        colorArgb: 0xFF000000,
        baseWidthPt: 0.0,
        points: <StrokePoint>[_pt(0, 50), _pt(200, 50)],
      );
      final result = engine.erase(
        content: PageContent(strokes: <Stroke>[stroke]),
        eraserPathPt: const <Offset>[Offset(100, 0), Offset(100, 100)],
        eraserRadiusPt: 0.0,
        mode: EraserMode.partial,
        nextId: _idSequence('rz'),
      );

      expect(result.didChange, isTrue);
      expect(result.updatedContent.strokes.length, 2);
      expect(result.updatedContent.strokes[0].points.last.x, closeTo(100.0, 1e-6));
      expect(result.updatedContent.strokes[1].points.first.x, closeTo(100.0, 1e-6));
    });
  });
}

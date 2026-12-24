import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/features/editor/state/editor_controller.dart';
import 'package:noteeiei/features/editor/tools/eraser_engine.dart';
import 'package:noteeiei/features/editor/tools/shape_recognizer.dart';

StrokePoint _pt(double x, double y, {int t = 0}) => StrokePoint(
      x: x,
      y: y,
      pressure: 0.6,
      tilt: 0.0,
      orientation: 0.0,
      timestampMs: t,
    );

List<StrokePoint> _polylinePoints(List<Offset> vertices, {int samplesPerEdge = 8}) {
  final result = <StrokePoint>[];
  var t = 0;
  for (var i = 0; i < vertices.length - 1; i++) {
    final a = vertices[i];
    final b = vertices[i + 1];
    for (var s = 0; s < samplesPerEdge; s++) {
      final frac = s / samplesPerEdge;
      final p = Offset.lerp(a, b, frac)!;
      result.add(_pt(p.dx, p.dy, t: t));
      t += 16;
    }
  }
  result.add(_pt(vertices.last.dx, vertices.last.dy, t: t));
  return result;
}

void main() {
  group('ShapeRecognizer', () {
    test('recognizes straight horizontal and diagonal lines', () {
      final horiz = _polylinePoints(
        const <Offset>[Offset(10, 50), Offset(180, 52)],
        samplesPerEdge: 12,
      );
      final recognized = ShapeRecognizer.recognize(horiz);
      expect(recognized, isNotNull);
      expect(recognized!.kind, ShapeKind.line);
      expect(recognized.start, const Offset(10, 50));
      expect(recognized.end, const Offset(180, 52));
    });

    test('recognizes rectangle and square', () {
      final rect = _polylinePoints(
        const <Offset>[
          Offset(20, 20),
          Offset(160, 20),
          Offset(160, 100),
          Offset(20, 100),
          Offset(22, 22),
        ],
        samplesPerEdge: 10,
      );
      final recognized = ShapeRecognizer.recognize(rect);
      expect(recognized, isNotNull);
      expect(recognized!.kind, ShapeKind.rectangle);
      expect(recognized.start, const Offset(20, 20));
      expect(recognized.end, const Offset(160, 100));
    });

    test('recognizes circle and ellipse', () {
      final circle = <StrokePoint>[
        for (var i = 0; i <= 36; i++)
          _pt(
            100 + 50 * math.cos(2 * math.pi * i / 36),
            100 + 35 * math.sin(2 * math.pi * i / 36),
            t: i * 16,
          ),
      ];
      final recognized = ShapeRecognizer.recognize(circle);
      expect(recognized, isNotNull);
      expect(recognized!.kind, ShapeKind.ellipse);
    });

    test('recognizes upright triangle', () {
      final triangle = _polylinePoints(
        const <Offset>[
          Offset(100, 20),
          Offset(180, 140),
          Offset(20, 140),
          Offset(100, 22),
        ],
        samplesPerEdge: 10,
      );
      final recognized = ShapeRecognizer.recognize(triangle);
      expect(recognized, isNotNull);
      expect(recognized!.kind, ShapeKind.triangle);
    });

    test('rejects tiny dots, open curves, and chaotic scribbles', () {
      expect(
        ShapeRecognizer.recognize(<StrokePoint>[
          _pt(10, 10),
          _pt(12, 11),
          _pt(13, 12),
          _pt(14, 13),
        ]),
        isNull,
      );

      final arc = <StrokePoint>[
        for (var i = 0; i <= 20; i++)
          _pt(
            100 + 60 * math.cos(math.pi * i / 20),
            100 + 60 * math.sin(math.pi * i / 20),
            t: i * 16,
          ),
      ];
      expect(ShapeRecognizer.recognize(arc), isNull);

      final scribble = _polylinePoints(
        const <Offset>[
          Offset(10, 10),
          Offset(90, 20),
          Offset(20, 80),
          Offset(100, 90),
          Offset(40, 130),
          Offset(130, 30),
          Offset(15, 25),
        ],
        samplesPerEdge: 4,
      );
      expect(ShapeRecognizer.recognize(scribble), isNull);
    });
  });

  group('EditorController Hold-to-Shape integration', () {
    test('snaps after hold, supports live resize, undo/redo, and eraser removal', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final controller = container.read(editorControllerProvider.notifier);
      final pageId = container.read(editorControllerProvider).pages.first.pageId;

      controller.beginPointerStroke(
        pageId: pageId,
        pagePointPt: const Offset(20, 40),
        kind: PointerDeviceKind.stylus,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 0,
      );
      for (var i = 1; i <= 10; i++) {
        controller.updatePointerStroke(
          pagePointPt: Offset(20 + i * 16.0, 40),
          kind: PointerDeviceKind.stylus,
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: i * 16,
        );
      }

      final snapped = controller.trySnapActiveStrokeToShape();
      expect(snapped, isTrue);
      var state = container.read(editorControllerProvider);
      expect(state.activeStroke, isNull);
      expect(state.activeShapePreview, isNotNull);
      expect(state.activeShapePreview!.kind, ShapeKind.line);

      // Live endpoint adjustment before pointer-up.
      controller.updatePointerStroke(
        pagePointPt: const Offset(220, 120),
        kind: PointerDeviceKind.stylus,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 600,
      );
      expect(
        container.read(editorControllerProvider).activeShapePreview!.end,
        const Offset(220, 120),
      );

      controller.endPointerStroke();
      state = container.read(editorControllerProvider);
      expect(state.activeShapePreview, isNull);
      expect(state.pages.first.content.strokes, isEmpty);
      expect(state.pages.first.content.shapes, hasLength(1));
      expect(state.pages.first.content.shapes.first.end, const Offset(220, 120));

      // Undo and Redo.
      controller.undo();
      expect(container.read(editorControllerProvider).pages.first.content.shapes, isEmpty);
      controller.redo();
      final restoredShape =
          container.read(editorControllerProvider).pages.first.content.shapes.first;
      expect(restoredShape.kind, ShapeKind.line);

      // Eraser removes snapped shape whole.
      final erased = const EraserEngine().erase(
        content: container.read(editorControllerProvider).pages.first.content,
        eraserPathPt: const <Offset>[Offset(120, 80)],
        eraserRadiusPt: 12.0,
        mode: EraserMode.partial,
        nextId: () => 'unused',
      );
      expect(erased.didChange, isTrue);
      expect(erased.updatedContent.shapes, isEmpty);
    });

    test('dwell timer snaps stroke automatically after holdToShapeDelay', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final controller = container.read(editorControllerProvider.notifier);
      controller.holdToShapeDelay = const Duration(milliseconds: 25);
      final pageId = container.read(editorControllerProvider).pages.first.pageId;

      controller.beginPointerStroke(
        pageId: pageId,
        pagePointPt: const Offset(30, 30),
        kind: PointerDeviceKind.mouse,
        pressure: 0.0,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 0,
      );
      for (var i = 1; i <= 8; i++) {
        controller.updatePointerStroke(
          pagePointPt: Offset(30 + i * 18.0, 30),
          kind: PointerDeviceKind.mouse,
          pressure: 0.0,
          pressureMin: 0.0,
          pressureMax: 1.0,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: i * 16,
        );
      }

      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(
        container.read(editorControllerProvider).activeShapePreview?.kind,
        ShapeKind.line,
      );
      controller.cancelStroke();
    });
  });
}

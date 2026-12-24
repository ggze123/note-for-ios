import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/features/editor/history/editor_history.dart';
import 'package:noteeiei/features/editor/state/editor_controller.dart';
import 'package:noteeiei/features/editor/tools/lasso_engine.dart';

Stroke _stroke(String id, Offset start, Offset end, {ToolType tool = ToolType.pen, int color = 0xFF1C2B29}) =>
    Stroke(
      id: id,
      toolType: tool,
      penKind: tool == ToolType.pen ? PenKind.ballpoint : null,
      colorArgb: color,
      baseWidthPt: tool == ToolType.highlighter ? 14.0 : 2.5,
      points: <StrokePoint>[
        StrokePoint(
          x: start.dx,
          y: start.dy,
          pressure: 0.5,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: 0,
        ),
        StrokePoint(
          x: end.dx,
          y: end.dy,
          pressure: 0.5,
          tilt: 0.0,
          orientation: 0.0,
          timestampMs: 16,
        ),
      ],
    );

void main() {
  const engine = LassoEngine();

  final sampleContent = PageContent(
    strokes: <Stroke>[
      _stroke('s_in', const Offset(40, 40), const Offset(80, 60)),
      _stroke(
        'h_in',
        const Offset(45, 70),
        const Offset(95, 70),
        tool: ToolType.highlighter,
        color: 0x73FACC15,
      ),
      _stroke('s_out', const Offset(300, 300), const Offset(350, 320)),
    ],
    shapes: const <ShapeElement>[
      ShapeElement(
        id: 'sh_in',
        kind: ShapeKind.rectangle,
        colorArgb: 0xFF1D4ED8,
        strokeWidthPt: 2.0,
        isHighlighter: false,
        start: Offset(50, 90),
        end: Offset(100, 120),
      ),
    ],
    textBoxes: const <TextElement>[
      TextElement(
        id: 't_in',
        text: 'สรุปเลคเชอร์ 📝',
        x: 50,
        y: 130,
        widthPt: 100,
        fontSizePt: 16,
        colorArgb: 0xFF1C2B29,
        isBold: false,
        isItalic: false,
        textAlign: 'left',
      ),
    ],
    images: const <ImageElement>[
      ImageElement(
        id: 'img_in',
        assetId: '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        x: 60,
        y: 170,
        widthPt: 60,
        heightPt: 40,
        rotationRad: 0.0,
      ),
    ],
  );

  const polygon = <Offset>[
    Offset(20, 20),
    Offset(200, 20),
    Offset(200, 230),
    Offset(20, 230),
  ];

  group('LassoEngine', () {
    test('selects mixed elements inside polygon while excluding outside elements', () {
      final sel = engine.select(
        pageId: 'p1',
        content: sampleContent,
        polygonPt: polygon,
      );
      expect(sel, isNotNull);
      expect(sel!.strokeIds, containsAll(<String>['s_in', 'h_in']));
      expect(sel.strokeIds, isNot(contains('s_out')));
      expect(sel.shapeIds, equals(<String>{'sh_in'}));
      expect(sel.textBoxIds, equals(<String>{'t_in'}));
      expect(sel.imageIds, equals(<String>{'img_in'}));
      expect(sel.totalCount, 5);
    });

    test('translate, scale, recolor, duplicate, and delete behave accurately', () {
      final sel = engine.select(
        pageId: 'p1',
        content: sampleContent,
        polygonPt: polygon,
      )!;

      final (moved, movedSel) =
          engine.translate(sampleContent, sel, const Offset(15, 25));
      expect(moved.strokes.first.points.first.offset, const Offset(55, 65));
      expect(moved.strokes[2].points.first.offset, const Offset(300, 300));
      expect(movedSel.boundsPt.topLeft, isNot(equals(sel.boundsPt.topLeft)));

      final (scaled, _) = engine.scale(
        moved,
        movedSel,
        anchorPt: movedSel.boundsPt.topLeft,
        scaleFactor: 1.5,
      );
      expect(scaled.images.first.widthPt, closeTo(90.0, 1e-6));
      expect(scaled.images.first.heightPt, closeTo(60.0, 1e-6));

      final recolored = engine.recolor(sampleContent, sel, 0xFFDC2626);
      expect(recolored.strokes[0].colorArgb, 0xFFDC2626);
      // Preserves highlighter translucency when given an opaque color.
      expect(recolored.strokes[1].colorArgb, 0x73DC2626);
      expect(recolored.shapes.first.colorArgb, 0xFFDC2626);
      expect(recolored.textBoxes.first.colorArgb, 0xFFDC2626);
      expect(recolored.images.first, sampleContent.images.first);

      var counter = 0;
      final (duplicated, dupSel) = engine.duplicate(
        sampleContent,
        sel,
        nextId: () => 'dup_${++counter}',
        offsetPt: const Offset(20, 20),
        pageSizePt: const Size(595, 842),
      );
      expect(duplicated.strokes, hasLength(5));
      expect(duplicated.shapes, hasLength(2));
      expect(duplicated.textBoxes, hasLength(2));
      expect(duplicated.images, hasLength(2));
      expect(dupSel.totalCount, 5);
      expect(dupSel.strokeIds.intersection(sel.strokeIds), isEmpty);

      final deleted = engine.delete(sampleContent, sel);
      expect(deleted.strokes.map((s) => s.id), <String>['s_out']);
      expect(deleted.shapes, isEmpty);
      expect(deleted.textBoxes, isEmpty);
      expect(deleted.images, isEmpty);
    });
  });

  group('EditorController single-page Lasso scoping', () {
    test('lasso actions affect only target page and undo/redo cleanly', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final controller = container.read(editorControllerProvider.notifier);
      controller.addBlankPage();
      final pages = container.read(editorControllerProvider).pages;
      final p1 = pages[0].pageId;
      final p2 = pages[1].pageId;

      final content1 = PageContent(
        strokes: <Stroke>[_stroke('a', const Offset(50, 50), const Offset(90, 80))],
      );
      final content2 = PageContent(
        strokes: <Stroke>[_stroke('b', const Offset(50, 50), const Offset(90, 80))],
      );
      final seeded = ReplacePageContentCommand(
        pageId: p2,
        before: PageContent.empty(),
        after: content2,
      ).apply(
        ReplacePageContentCommand(
          pageId: p1,
          before: PageContent.empty(),
          after: content1,
        ).apply(pages),
      );
      // Seed through controller state using addBlankPage-independent test via lasso after drawing.
      expect(seeded.length, 2);

      controller.selectTool(ToolType.pen);
      controller.beginPointerStroke(
        pageId: p1,
        pagePointPt: const Offset(50, 50),
        kind: PointerDeviceKind.stylus,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 0,
      );
      controller.updatePointerStroke(
        pagePointPt: const Offset(90, 80),
        kind: PointerDeviceKind.stylus,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 16,
      );
      controller.endPointerStroke();

      controller.beginPointerStroke(
        pageId: p2,
        pagePointPt: const Offset(50, 50),
        kind: PointerDeviceKind.stylus,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 32,
      );
      controller.updatePointerStroke(
        pagePointPt: const Offset(90, 80),
        kind: PointerDeviceKind.stylus,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 48,
      );
      controller.endPointerStroke();

      controller.selectTool(ToolType.lasso);
      controller.beginLassoPath(p1, const Offset(20, 20));
      controller.updateLassoPath(const Offset(120, 20));
      controller.updateLassoPath(const Offset(120, 120));
      controller.updateLassoPath(const Offset(20, 120));
      controller.endLassoPath();

      expect(container.read(editorControllerProvider).lassoSelection?.pageId, p1);
      expect(container.read(editorControllerProvider).lassoSelection?.totalCount, 1);

      controller.deleteLassoSelection();
      final afterDelete = container.read(editorControllerProvider).pages;
      expect(afterDelete[0].content.strokes, isEmpty);
      expect(afterDelete[1].content.strokes, hasLength(1));

      controller.undo();
      expect(container.read(editorControllerProvider).pages[0].content.strokes, hasLength(1));
      controller.redo();
      expect(container.read(editorControllerProvider).pages[0].content.strokes, isEmpty);
    });
  });
}

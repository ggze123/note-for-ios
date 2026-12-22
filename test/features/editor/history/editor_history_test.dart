import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/features/editor/history/editor_history.dart';

Stroke _makeStroke(String id, {double x = 10, double y = 20}) {
  return Stroke(
    id: id,
    toolType: ToolType.pen,
    penKind: PenKind.fountain,
    colorArgb: 0xFF111111,
    baseWidthPt: 2.0,
    points: <StrokePoint>[
      StrokePoint(
        x: x,
        y: y,
        pressure: 0.5,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 1000,
      ),
      StrokePoint(
        x: x + 15,
        y: y + 10,
        pressure: 0.6,
        tilt: 0.0,
        orientation: 0.0,
        timestampMs: 1016,
      ),
    ],
  );
}

EditorPageState _makePage(
  String pageId, {
  List<Stroke> strokes = const <Stroke>[],
  int contentRevision = 1,
}) {
  return EditorPageState(
    pageId: pageId,
    sizePt: PageSizePt.a4Portrait,
    template: PaperTemplate.blank,
    content: PageContent(strokes: strokes),
    contentRevision: contentRevision,
  );
}

void main() {
  group('AddStrokeCommand & HistoryStack', () {
    test('execute, undo, then redo restores exact strokes and strictly increases contentRevision', () {
      final history = HistoryStack();
      final stroke1 = _makeStroke('s1');
      final stroke2 = _makeStroke('s2', x: 40, y: 50);

      var pages = <EditorPageState>[
        _makePage('p1', strokes: <Stroke>[stroke1], contentRevision: 3),
        _makePage('p2', contentRevision: 7),
      ];

      pages = history.execute(
        AddStrokeCommand(pageId: 'p1', stroke: stroke2),
        pages,
      );

      expect(pages[0].content.strokes, <Stroke>[stroke1, stroke2]);
      expect(pages[0].contentRevision, 4);
      expect(pages[1].contentRevision, 7);
      expect(history.canUndo, isTrue);
      expect(history.canRedo, isFalse);
      expect(history.undoCount, 1);
      expect(history.redoCount, 0);

      final afterUndo = history.undo(pages);
      expect(afterUndo, isNotNull);
      pages = afterUndo!;
      expect(pages[0].content.strokes, <Stroke>[stroke1]);
      expect(pages[0].contentRevision, 5);
      expect(pages[1].contentRevision, 7);
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isTrue);
      expect(history.undoCount, 0);
      expect(history.redoCount, 1);

      final afterRedo = history.redo(pages);
      expect(afterRedo, isNotNull);
      pages = afterRedo!;
      expect(pages[0].content.strokes, <Stroke>[stroke1, stroke2]);
      expect(pages[0].contentRevision, 6);
      expect(pages[1].contentRevision, 7);
      expect(history.canUndo, isTrue);
      expect(history.canRedo, isFalse);
    });

    test('AddStrokeCommand.revert removes only the last matching stroke id', () {
      final strokeA1 = _makeStroke('dup', x: 10, y: 10);
      final strokeA2 = _makeStroke('dup', x: 30, y: 30);
      final command = AddStrokeCommand(pageId: 'p1', stroke: strokeA2);
      final pages = <EditorPageState>[
        _makePage('p1', strokes: <Stroke>[strokeA1, strokeA2], contentRevision: 2),
      ];

      final reverted = command.revert(pages);
      expect(reverted[0].content.strokes, <Stroke>[strokeA1]);
      expect(reverted[0].contentRevision, 3);
    });
  });

  group('ReplacePageContentCommand', () {
    test('reverts eraser output cleanly on undo and reapplies on redo while incrementing contentRevision', () {
      final history = HistoryStack();
      final stroke1 = _makeStroke('s1');
      final stroke2 = _makeStroke('s2', x: 50, y: 50);
      final before = PageContent(strokes: <Stroke>[stroke1, stroke2]);
      final after = PageContent(strokes: <Stroke>[stroke1]);

      var pages = <EditorPageState>[
        _makePage('p1', strokes: before.strokes, contentRevision: 10),
      ];

      pages = history.execute(
        ReplacePageContentCommand(
          pageId: 'p1',
          before: before,
          after: after,
        ),
        pages,
      );
      expect(pages[0].content, after);
      expect(pages[0].contentRevision, 11);

      pages = history.undo(pages)!;
      expect(pages[0].content, before);
      expect(pages[0].contentRevision, 12);

      pages = history.redo(pages)!;
      expect(pages[0].content, after);
      expect(pages[0].contentRevision, 13);
    });
  });

  group('AddPageCommand', () {
    test('inserts at insertIndex and removes cleanly on undo', () {
      final history = HistoryStack();
      final p1 = _makePage('p1');
      final p3 = _makePage('p3');
      final inserted = _makePage('p2');

      var pages = <EditorPageState>[p1, p3];
      pages = history.execute(
        AddPageCommand(page: inserted, insertIndex: 1),
        pages,
      );

      expect(pages.map((p) => p.pageId).toList(), <String>['p1', 'p2', 'p3']);

      pages = history.undo(pages)!;
      expect(pages.map((p) => p.pageId).toList(), <String>['p1', 'p3']);

      pages = history.redo(pages)!;
      expect(pages.map((p) => p.pageId).toList(), <String>['p1', 'p2', 'p3']);
    });

    test('clamps out-of-bounds insertIndex safely into [0, pages.length]', () {
      final p1 = _makePage('p1');
      final pStart = _makePage('p-start');
      final pEnd = _makePage('p-end');

      final atStart = AddPageCommand(page: pStart, insertIndex: -5).apply(<EditorPageState>[p1]);
      expect(atStart.map((p) => p.pageId).toList(), <String>['p-start', 'p1']);

      final atEnd = AddPageCommand(page: pEnd, insertIndex: 99).apply(<EditorPageState>[p1]);
      expect(atEnd.map((p) => p.pageId).toList(), <String>['p1', 'p-end']);
    });
  });

  group('HistoryStack behavior & bounds', () {
    test('executing a new command after undo clears redo stack', () {
      final history = HistoryStack();
      var pages = <EditorPageState>[_makePage('p1')];

      pages = history.execute(
        AddStrokeCommand(pageId: 'p1', stroke: _makeStroke('s1')),
        pages,
      );
      pages = history.execute(
        AddStrokeCommand(pageId: 'p1', stroke: _makeStroke('s2')),
        pages,
      );

      pages = history.undo(pages)!;
      expect(history.canRedo, isTrue);
      expect(history.redoCount, 1);

      pages = history.execute(
        AddStrokeCommand(pageId: 'p1', stroke: _makeStroke('s3')),
        pages,
      );
      expect(history.canRedo, isFalse);
      expect(history.redoCount, 0);
      expect(history.undoCount, 2);
      expect(pages[0].content.strokes.map((s) => s.id).toList(), <String>['s1', 's3']);
    });

    test('calling undo or redo when empty returns null', () {
      final history = HistoryStack();
      final pages = <EditorPageState>[_makePage('p1')];

      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);
      expect(history.undo(pages), isNull);
      expect(history.redo(pages), isNull);
    });

    test('executing 120 commands with maxDepth: 100 caps undoCount at 100 and drops oldest 20', () {
      final history = HistoryStack(maxDepth: 100);
      expect(history.maxDepth, 100);

      var pages = <EditorPageState>[_makePage('p1')];
      for (var i = 1; i <= 120; i++) {
        pages = history.execute(
          AddStrokeCommand(pageId: 'p1', stroke: _makeStroke('s$i')),
          pages,
        );
      }

      expect(history.undoCount, 100);
      expect(pages[0].content.strokes.length, 120);

      for (var i = 0; i < 100; i++) {
        final next = history.undo(pages);
        expect(next, isNotNull);
        pages = next!;
      }

      expect(history.undoCount, 0);
      expect(history.canUndo, isFalse);
      expect(history.redoCount, 100);
      expect(
        pages[0].content.strokes.map((s) => s.id).toList(),
        List<String>.generate(20, (index) => 's${index + 1}'),
      );
    });

    test('returns unmodifiable lists, supports clear(), and asserts maxDepth >= 1', () {
      final history = HistoryStack();
      final initial = <EditorPageState>[_makePage('p1')];

      final afterExecute = history.execute(
        AddStrokeCommand(pageId: 'p1', stroke: _makeStroke('s1')),
        initial,
      );
      expect(
        () => afterExecute.add(_makePage('p2')),
        throwsUnsupportedError,
      );

      final afterUndo = history.undo(afterExecute)!;
      expect(
        () => afterUndo.add(_makePage('p2')),
        throwsUnsupportedError,
      );

      final afterRedo = history.redo(afterUndo)!;
      expect(
        () => afterRedo.add(_makePage('p2')),
        throwsUnsupportedError,
      );

      history.clear();
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);
      expect(history.undoCount, 0);
      expect(history.redoCount, 0);

      expect(() => HistoryStack(maxDepth: 0), throwsAssertionError);
    });
  });
}

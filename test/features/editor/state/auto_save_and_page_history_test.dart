import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/features/editor/history/editor_history.dart';
import 'package:noteeiei/features/editor/state/auto_save_coordinator.dart';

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

PageContent _contentWithStrokes(List<String> strokeIds) {
  return PageContent(
    strokes: strokeIds
        .asMap()
        .entries
        .map((entry) => _makeStroke(entry.value, x: 10.0 * (entry.key + 1)))
        .toList(growable: false),
  );
}

EditorPageState _makePage(
  String pageId, {
  List<String> strokeIds = const <String>[],
  int contentRevision = 1,
}) {
  return EditorPageState(
    pageId: pageId,
    sizePt: PageSizePt.a4Portrait,
    template: PaperTemplate.blank,
    content: _contentWithStrokes(strokeIds),
    contentRevision: contentRevision,
  );
}

void main() {
  group('AutoSaveCoordinator', () {
    test('coalesces 5 rapid markDirty calls within debounce window into 1 save with latest content (default 500ms)', () async {
      final saves = <(String, String, PageContent)>[];
      final coordinator = AutoSaveCoordinator(
        onSave: (notebookId, pageId, content) async {
          saves.add((notebookId, pageId, content));
        },
      );
      addTearDown(coordinator.dispose);

      for (var i = 1; i <= 5; i++) {
        coordinator.markDirty(
          notebookId: 'nb-1',
          pageId: 'p-1',
          content: _contentWithStrokes(<String>['s$i']),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      expect(coordinator.hasPendingWrites, isTrue);
      // 5 * 20ms = 100ms elapsed; default 500ms debounce from the 5th edit has not fired yet.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(saves, isEmpty);

      // Wait past the 500ms debounce window from the last edit.
      await Future<void>.delayed(const Duration(milliseconds: 520));
      expect(saves, hasLength(1));
      expect(saves.single.$1, 'nb-1');
      expect(saves.single.$2, 'p-1');
      expect(
        saves.single.$3.strokes.map((s) => s.id).toList(),
        <String>['s5'],
      );
      expect(coordinator.hasPendingWrites, isFalse);
    });

    test('flushNow persists immediately before debounce elapses and clears hasPendingWrites', () async {
      final saves = <(String, String, PageContent)>[];
      final coordinator = AutoSaveCoordinator(
        debounceDuration: const Duration(milliseconds: 500),
        onSave: (notebookId, pageId, content) async {
          saves.add((notebookId, pageId, content));
        },
      );
      addTearDown(coordinator.dispose);

      final expected = _contentWithStrokes(<String>['s1', 's2']);
      coordinator.markDirty(
        notebookId: 'nb-1',
        pageId: 'p-1',
        content: expected,
      );
      expect(coordinator.hasPendingWrites, isTrue);

      await coordinator.flushNow();

      expect(saves, hasLength(1));
      expect(saves.single.$3, expected);
      expect(coordinator.hasPendingWrites, isFalse);

      // Debounce timer was cancelled by flushNow, so waiting past 500ms triggers no duplicate write.
      await Future<void>.delayed(const Duration(milliseconds: 560));
      expect(saves, hasLength(1));
    });

    test('dispose cancels pending timer and ignores future markDirty calls', () async {
      final saves = <String>[];
      final coordinator = AutoSaveCoordinator(
        debounceDuration: const Duration(milliseconds: 40),
        onSave: (notebookId, pageId, content) async {
          saves.add(pageId);
        },
      );

      coordinator.markDirty(
        notebookId: 'nb-1',
        pageId: 'p-1',
        content: _contentWithStrokes(<String>['s1']),
      );
      coordinator.dispose();

      // Subsequent markDirty calls after dispose are ignored.
      coordinator.markDirty(
        notebookId: 'nb-1',
        pageId: 'p-2',
        content: _contentWithStrokes(<String>['s2']),
      );

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(saves, isEmpty);
    });

    test('concurrent flushNow calls serialize in order without overlap and drain mid-flush edits', () async {
      var activeSaves = 0;
      var maxConcurrentSaves = 0;
      final savedOrder = <String>[];
      final firstSaveStarted = Completer<void>();
      final releaseFirstSave = Completer<void>();

      final coordinator = AutoSaveCoordinator(
        debounceDuration: const Duration(milliseconds: 40),
        onSave: (notebookId, pageId, content) async {
          activeSaves++;
          if (activeSaves > maxConcurrentSaves) {
            maxConcurrentSaves = activeSaves;
          }
          final marker = content.strokes.single.id;
          if (marker == 'v1') {
            firstSaveStarted.complete();
            await releaseFirstSave.future;
          }
          savedOrder.add('$pageId:$marker');
          activeSaves--;
        },
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty(
        notebookId: 'nb-1',
        pageId: 'p-1',
        content: _contentWithStrokes(<String>['v1']),
      );

      final flush1 = coordinator.flushNow();
      await firstSaveStarted.future;

      // Mark a newer edit on the same page while the first save is in flight.
      coordinator.markDirty(
        notebookId: 'nb-1',
        pageId: 'p-1',
        content: _contentWithStrokes(<String>['v2']),
      );
      final flush2 = coordinator.flushNow();

      // Second save must not start until first save finishes.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(savedOrder, isEmpty);
      expect(maxConcurrentSaves, 1);

      releaseFirstSave.complete();
      await Future.wait(<Future<void>>[flush1, flush2]);

      expect(maxConcurrentSaves, 1);
      expect(savedOrder, <String>['p-1:v1', 'p-1:v2']);
      expect(coordinator.hasPendingWrites, isFalse);
    });

    test('onSave failure invokes onError, retains unsuperseded entry for retry, and keeps flush chain healthy', () async {
      final errors = <Object>[];
      final savedIds = <String>[];
      var shouldFail = true;

      final coordinator = AutoSaveCoordinator(
        debounceDuration: const Duration(milliseconds: 500),
        onSave: (notebookId, pageId, content) async {
          if (shouldFail) {
            throw StateError('disk full');
          }
          savedIds.add('$pageId:${content.strokes.single.id}');
        },
        onError: (error, stackTrace) {
          errors.add(error);
        },
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty(
        notebookId: 'nb-1',
        pageId: 'p-1',
        content: _contentWithStrokes(<String>['s1']),
      );

      await coordinator.flushNow();

      expect(errors, hasLength(1));
      expect(errors.single, isA<StateError>());
      expect(coordinator.hasPendingWrites, isTrue);
      expect(savedIds, isEmpty);

      // Recovery on subsequent flushNow().
      shouldFail = false;
      await coordinator.flushNow();

      expect(coordinator.hasPendingWrites, isFalse);
      expect(savedIds, <String>['p-1:s1']);
    });

    test('failing onSave does not overwrite newer markDirty snapshot arrived mid-flush', () async {
      final errors = <Object>[];
      final savedIds = <String>[];
      final failStarted = Completer<void>();
      final releaseFailure = Completer<void>();
      var failFirst = true;

      final coordinator = AutoSaveCoordinator(
        debounceDuration: const Duration(milliseconds: 500),
        onSave: (notebookId, pageId, content) async {
          final id = content.strokes.single.id;
          if (failFirst && id == 'stale') {
            failFirst = false;
            failStarted.complete();
            await releaseFailure.future;
            throw StateError('transient write error');
          }
          savedIds.add(id);
        },
        onError: (error, stackTrace) {
          errors.add(error);
        },
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty(
        notebookId: 'nb-1',
        pageId: 'p-1',
        content: _contentWithStrokes(<String>['stale']),
      );
      final failedFlush = coordinator.flushNow();
      await failStarted.future;

      // Newer edit arrives before the failing write finishes.
      coordinator.markDirty(
        notebookId: 'nb-1',
        pageId: 'p-1',
        content: _contentWithStrokes(<String>['newer']),
      );
      releaseFailure.complete();
      await failedFlush;

      expect(errors, hasLength(1));
      expect(coordinator.hasPendingWrites, isTrue);

      await coordinator.flushNow();
      expect(savedIds, <String>['newer']);
      expect(coordinator.hasPendingWrites, isFalse);
    });

    test('multi-page flush isolates failures per page and retries only the failed page', () async {
      final saved = <String>[];
      final errors = <Object>[];
      var failP1 = true;

      final coordinator = AutoSaveCoordinator(
        debounceDuration: const Duration(milliseconds: 500),
        onSave: (notebookId, pageId, content) async {
          if (failP1 && pageId == 'p-1') {
            throw StateError('p1 failed');
          }
          saved.add(pageId);
        },
        onError: (error, _) => errors.add(error),
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty(
        notebookId: 'nb-1',
        pageId: 'p-1',
        content: _contentWithStrokes(<String>['s1']),
      );
      coordinator.markDirty(
        notebookId: 'nb-1',
        pageId: 'p-2',
        content: _contentWithStrokes(<String>['s2']),
      );

      await coordinator.flushNow();
      expect(errors, hasLength(1));
      expect(saved, <String>['p-2']);
      expect(coordinator.hasPendingWrites, isTrue);

      failP1 = false;
      await coordinator.flushNow();
      expect(saved, <String>['p-2', 'p-1']);
      expect(coordinator.hasPendingWrites, isFalse);
    });
  });

  group('Page History Commands', () {
    test('DuplicatePageCommand inserts right after sourcePageId and round-trips through HistoryStack', () {
      final history = HistoryStack();
      final p1 = _makePage('p1', strokeIds: <String>['s1']);
      final p2 = _makePage('p2', strokeIds: <String>['s2']);
      final p1Copy = _makePage('p1-copy', strokeIds: <String>['s1']);

      var pages = <EditorPageState>[p1, p2];
      pages = history.execute(
        DuplicatePageCommand(sourcePageId: 'p1', duplicatedPage: p1Copy),
        pages,
      );

      expect(
        pages.map((p) => p.pageId).toList(),
        <String>['p1', 'p1-copy', 'p2'],
      );
      expect(() => pages.add(_makePage('extra')), throwsUnsupportedError);

      pages = history.undo(pages)!;
      expect(pages.map((p) => p.pageId).toList(), <String>['p1', 'p2']);

      pages = history.redo(pages)!;
      expect(
        pages.map((p) => p.pageId).toList(),
        <String>['p1', 'p1-copy', 'p2'],
      );
    });

    test('DuplicatePageCommand appends when sourcePageId missing and guards last-page on revert', () {
      final p1 = _makePage('p1');
      final pCopy = _makePage('p-copy');
      final cmd = DuplicatePageCommand(
        sourcePageId: 'missing',
        duplicatedPage: pCopy,
      );

      final applied = cmd.apply(<EditorPageState>[p1]);
      expect(applied.map((p) => p.pageId).toList(), <String>['p1', 'p-copy']);

      final singlePageRevert = cmd.revert(<EditorPageState>[pCopy]);
      expect(singlePageRevert.map((p) => p.pageId).toList(), <String>['p-copy']);
    });

    test('DeletePageCommand removes page, restores at removedIndex on undo, and guards last page', () {
      final history = HistoryStack();
      final p1 = _makePage('p1');
      final p2 = _makePage('p2', strokeIds: <String>['s2']);
      final p3 = _makePage('p3');

      var pages = <EditorPageState>[p1, p2, p3];
      pages = history.execute(
        DeletePageCommand(page: p2, removedIndex: 1),
        pages,
      );
      expect(pages.map((p) => p.pageId).toList(), <String>['p1', 'p3']);

      pages = history.undo(pages)!;
      expect(pages.map((p) => p.pageId).toList(), <String>['p1', 'p2', 'p3']);
      expect(pages[1].content.strokes.single.id, 's2');

      pages = history.redo(pages)!;
      expect(pages.map((p) => p.pageId).toList(), <String>['p1', 'p3']);

      // Last-page guard: deleting when only 1 page remains is a no-op.
      final single = <EditorPageState>[p1];
      final guarded = DeletePageCommand(page: p1, removedIndex: 0).apply(single);
      expect(guarded.map((p) => p.pageId).toList(), <String>['p1']);
      expect(() => guarded.add(p2), throwsUnsupportedError);
    });

    test('ReorderPagesCommand round-trips through HistoryStack, snapshots input lists, and rejects invalid permutations', () {
      final history = HistoryStack();
      final p1 = _makePage('p1');
      final p2 = _makePage('p2');
      final p3 = _makePage('p3');

      final beforeInput = <String>['p1', 'p2', 'p3'];
      final afterInput = <String>['p3', 'p1', 'p2'];
      final cmd = ReorderPagesCommand(
        beforeOrder: beforeInput,
        afterOrder: afterInput,
      );

      // Mutating caller lists must not affect the command.
      beforeInput.clear();
      afterInput[0] = 'tampered';
      expect(cmd.beforeOrder, <String>['p1', 'p2', 'p3']);
      expect(cmd.afterOrder, <String>['p3', 'p1', 'p2']);

      var pages = <EditorPageState>[p1, p2, p3];
      pages = history.execute(cmd, pages);
      expect(pages.map((p) => p.pageId).toList(), <String>['p3', 'p1', 'p2']);

      pages = history.undo(pages)!;
      expect(pages.map((p) => p.pageId).toList(), <String>['p1', 'p2', 'p3']);

      pages = history.redo(pages)!;
      expect(pages.map((p) => p.pageId).toList(), <String>['p3', 'p1', 'p2']);

      // Invalid permutation safety: wrong length, unknown ID, or duplicate ID returns pages unchanged.
      final badLength = ReorderPagesCommand(
        beforeOrder: const <String>['p1', 'p2', 'p3'],
        afterOrder: const <String>['p1', 'p2'],
      ).apply(<EditorPageState>[p1, p2, p3]);
      expect(badLength.map((p) => p.pageId).toList(), <String>['p1', 'p2', 'p3']);

      final badDuplicate = ReorderPagesCommand(
        beforeOrder: const <String>['p1', 'p2', 'p3'],
        afterOrder: const <String>['p1', 'p1', 'p3'],
      ).apply(<EditorPageState>[p1, p2, p3]);
      expect(
        badDuplicate.map((p) => p.pageId).toList(),
        <String>['p1', 'p2', 'p3'],
      );

      final badUnknown = ReorderPagesCommand(
        beforeOrder: const <String>['p1', 'p2', 'p3'],
        afterOrder: const <String>['p1', 'p2', 'missing'],
      ).apply(<EditorPageState>[p1, p2, p3]);
      expect(
        badUnknown.map((p) => p.pageId).toList(),
        <String>['p1', 'p2', 'p3'],
      );
    });
  });
}

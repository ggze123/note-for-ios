import '../../../core/models/page_elements.dart';

/// Reversible state transition over the ordered list of editor pages.
abstract class EditorCommand {
  /// Applies this command to [pages] and returns an unmodifiable updated list.
  List<EditorPageState> apply(List<EditorPageState> pages);

  /// Reverts this command against [pages] and returns an unmodifiable updated list.
  List<EditorPageState> revert(List<EditorPageState> pages);
}

List<EditorPageState> _mapPageById(
  List<EditorPageState> pages,
  String pageId,
  EditorPageState Function(EditorPageState page) transform,
) {
  final index = pages.indexWhere((page) => page.pageId == pageId);
  if (index == -1) {
    return List<EditorPageState>.unmodifiable(pages);
  }
  final next = List<EditorPageState>.of(pages);
  next[index] = transform(next[index]);
  return List<EditorPageState>.unmodifiable(next);
}

List<EditorPageState> _removePageById(
  List<EditorPageState> pages,
  String pageId, {
  bool guardLastPage = false,
}) {
  if (guardLastPage && pages.length <= 1) {
    return List<EditorPageState>.unmodifiable(pages);
  }
  final removeIndex = pages.indexWhere((candidate) => candidate.pageId == pageId);
  if (removeIndex == -1) {
    return List<EditorPageState>.unmodifiable(pages);
  }
  final next = List<EditorPageState>.of(pages)..removeAt(removeIndex);
  return List<EditorPageState>.unmodifiable(next);
}

/// Command that appends a single [stroke] to a target page.
class AddStrokeCommand implements EditorCommand {
  const AddStrokeCommand({
    required this.pageId,
    required this.stroke,
  });

  final String pageId;
  final Stroke stroke;

  @override
  List<EditorPageState> apply(List<EditorPageState> pages) {
    return _mapPageById(pages, pageId, (page) {
      final updatedStrokes = List<Stroke>.of(page.content.strokes)..add(stroke);
      return page.copyWith(
        content: page.content.copyWith(strokes: updatedStrokes),
        contentRevision: page.contentRevision + 1,
      );
    });
  }

  @override
  List<EditorPageState> revert(List<EditorPageState> pages) {
    return _mapPageById(pages, pageId, (page) {
      final removeIndex = page.content.strokes.lastIndexWhere(
        (candidate) => candidate.id == stroke.id,
      );
      if (removeIndex == -1) {
        return page;
      }
      final updatedStrokes = List<Stroke>.of(page.content.strokes)
        ..removeAt(removeIndex);
      return page.copyWith(
        content: page.content.copyWith(strokes: updatedStrokes),
        contentRevision: page.contentRevision + 1,
      );
    });
  }
}

/// Command that appends a single [shape] to a target page.
class AddShapeCommand implements EditorCommand {
  const AddShapeCommand({
    required this.pageId,
    required this.shape,
  });

  final String pageId;
  final ShapeElement shape;

  @override
  List<EditorPageState> apply(List<EditorPageState> pages) {
    return _mapPageById(pages, pageId, (page) {
      final updatedShapes = List<ShapeElement>.of(page.content.shapes)
        ..add(shape);
      return page.copyWith(
        content: page.content.copyWith(shapes: updatedShapes),
        contentRevision: page.contentRevision + 1,
      );
    });
  }

  @override
  List<EditorPageState> revert(List<EditorPageState> pages) {
    return _mapPageById(pages, pageId, (page) {
      final removeIndex = page.content.shapes.lastIndexWhere(
        (candidate) => candidate.id == shape.id,
      );
      if (removeIndex == -1) {
        return page;
      }
      final updatedShapes = List<ShapeElement>.of(page.content.shapes)
        ..removeAt(removeIndex);
      return page.copyWith(
        content: page.content.copyWith(shapes: updatedShapes),
        contentRevision: page.contentRevision + 1,
      );
    });
  }
}

/// Command that replaces the full [PageContent] of a target page.
class ReplacePageContentCommand implements EditorCommand {
  const ReplacePageContentCommand({
    required this.pageId,
    required this.before,
    required this.after,
  });

  final String pageId;
  final PageContent before;
  final PageContent after;

  @override
  List<EditorPageState> apply(List<EditorPageState> pages) {
    return _replaceContent(pages, after);
  }

  @override
  List<EditorPageState> revert(List<EditorPageState> pages) {
    return _replaceContent(pages, before);
  }

  List<EditorPageState> _replaceContent(
    List<EditorPageState> pages,
    PageContent nextContent,
  ) {
    return _mapPageById(pages, pageId, (page) {
      return page.copyWith(
        content: nextContent,
        contentRevision: page.contentRevision + 1,
      );
    });
  }
}

/// Command that inserts a page at [insertIndex] (clamped to `[0, pages.length]`).
class AddPageCommand implements EditorCommand {
  const AddPageCommand({
    required this.page,
    required this.insertIndex,
  });

  final EditorPageState page;
  final int insertIndex;

  @override
  List<EditorPageState> apply(List<EditorPageState> pages) {
    final targetIndex = insertIndex.clamp(0, pages.length);
    final next = List<EditorPageState>.of(pages)..insert(targetIndex, page);
    return List<EditorPageState>.unmodifiable(next);
  }

  @override
  List<EditorPageState> revert(List<EditorPageState> pages) {
    return _removePageById(pages, page.pageId);
  }
}

/// Command that inserts [duplicatedPage] immediately after [sourcePageId].
class DuplicatePageCommand implements EditorCommand {
  const DuplicatePageCommand({
    required this.sourcePageId,
    required this.duplicatedPage,
  });

  final String sourcePageId;
  final EditorPageState duplicatedPage;

  @override
  List<EditorPageState> apply(List<EditorPageState> pages) {
    final sourceIndex = pages.indexWhere(
      (candidate) => candidate.pageId == sourcePageId,
    );
    final targetIndex = sourceIndex == -1 ? pages.length : sourceIndex + 1;
    final next = List<EditorPageState>.of(pages)
      ..insert(targetIndex, duplicatedPage);
    return List<EditorPageState>.unmodifiable(next);
  }

  @override
  List<EditorPageState> revert(List<EditorPageState> pages) {
    return _removePageById(
      pages,
      duplicatedPage.pageId,
      guardLastPage: true,
    );
  }
}

/// Command that removes [page] from the notebook while enforcing a 1-page minimum.
class DeletePageCommand implements EditorCommand {
  const DeletePageCommand({
    required this.page,
    required this.removedIndex,
  });

  final EditorPageState page;
  final int removedIndex;

  @override
  List<EditorPageState> apply(List<EditorPageState> pages) {
    return _removePageById(
      pages,
      page.pageId,
      guardLastPage: true,
    );
  }

  @override
  List<EditorPageState> revert(List<EditorPageState> pages) {
    final alreadyPresent = pages.any(
      (candidate) => candidate.pageId == page.pageId,
    );
    if (alreadyPresent) {
      return List<EditorPageState>.unmodifiable(pages);
    }
    final targetIndex = removedIndex.clamp(0, pages.length);
    final next = List<EditorPageState>.of(pages)..insert(targetIndex, page);
    return List<EditorPageState>.unmodifiable(next);
  }
}

/// Command that reorders pages according to exact page-ID permutations.
class ReorderPagesCommand implements EditorCommand {
  ReorderPagesCommand({
    required List<String> beforeOrder,
    required List<String> afterOrder,
  })  : beforeOrder = List<String>.unmodifiable(beforeOrder),
        afterOrder = List<String>.unmodifiable(afterOrder);

  final List<String> beforeOrder;
  final List<String> afterOrder;

  @override
  List<EditorPageState> apply(List<EditorPageState> pages) {
    return _reorderPages(pages, afterOrder);
  }

  @override
  List<EditorPageState> revert(List<EditorPageState> pages) {
    return _reorderPages(pages, beforeOrder);
  }

  List<EditorPageState> _reorderPages(
    List<EditorPageState> pages,
    List<String> targetOrder,
  ) {
    if (targetOrder.length != pages.length) {
      return List<EditorPageState>.unmodifiable(pages);
    }
    final byId = <String, EditorPageState>{
      for (final page in pages) page.pageId: page,
    };
    if (byId.length != pages.length) {
      return List<EditorPageState>.unmodifiable(pages);
    }
    final reordered = <EditorPageState>[];
    final seen = <String>{};
    for (final pageId in targetOrder) {
      final page = byId[pageId];
      if (page == null || !seen.add(pageId)) {
        return List<EditorPageState>.unmodifiable(pages);
      }
      reordered.add(page);
    }
    return List<EditorPageState>.unmodifiable(reordered);
  }
}

/// Bounded undo/redo command history manager.
class HistoryStack {
  HistoryStack({this.maxDepth = 100}) : assert(maxDepth >= 1);

  final int maxDepth;
  final List<EditorCommand> _undoStack = <EditorCommand>[];
  final List<EditorCommand> _redoStack = <EditorCommand>[];

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  int get undoCount => _undoStack.length;
  int get redoCount => _redoStack.length;

  /// Applies [command] to [pages], records it for undo, and clears redo history.
  List<EditorPageState> execute(
    EditorCommand command,
    List<EditorPageState> pages,
  ) {
    final updated = List<EditorPageState>.unmodifiable(command.apply(pages));
    _undoStack.add(command);
    if (_undoStack.length > maxDepth) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    return updated;
  }

  /// Reverts the most recent command, or returns `null` when [canUndo] is false.
  List<EditorPageState>? undo(List<EditorPageState> pages) {
    return _step(
      source: _undoStack,
      destination: _redoStack,
      transition: (command) => command.revert(pages),
    );
  }

  /// Reapplies the most recently undone command, or returns `null` when [canRedo] is false.
  List<EditorPageState>? redo(List<EditorPageState> pages) {
    return _step(
      source: _redoStack,
      destination: _undoStack,
      transition: (command) => command.apply(pages),
    );
  }

  /// Clears all recorded undo and redo commands.
  void clear() {
    _undoStack.clear();
    _redoStack.clear();
  }

  List<EditorPageState>? _step({
    required List<EditorCommand> source,
    required List<EditorCommand> destination,
    required List<EditorPageState> Function(EditorCommand command) transition,
  }) {
    if (source.isEmpty) {
      return null;
    }
    final command = source.last;
    final updated = List<EditorPageState>.unmodifiable(transition(command));
    source.removeLast();
    destination.add(command);
    return updated;
  }
}

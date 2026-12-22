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
    final removeIndex = pages.indexWhere(
      (candidate) => candidate.pageId == page.pageId,
    );
    if (removeIndex == -1) {
      return List<EditorPageState>.unmodifiable(pages);
    }
    final next = List<EditorPageState>.of(pages)..removeAt(removeIndex);
    return List<EditorPageState>.unmodifiable(next);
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

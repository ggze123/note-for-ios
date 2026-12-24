import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/geometry/page_coordinate_transform.dart';
import '../../../core/models/page_elements.dart';
import '../../../core/storage/storage_providers.dart';
import '../../library/data/library_repository.dart';
import '../../library/models/library_models.dart';
import '../history/editor_history.dart';
import '../ink/adaptive_pressure_resolver.dart';
import '../tools/eraser_engine.dart';
import '../tools/image_import_service.dart';
import '../tools/lasso_engine.dart';
import '../tools/shape_recognizer.dart';
import '../tools/text_box_renderer.dart';
import 'auto_save_coordinator.dart';

/// Supported anchor edges for the Floating Pill Toolbar.
enum ToolbarDock { top, left, right }

const Object _unset = Object();

/// Immutable snapshot of the active editor session state.
class EditorSessionState {
  EditorSessionState({
    required List<EditorPageState> pages,
    required this.activeTool,
    required this.activePenKind,
    required this.eraserMode,
    required this.eraserRadiusPt,
    required this.selectedColorArgb,
    required this.strokeWidthPt,
    required List<int> colorPresets,
    required List<double> widthPresets,
    required this.stylusOnlyMode,
    required this.toolbarDock,
    required this.focusMode,
    required this.themeMode,
    required this.activeStrokePageId,
    required this.activeStroke,
    required this.canUndo,
    required this.canRedo,
    this.activeShapePreview,
    this.activeLassoPageId,
    List<Offset> activeLassoPathPt = const <Offset>[],
    this.lassoSelection,
    this.editingTextBoxPageId,
    this.editingTextBox,
    this.selectedImagePageId,
    this.selectedImageId,
    this.notebookId,
    this.notebookTitle = 'NoteEiei',
    this.defaultPaperTemplate = PaperTemplate.ruled,
    this.hasPdfPages = false,
    this.isSaving = false,
    this.lastSaveError,
  })  : pages = List<EditorPageState>.unmodifiable(pages),
        colorPresets = List<int>.unmodifiable(colorPresets),
        widthPresets = List<double>.unmodifiable(widthPresets),
        activeLassoPathPt = List<Offset>.unmodifiable(activeLassoPathPt);

  final List<EditorPageState> pages;
  final ToolType activeTool;
  final PenKind activePenKind;
  final EraserMode eraserMode;
  final double eraserRadiusPt;
  final int selectedColorArgb;
  final double strokeWidthPt;
  final List<int> colorPresets;
  final List<double> widthPresets;
  final bool stylusOnlyMode;
  final ToolbarDock toolbarDock;
  final bool focusMode;
  final ThemeMode themeMode;
  final String? activeStrokePageId;
  final Stroke? activeStroke;
  final ShapeElement? activeShapePreview;
  final String? activeLassoPageId;
  final List<Offset> activeLassoPathPt;
  final LassoSelection? lassoSelection;
  final String? editingTextBoxPageId;
  final TextElement? editingTextBox;
  final String? selectedImagePageId;
  final String? selectedImageId;
  final bool canUndo;
  final bool canRedo;
  final String? notebookId;
  final String notebookTitle;
  final PaperTemplate defaultPaperTemplate;
  final bool hasPdfPages;
  final bool isSaving;
  final String? lastSaveError;

  EditorSessionState copyWith({
    List<EditorPageState>? pages,
    ToolType? activeTool,
    PenKind? activePenKind,
    EraserMode? eraserMode,
    double? eraserRadiusPt,
    int? selectedColorArgb,
    double? strokeWidthPt,
    List<int>? colorPresets,
    List<double>? widthPresets,
    bool? stylusOnlyMode,
    ToolbarDock? toolbarDock,
    bool? focusMode,
    ThemeMode? themeMode,
    Object? activeStrokePageId = _unset,
    Object? activeStroke = _unset,
    Object? activeShapePreview = _unset,
    Object? activeLassoPageId = _unset,
    List<Offset>? activeLassoPathPt,
    Object? lassoSelection = _unset,
    Object? editingTextBoxPageId = _unset,
    Object? editingTextBox = _unset,
    Object? selectedImagePageId = _unset,
    Object? selectedImageId = _unset,
    bool? canUndo,
    bool? canRedo,
    Object? notebookId = _unset,
    String? notebookTitle,
    PaperTemplate? defaultPaperTemplate,
    bool? hasPdfPages,
    bool? isSaving,
    Object? lastSaveError = _unset,
  }) {
    return EditorSessionState(
      pages: pages ?? this.pages,
      activeTool: activeTool ?? this.activeTool,
      activePenKind: activePenKind ?? this.activePenKind,
      eraserMode: eraserMode ?? this.eraserMode,
      eraserRadiusPt: eraserRadiusPt ?? this.eraserRadiusPt,
      selectedColorArgb: selectedColorArgb ?? this.selectedColorArgb,
      strokeWidthPt: strokeWidthPt ?? this.strokeWidthPt,
      colorPresets: colorPresets ?? this.colorPresets,
      widthPresets: widthPresets ?? this.widthPresets,
      stylusOnlyMode: stylusOnlyMode ?? this.stylusOnlyMode,
      toolbarDock: toolbarDock ?? this.toolbarDock,
      focusMode: focusMode ?? this.focusMode,
      themeMode: themeMode ?? this.themeMode,
      activeStrokePageId: identical(activeStrokePageId, _unset)
          ? this.activeStrokePageId
          : activeStrokePageId as String?,
      activeStroke: identical(activeStroke, _unset)
          ? this.activeStroke
          : activeStroke as Stroke?,
      activeShapePreview: identical(activeShapePreview, _unset)
          ? this.activeShapePreview
          : activeShapePreview as ShapeElement?,
      activeLassoPageId: identical(activeLassoPageId, _unset)
          ? this.activeLassoPageId
          : activeLassoPageId as String?,
      activeLassoPathPt: activeLassoPathPt ?? this.activeLassoPathPt,
      lassoSelection: identical(lassoSelection, _unset)
          ? this.lassoSelection
          : lassoSelection as LassoSelection?,
      editingTextBoxPageId: identical(editingTextBoxPageId, _unset)
          ? this.editingTextBoxPageId
          : editingTextBoxPageId as String?,
      editingTextBox: identical(editingTextBox, _unset)
          ? this.editingTextBox
          : editingTextBox as TextElement?,
      selectedImagePageId: identical(selectedImagePageId, _unset)
          ? this.selectedImagePageId
          : selectedImagePageId as String?,
      selectedImageId: identical(selectedImageId, _unset)
          ? this.selectedImageId
          : selectedImageId as String?,
      canUndo: canUndo ?? this.canUndo,
      canRedo: canRedo ?? this.canRedo,
      notebookId: identical(notebookId, _unset)
          ? this.notebookId
          : notebookId as String?,
      notebookTitle: notebookTitle ?? this.notebookTitle,
      defaultPaperTemplate: defaultPaperTemplate ?? this.defaultPaperTemplate,
      hasPdfPages: hasPdfPages ?? this.hasPdfPages,
      isSaving: isSaving ?? this.isSaving,
      lastSaveError: identical(lastSaveError, _unset)
          ? this.lastSaveError
          : lastSaveError as String?,
    );
  }
}

/// Manages active tool state, ink/eraser gestures, pages, theme mode, and undo history.
class EditorController extends Notifier<EditorSessionState> {
  static const double minEraserRadiusPt = 8.0;
  static const double maxEraserRadiusPt = 40.0;
  static const double defaultEraserRadiusPt = 18.0;

  static const List<int> defaultPenColors = <int>[
    0xFF1C2B29,
    0xFF1D4ED8,
    0xFFDC2626,
  ];
  static const List<double> defaultPenWidths = <double>[1.5, 2.5, 4.5];

  static const List<int> defaultHighlighterColors = <int>[
    0x73FACC15,
    0x732DD4BF,
    0x73FB7185,
  ];
  static const List<double> defaultHighlighterWidths = <double>[10.0, 16.0, 24.0];

  final HistoryStack _history = HistoryStack();
  final AdaptivePressureResolver _pressureResolver =
      const AdaptivePressureResolver();
  final EraserEngine _eraserEngine = const EraserEngine();
  final LassoEngine _lassoEngine = const LassoEngine();
  final Uuid _uuid = const Uuid();

  /// Configurable hold duration before Hold-to-Shape snaps an active stroke.
  Duration holdToShapeDelay = ShapeRecognizer.holdDuration;

  late int _penColorArgb;
  late double _penWidthPt;
  late int _highlighterColorArgb;
  late double _highlighterWidthPt;
  ToolType _lastDrawingTool = ToolType.pen;

  String? _activeEraserPageId;
  List<Offset> _activeEraserPathPt = <Offset>[];

  Timer? _holdToShapeTimer;
  Offset? _holdAnchorPt;
  Offset? _holdSnapPointerPt;
  Offset? _snappedInitialEnd;

  TextElement? _editingTextBoxInitial;

  double? _lastResolvedPressure;
  Offset? _lastPagePoint;
  int? _lastTimestampMs;

  AutoSaveCoordinator? _autoSave;
  LibraryRepository? _repository;
  bool _disposed = false;
  int _activeFlushCount = 0;

  /// Whether the active editor session is backed by a persisted notebook ID.
  bool get isNotebookPersisted => state.notebookId != null;

  @override
  EditorSessionState build() {
    _disposed = false;
    _activeFlushCount = 0;
    _autoSave = null;
    _repository = null;
    _history.clear();
    _resetTransientGestures();
    _editingTextBoxInitial = null;
    holdToShapeDelay = ShapeRecognizer.holdDuration;
    _penColorArgb = defaultPenColors.first;
    _penWidthPt = defaultPenWidths[1];
    _highlighterColorArgb = defaultHighlighterColors.first;
    _highlighterWidthPt = defaultHighlighterWidths[1];
    _lastDrawingTool = ToolType.pen;

    ref.onDispose(() {
      _disposed = true;
      _cancelHoldToShapeTimer();
      _autoSave = null;
      _repository = null;
    });

    final initialThemeMode = ref.read(appThemeModeProvider);
    ref.listen<ThemeMode>(appThemeModeProvider, (previous, next) {
      if (!_disposed && state.themeMode != next) {
        state = state.copyWith(themeMode: next);
      }
    });

    final initialPage = EditorPageState(
      pageId: _uuid.v4(),
      sizePt: PageSizePt.a4Portrait,
      template: PaperTemplate.ruled,
      content: PageContent.empty(),
      contentRevision: 0,
    );

    return EditorSessionState(
      pages: <EditorPageState>[initialPage],
      activeTool: ToolType.pen,
      activePenKind: PenKind.fountain,
      eraserMode: EraserMode.stroke,
      eraserRadiusPt: defaultEraserRadiusPt,
      selectedColorArgb: _penColorArgb,
      strokeWidthPt: _penWidthPt,
      colorPresets: defaultPenColors,
      widthPresets: defaultPenWidths,
      stylusOnlyMode: true,
      toolbarDock: ToolbarDock.top,
      focusMode: false,
      themeMode: initialThemeMode,
      activeStrokePageId: null,
      activeStroke: null,
      canUndo: false,
      canRedo: false,
    );
  }

  void selectTool(ToolType tool) {
    if (state.activeTool == tool) return;
    cancelStroke();
    commitEditingTextBox();
    _clearSelectionsState();
    if (tool == ToolType.highlighter) {
      _lastDrawingTool = ToolType.highlighter;
      state = state.copyWith(
        activeTool: tool,
        selectedColorArgb: _highlighterColorArgb,
        strokeWidthPt: _highlighterWidthPt,
        colorPresets: defaultHighlighterColors,
        widthPresets: defaultHighlighterWidths,
      );
      return;
    }
    if (tool == ToolType.pen) {
      _lastDrawingTool = ToolType.pen;
      state = state.copyWith(
        activeTool: tool,
        selectedColorArgb: _penColorArgb,
        strokeWidthPt: _penWidthPt,
        colorPresets: defaultPenColors,
        widthPresets: defaultPenWidths,
      );
      return;
    }
    state = state.copyWith(activeTool: tool);
  }

  void selectPenKind(PenKind kind) {
    if (state.activeTool == ToolType.pen && state.activePenKind == kind) return;
    cancelStroke();
    commitEditingTextBox();
    _clearSelectionsState();
    _lastDrawingTool = ToolType.pen;
    state = state.copyWith(
      activeTool: ToolType.pen,
      activePenKind: kind,
      selectedColorArgb: _penColorArgb,
      strokeWidthPt: _penWidthPt,
      colorPresets: defaultPenColors,
      widthPresets: defaultPenWidths,
    );
  }

  void selectEraserMode(EraserMode mode) {
    if (state.eraserMode == mode) return;
    state = state.copyWith(eraserMode: mode);
  }

  void setEraserRadius(double radiusPt) {
    if (!radiusPt.isFinite) return;
    final clamped = radiusPt.clamp(minEraserRadiusPt, maxEraserRadiusPt);
    if (state.eraserRadiusPt == clamped) return;
    state = state.copyWith(eraserRadiusPt: clamped);
  }

  void selectColor(int colorArgb) {
    if (_lastDrawingTool == ToolType.highlighter) {
      _highlighterColorArgb = colorArgb;
    } else {
      _penColorArgb = colorArgb;
    }
    if (state.selectedColorArgb == colorArgb) return;
    state = state.copyWith(selectedColorArgb: colorArgb);
  }

  void selectWidth(double widthPt) {
    if (!widthPt.isFinite || widthPt <= 0) return;
    if (_lastDrawingTool == ToolType.highlighter) {
      _highlighterWidthPt = widthPt;
    } else {
      _penWidthPt = widthPt;
    }
    if (state.strokeWidthPt == widthPt) return;
    state = state.copyWith(strokeWidthPt: widthPt);
  }

  void toggleStylusOnlyMode() {
    state = state.copyWith(stylusOnlyMode: !state.stylusOnlyMode);
  }

  void cycleToolbarDock() {
    final next = switch (state.toolbarDock) {
      ToolbarDock.top => ToolbarDock.left,
      ToolbarDock.left => ToolbarDock.right,
      ToolbarDock.right => ToolbarDock.top,
    };
    setToolbarDock(next);
  }

  void setToolbarDock(ToolbarDock dock) {
    if (state.toolbarDock == dock) return;
    state = state.copyWith(toolbarDock: dock);
  }

  void toggleFocusMode() {
    state = state.copyWith(focusMode: !state.focusMode);
  }

  void cycleThemeMode() {
    final next = switch (state.themeMode) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    setThemeMode(next);
  }

  void setThemeMode(ThemeMode mode) {
    if (state.themeMode != mode) {
      state = state.copyWith(themeMode: mode);
    }
    if (ref.read(appThemeModeProvider) != mode) {
      ref.read(appThemeModeProvider.notifier).setThemeMode(mode);
    }
  }

  /// Loads a persisted [document] into the active session and attaches caller-owned
  /// [autoSave] and optional [repository] handles without disposing prior ones.
  void loadNotebook(
    NotebookDocument document, {
    required AutoSaveCoordinator autoSave,
    LibraryRepository? repository,
  }) {
    if (_disposed) return;
    cancelStroke();
    _editingTextBoxInitial = null;
    _autoSave = autoSave;
    _repository = repository;
    _activeFlushCount = 0;
    _history.clear();

    state = state.copyWith(
      notebookId: document.notebook.id,
      notebookTitle: document.notebook.title,
      defaultPaperTemplate: document.notebook.defaultPaperTemplate,
      hasPdfPages: document.notebook.hasPdfPages,
      pages: document.pages,
      isSaving: false,
      lastSaveError: null,
      activeStrokePageId: null,
      activeStroke: null,
      activeShapePreview: null,
      activeLassoPageId: null,
      activeLassoPathPt: const <Offset>[],
      lassoSelection: null,
      editingTextBoxPageId: null,
      editingTextBox: null,
      selectedImagePageId: null,
      selectedImageId: null,
      canUndo: false,
      canRedo: false,
    );
  }

  /// Detaches the active notebook's persistence handles if they still match [autoSave].
  void detachNotebook({AutoSaveCoordinator? autoSave}) {
    if (_disposed) return;
    if (autoSave != null && !identical(_autoSave, autoSave)) return;
    _autoSave = null;
    _repository = null;
    _activeFlushCount = 0;
  }

  /// Updates the latest persistence error message surfaced in session state.
  void setSaveError(String? message) {
    if (_disposed || state.lastSaveError == message) return;
    state = state.copyWith(lastSaveError: message);
  }

  /// Immediately flushes any pending debounced writes, tracks [EditorSessionState.isSaving],
  /// and returns `true` only when no pending writes remain and no error was thrown.
  Future<bool> flushPendingSaves() async {
    commitEditingTextBox();
    final autoSave = _autoSave;
    if (autoSave == null) return true;

    final trackSaving = autoSave.hasPendingWrites;
    if (trackSaving) {
      _activeFlushCount++;
      if (!_disposed && !state.isSaving) {
        state = state.copyWith(isSaving: true);
      }
    }

    var threw = false;
    String? thrownError;
    try {
      await autoSave.flushNow();
    } catch (error) {
      threw = true;
      thrownError = error.toString();
    } finally {
      if (trackSaving && identical(_autoSave, autoSave)) {
        _activeFlushCount = math.max(0, _activeFlushCount - 1);
      }
    }

    final flushed = !threw && !autoSave.hasPendingWrites;
    if (!_disposed && identical(_autoSave, autoSave)) {
      final nextSaving = _activeFlushCount > 0;
      final nextError = flushed
          ? null
          : (thrownError ??
              state.lastSaveError ??
              'Could not save latest changes.');
      state = state.copyWith(
        isSaving: nextSaving,
        lastSaveError: nextError,
      );
    }
    return flushed;
  }

  void addBlankPage({PaperTemplate? template, PageSizePt? sizePt}) {
    cancelStroke();
    commitEditingTextBox();
    _clearSelectionsState();
    final page = EditorPageState(
      pageId: _uuid.v4(),
      sizePt: sizePt ?? PageSizePt.a4Portrait,
      template: template ?? PaperTemplate.ruled,
      content: PageContent.empty(),
      contentRevision: 0,
    );
    final updatedPages = _history.execute(
      AddPageCommand(page: page, insertIndex: state.pages.length),
      state.pages,
    );
    state = state.copyWith(
      pages: updatedPages,
      hasPdfPages: updatedPages.any((p) => p.isPdfPage),
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
    );
  }

  /// Inserts a new blank page immediately after [afterIndex] (clamped to `0..N`),
  /// persisting through the repository when attached.
  Future<void> insertPageAfter({
    required int afterIndex,
    required PaperTemplate template,
    PageSizePt? sizePt,
  }) async {
    if (_disposed) return;
    cancelStroke();
    commitEditingTextBox();
    _clearSelectionsState();
    final insertIndex = (afterIndex + 1).clamp(0, state.pages.length);
    final notebookId = state.notebookId;
    final repository = _repository;
    final isPersisted = notebookId != null && repository != null;

    final EditorPageState createdPage;
    if (isPersisted) {
      createdPage = await repository.insertPage(
        notebookId: notebookId,
        insertIndex: insertIndex,
        template: template,
        sizePt: sizePt,
      );
      if (_disposed || state.notebookId != notebookId) return;
    } else {
      createdPage = EditorPageState(
        pageId: _uuid.v4(),
        sizePt: sizePt ?? PageSizePt.a4Portrait,
        template: template,
        content: PageContent.empty(),
        contentRevision: 0,
      );
    }

    _applyPageCommand(
      AddPageCommand(page: createdPage, insertIndex: insertIndex),
      isPersisted: isPersisted,
    );
  }

  /// Duplicates [pageId] immediately after itself, flushing pending writes first
  /// on persisted notebooks and aborting if that flush fails.
  Future<void> duplicatePage(String pageId) async {
    if (_disposed) return;
    cancelStroke();
    commitEditingTextBox();
    _clearSelectionsState();
    final initialIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (initialIndex == -1) return;

    final notebookId = state.notebookId;
    final repository = _repository;
    final isPersisted = notebookId != null && repository != null;

    final EditorPageState copy;
    if (isPersisted) {
      final flushed = await flushPendingSaves();
      if (!flushed || _disposed || state.notebookId != notebookId) return;
      if (!state.pages.any((page) => page.pageId == pageId)) return;

      copy = await repository.duplicatePage(
        notebookId: notebookId,
        sourcePageId: pageId,
      );
      if (_disposed || state.notebookId != notebookId) return;
    } else {
      final source = state.pages[initialIndex];
      copy = EditorPageState(
        pageId: _uuid.v4(),
        sizePt: source.sizePt,
        template: source.template,
        content: source.content,
        contentRevision: 0,
        backgroundType: source.backgroundType,
        pdfAssetId: source.pdfAssetId,
        pdfPageIndex: source.pdfPageIndex,
      );
    }

    _applyPageCommand(
      DuplicatePageCommand(sourcePageId: pageId, duplicatedPage: copy),
      isPersisted: isPersisted,
    );
  }

  /// Deletes [pageId] while preserving at least one remaining page in the notebook.
  Future<void> deletePage(String pageId) async {
    if (_disposed) return;
    cancelStroke();
    commitEditingTextBox();
    _clearSelectionsState();
    if (state.pages.length <= 1) return;

    final initialIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (initialIndex == -1) return;

    final notebookId = state.notebookId;
    final repository = _repository;
    final isPersisted = notebookId != null && repository != null;

    if (isPersisted) {
      await flushPendingSaves();
      if (_disposed || state.notebookId != notebookId) return;
      if (state.pages.length <= 1) return;
      if (!state.pages.any((page) => page.pageId == pageId)) return;

      final autoSave = _autoSave;
      await repository.deletePage(
        notebookId: notebookId,
        pageId: pageId,
      );
      autoSave?.discardPage(notebookId: notebookId, pageId: pageId);
      if (_disposed || state.notebookId != notebookId) return;
      if (autoSave != null &&
          identical(_autoSave, autoSave) &&
          !autoSave.hasPendingWrites &&
          state.lastSaveError != null) {
        state = state.copyWith(lastSaveError: null);
      }
    }

    final currentIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (currentIndex == -1 || state.pages.length <= 1) return;
    final target = state.pages[currentIndex];
    _applyPageCommand(
      DeletePageCommand(page: target, removedIndex: currentIndex),
      isPersisted: isPersisted,
    );
  }

  /// Reorders notebook pages according to [orderedPageIds] if it is an exact permutation.
  Future<void> reorderPages(List<String> orderedPageIds) async {
    if (_disposed) return;
    cancelStroke();
    commitEditingTextBox();
    _clearSelectionsState();

    final beforeOrder =
        state.pages.map((page) => page.pageId).toList(growable: false);
    final requestedSet = orderedPageIds.toSet();
    final beforeSet = beforeOrder.toSet();
    if (orderedPageIds.length != beforeOrder.length ||
        requestedSet.length != orderedPageIds.length ||
        !requestedSet.containsAll(beforeSet) ||
        listEquals(beforeOrder, orderedPageIds)) {
      return;
    }

    final notebookId = state.notebookId;
    final repository = _repository;
    final isPersisted = notebookId != null && repository != null;

    if (isPersisted) {
      await repository.reorderPages(
        notebookId: notebookId,
        orderedPageIds: orderedPageIds,
      );
      if (_disposed || state.notebookId != notebookId) return;
    }

    _applyPageCommand(
      ReorderPagesCommand(beforeOrder: beforeOrder, afterOrder: orderedPageIds),
      isPersisted: isPersisted,
    );
  }

  void _applyPageCommand(
    EditorCommand command, {
    required bool isPersisted,
  }) {
    final List<EditorPageState> updatedPages;
    if (isPersisted) {
      updatedPages = command.apply(state.pages);
      _history.clear();
    } else {
      updatedPages = _history.execute(command, state.pages);
    }
    state = state.copyWith(
      pages: updatedPages,
      hasPdfPages: updatedPages.any((page) => page.isPdfPage),
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
    );
  }

  void beginPointerStroke({
    required String pageId,
    required Offset pagePointPt,
    required PointerDeviceKind kind,
    required double pressure,
    required double pressureMin,
    required double pressureMax,
    required double tilt,
    required double orientation,
    required int timestampMs,
  }) {
    if (!pagePointPt.dx.isFinite || !pagePointPt.dy.isFinite) return;
    final hasPage = state.pages.any((page) => page.pageId == pageId);
    if (!hasPage) return;

    _resetTransientGestures();

    if (state.activeTool == ToolType.eraser) {
      _activeEraserPageId = pageId;
      _activeEraserPathPt = <Offset>[pagePointPt];
      if (state.activeStroke != null || state.activeStrokePageId != null) {
        state = state.copyWith(activeStrokePageId: null, activeStroke: null);
      }
      return;
    }

    if (state.activeTool != ToolType.pen &&
        state.activeTool != ToolType.highlighter) {
      return;
    }

    final resolvedPressure = _pressureResolver.resolveNormalizedPressure(
      kind: kind,
      rawPressure: pressure,
      pressureMin: pressureMin,
      pressureMax: pressureMax,
      previousPoint: null,
      currentPoint: pagePointPt,
      dtMs: 0,
      previousResolvedPressure: null,
    );

    final point = StrokePoint(
      x: pagePointPt.dx,
      y: pagePointPt.dy,
      pressure: resolvedPressure,
      tilt: tilt.isFinite ? tilt : 0.0,
      orientation: orientation.isFinite ? orientation : 0.0,
      timestampMs: timestampMs,
    );

    final stroke = Stroke(
      id: _uuid.v4(),
      toolType: state.activeTool,
      penKind: state.activeTool == ToolType.pen ? state.activePenKind : null,
      colorArgb: state.selectedColorArgb,
      baseWidthPt: state.strokeWidthPt,
      points: <StrokePoint>[point],
    );

    _lastResolvedPressure = resolvedPressure;
    _lastPagePoint = pagePointPt;
    _lastTimestampMs = timestampMs;
    _holdAnchorPt = pagePointPt;
    _restartHoldToShapeTimer();

    state = state.copyWith(
      activeStrokePageId: pageId,
      activeStroke: stroke,
      activeShapePreview: null,
    );
  }

  void updatePointerStroke({
    required Offset pagePointPt,
    required PointerDeviceKind kind,
    required double pressure,
    required double pressureMin,
    required double pressureMax,
    required double tilt,
    required double orientation,
    required int timestampMs,
  }) {
    if (!pagePointPt.dx.isFinite || !pagePointPt.dy.isFinite) return;

    if (_activeEraserPageId != null) {
      if (_activeEraserPathPt.isEmpty ||
          (pagePointPt - _activeEraserPathPt.last).distance > 1e-4) {
        _activeEraserPathPt.add(pagePointPt);
      }
      return;
    }

    final preview = state.activeShapePreview;
    if (preview != null && state.activeStrokePageId != null) {
      final ShapeElement updatedPreview;
      if (preview.kind == ShapeKind.line) {
        updatedPreview = preview.copyWith(end: pagePointPt);
      } else {
        final anchor = _holdSnapPointerPt ?? pagePointPt;
        final initialEnd = _snappedInitialEnd ?? preview.end;
        final candidateEnd = initialEnd + (pagePointPt - anchor);
        var dx = candidateEnd.dx - preview.start.dx;
        var dy = candidateEnd.dy - preview.start.dy;
        if (dx.abs() < 4.0) dx = dx < 0 ? -4.0 : 4.0;
        if (dy.abs() < 4.0) dy = dy < 0 ? -4.0 : 4.0;
        updatedPreview = preview.copyWith(
          end: Offset(preview.start.dx + dx, preview.start.dy + dy),
        );
      }
      _lastPagePoint = pagePointPt;
      _lastTimestampMs = timestampMs;
      state = state.copyWith(activeShapePreview: updatedPreview);
      return;
    }

    final current = state.activeStroke;
    if (current == null || state.activeStrokePageId == null) return;

    final dtMs = math.max(0, timestampMs - (_lastTimestampMs ?? timestampMs));
    final resolvedPressure = _pressureResolver.resolveNormalizedPressure(
      kind: kind,
      rawPressure: pressure,
      pressureMin: pressureMin,
      pressureMax: pressureMax,
      previousPoint: _lastPagePoint,
      currentPoint: pagePointPt,
      dtMs: dtMs,
      previousResolvedPressure: _lastResolvedPressure,
    );

    final point = StrokePoint(
      x: pagePointPt.dx,
      y: pagePointPt.dy,
      pressure: resolvedPressure,
      tilt: tilt.isFinite ? tilt : 0.0,
      orientation: orientation.isFinite ? orientation : 0.0,
      timestampMs: timestampMs,
    );

    _lastResolvedPressure = resolvedPressure;
    _lastPagePoint = pagePointPt;
    _lastTimestampMs = timestampMs;

    if (_holdAnchorPt == null ||
        (pagePointPt - _holdAnchorPt!).distance > ShapeRecognizer.holdRadiusPt) {
      _holdAnchorPt = pagePointPt;
      _restartHoldToShapeTimer();
    }

    state = state.copyWith(
      activeStroke: current.copyWith(
        points: <StrokePoint>[...current.points, point],
      ),
    );
  }

  /// Attempts to snap the current in-progress stroke into a recognized vector shape.
  bool trySnapActiveStrokeToShape() {
    if (_disposed) return false;
    final pageId = state.activeStrokePageId;
    final stroke = state.activeStroke;
    if (pageId == null || stroke == null || state.activeShapePreview != null) {
      return false;
    }
    final recognized = ShapeRecognizer.recognize(stroke.points);
    if (recognized == null) {
      return false;
    }
    _cancelHoldToShapeTimer();
    final shape = ShapeElement(
      id: stroke.id,
      kind: recognized.kind,
      colorArgb: stroke.colorArgb,
      strokeWidthPt: stroke.baseWidthPt,
      isHighlighter: stroke.toolType == ToolType.highlighter,
      start: recognized.start,
      end: recognized.end,
    );
    _holdSnapPointerPt = _lastPagePoint ?? stroke.points.last.offset;
    _snappedInitialEnd = recognized.end;
    state = state.copyWith(
      activeStroke: null,
      activeShapePreview: shape,
    );
    return true;
  }

  void endPointerStroke() {
    if (_activeEraserPageId != null) {
      final pageId = _activeEraserPageId!;
      final path = List<Offset>.of(_activeEraserPathPt);
      _resetTransientGestures();

      final pageIndex = state.pages.indexWhere((page) => page.pageId == pageId);
      if (pageIndex == -1 || path.isEmpty) return;

      final page = state.pages[pageIndex];
      final result = _eraserEngine.erase(
        content: page.content,
        eraserPathPt: path,
        eraserRadiusPt: state.eraserRadiusPt,
        mode: state.eraserMode,
        nextId: _uuid.v4,
      );
      if (!result.didChange) return;

      final updatedPages = _history.execute(
        ReplacePageContentCommand(
          pageId: pageId,
          before: page.content,
          after: result.updatedContent,
        ),
        state.pages,
      );
      state = state.copyWith(
        pages: updatedPages,
        canUndo: _history.canUndo,
        canRedo: _history.canRedo,
      );
      _markPageDirty(pageId);
      return;
    }

    final shapePageId = state.activeStrokePageId;
    final snappedShape = state.activeShapePreview;
    if (snappedShape != null && shapePageId != null) {
      _resetTransientGestures();
      final updatedPages = _history.execute(
        AddShapeCommand(pageId: shapePageId, shape: snappedShape),
        state.pages,
      );
      state = state.copyWith(
        pages: updatedPages,
        activeStrokePageId: null,
        activeStroke: null,
        activeShapePreview: null,
        canUndo: _history.canUndo,
        canRedo: _history.canRedo,
      );
      _markPageDirty(shapePageId);
      return;
    }

    final pageId = state.activeStrokePageId;
    final stroke = state.activeStroke;
    _resetTransientGestures();

    if (pageId == null || stroke == null || stroke.points.isEmpty) {
      if (pageId != null || stroke != null) {
        state = state.copyWith(
          activeStrokePageId: null,
          activeStroke: null,
          activeShapePreview: null,
        );
      }
      return;
    }

    final updatedPages = _history.execute(
      AddStrokeCommand(pageId: pageId, stroke: stroke),
      state.pages,
    );
    state = state.copyWith(
      pages: updatedPages,
      activeStrokePageId: null,
      activeStroke: null,
      activeShapePreview: null,
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
    );
    _markPageDirty(pageId);
  }

  void cancelStroke() {
    _resetTransientGestures();
    if (state.activeStroke != null ||
        state.activeStrokePageId != null ||
        state.activeShapePreview != null ||
        state.activeLassoPageId != null ||
        state.activeLassoPathPt.isNotEmpty) {
      state = state.copyWith(
        activeStrokePageId: null,
        activeStroke: null,
        activeShapePreview: null,
        activeLassoPageId: null,
        activeLassoPathPt: const <Offset>[],
      );
    }
  }

  // --- Lasso Tool (Single-Page v1) ---

  void beginLassoPath(String pageId, Offset pagePointPt) {
    if (!pagePointPt.dx.isFinite || !pagePointPt.dy.isFinite) return;
    if (!state.pages.any((page) => page.pageId == pageId)) return;
    commitEditingTextBox();
    _resetTransientGestures();
    state = state.copyWith(
      activeLassoPageId: pageId,
      activeLassoPathPt: <Offset>[pagePointPt],
      lassoSelection: null,
      selectedImagePageId: null,
      selectedImageId: null,
    );
  }

  void updateLassoPath(Offset pagePointPt) {
    if (!pagePointPt.dx.isFinite || !pagePointPt.dy.isFinite) return;
    if (state.activeLassoPageId == null) return;
    final path = state.activeLassoPathPt;
    if (path.isNotEmpty && (pagePointPt - path.last).distance < 1.5) return;
    state = state.copyWith(
      activeLassoPathPt: <Offset>[...path, pagePointPt],
    );
  }

  void endLassoPath() {
    final pageId = state.activeLassoPageId;
    final path = state.activeLassoPathPt;
    if (pageId == null) return;
    final pageIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (pageIndex == -1) {
      state = state.copyWith(
        activeLassoPageId: null,
        activeLassoPathPt: const <Offset>[],
        lassoSelection: null,
      );
      return;
    }
    final selection = _lassoEngine.select(
      pageId: pageId,
      content: state.pages[pageIndex].content,
      polygonPt: path,
    );
    state = state.copyWith(
      activeLassoPageId: null,
      activeLassoPathPt: const <Offset>[],
      lassoSelection: selection,
    );
  }

  void clearLassoSelection() {
    if (state.lassoSelection == null &&
        state.activeLassoPageId == null &&
        state.activeLassoPathPt.isEmpty) {
      return;
    }
    state = state.copyWith(
      activeLassoPageId: null,
      activeLassoPathPt: const <Offset>[],
      lassoSelection: null,
    );
  }

  void moveLassoSelection(Offset deltaPt) {
    final selection = state.lassoSelection;
    if (selection == null || selection.isEmpty) return;
    final pageIndex =
        state.pages.indexWhere((page) => page.pageId == selection.pageId);
    if (pageIndex == -1) return;
    final page = state.pages[pageIndex];
    final (updatedContent, nextSelection) =
        _lassoEngine.translate(page.content, selection, deltaPt);
    if (updatedContent == page.content) return;
    _commitPageContentChange(
      pageId: page.pageId,
      before: page.content,
      after: updatedContent,
      lassoSelection: nextSelection,
    );
  }

  void scaleLassoSelection({
    required Offset anchorPt,
    required double scaleFactor,
  }) {
    final selection = state.lassoSelection;
    if (selection == null || selection.isEmpty) return;
    final pageIndex =
        state.pages.indexWhere((page) => page.pageId == selection.pageId);
    if (pageIndex == -1) return;
    final page = state.pages[pageIndex];
    final (updatedContent, nextSelection) = _lassoEngine.scale(
      page.content,
      selection,
      anchorPt: anchorPt,
      scaleFactor: scaleFactor,
    );
    if (updatedContent == page.content) return;
    _commitPageContentChange(
      pageId: page.pageId,
      before: page.content,
      after: updatedContent,
      lassoSelection: nextSelection,
    );
  }

  void recolorLassoSelection(int colorArgb) {
    final selection = state.lassoSelection;
    if (selection == null || !selection.hasRecolorableElements) return;
    final pageIndex =
        state.pages.indexWhere((page) => page.pageId == selection.pageId);
    if (pageIndex == -1) return;
    final page = state.pages[pageIndex];
    final updatedContent =
        _lassoEngine.recolor(page.content, selection, colorArgb);
    if (updatedContent == page.content) return;
    _commitPageContentChange(
      pageId: page.pageId,
      before: page.content,
      after: updatedContent,
      lassoSelection: selection,
    );
  }

  void duplicateLassoSelection() {
    final selection = state.lassoSelection;
    if (selection == null || selection.isEmpty) return;
    final pageIndex =
        state.pages.indexWhere((page) => page.pageId == selection.pageId);
    if (pageIndex == -1) return;
    final page = state.pages[pageIndex];
    final (updatedContent, nextSelection) = _lassoEngine.duplicate(
      page.content,
      selection,
      nextId: _uuid.v4,
      pageSizePt: page.sizePt.toSize,
    );
    _commitPageContentChange(
      pageId: page.pageId,
      before: page.content,
      after: updatedContent,
      lassoSelection: nextSelection,
    );
  }

  void deleteLassoSelection() {
    final selection = state.lassoSelection;
    if (selection == null || selection.isEmpty) return;
    final pageIndex =
        state.pages.indexWhere((page) => page.pageId == selection.pageId);
    if (pageIndex == -1) return;
    final page = state.pages[pageIndex];
    final updatedContent = _lassoEngine.delete(page.content, selection);
    _commitPageContentChange(
      pageId: page.pageId,
      before: page.content,
      after: updatedContent,
      lassoSelection: null,
    );
  }

  // --- Text Box Tool (Box-wide Styling v1) ---

  void startOrCreateTextBox({
    required String pageId,
    required Offset pagePointPt,
  }) {
    if (!pagePointPt.dx.isFinite || !pagePointPt.dy.isFinite) return;
    commitEditingTextBox();
    final pageIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (pageIndex == -1) return;
    final page = state.pages[pageIndex];

    // Hit-test topmost existing text box first.
    for (var i = page.content.textBoxes.length - 1; i >= 0; i--) {
      final candidate = page.content.textBoxes[i];
      final bounds = TextBoxRenderer.measureBounds(candidate).inflate(6.0);
      if (bounds.contains(pagePointPt)) {
        _editingTextBoxInitial = candidate;
        state = state.copyWith(
          lassoSelection: null,
          selectedImagePageId: null,
          selectedImageId: null,
          editingTextBoxPageId: pageId,
          editingTextBox: candidate,
        );
        return;
      }
    }

    final defaultWidth = math.min(
      220.0,
      math.max(80.0, page.sizePt.width - 32.0),
    );
    final maxX = math.max(0.0, page.sizePt.width - defaultWidth);
    final maxY = math.max(0.0, page.sizePt.height - 40.0);
    final created = TextElement(
      id: _uuid.v4(),
      text: '',
      x: pagePointPt.dx.clamp(0.0, maxX),
      y: pagePointPt.dy.clamp(0.0, maxY),
      widthPt: defaultWidth,
      fontSizePt: 18.0,
      colorArgb: _penColorArgb,
      isBold: false,
      isItalic: false,
      textAlign: 'left',
    );
    _editingTextBoxInitial = null;
    state = state.copyWith(
      lassoSelection: null,
      selectedImagePageId: null,
      selectedImageId: null,
      editingTextBoxPageId: pageId,
      editingTextBox: created,
    );
  }

  void updateEditingTextBox(TextElement updated) {
    final current = state.editingTextBox;
    if (current == null || current.id != updated.id) return;
    if (current == updated) return;
    state = state.copyWith(editingTextBox: updated);
  }

  void commitEditingTextBox() {
    if (_disposed) return;
    final pageId = state.editingTextBoxPageId;
    final box = state.editingTextBox;
    final initial = _editingTextBoxInitial;
    _editingTextBoxInitial = null;
    if (pageId == null || box == null) return;

    final pageIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (pageIndex == -1) {
      state = state.copyWith(
        editingTextBoxPageId: null,
        editingTextBox: null,
      );
      return;
    }

    final page = state.pages[pageIndex];
    final isBlank = box.text.trim().isEmpty;

    if (isBlank) {
      if (initial == null) {
        state = state.copyWith(
          editingTextBoxPageId: null,
          editingTextBox: null,
        );
        return;
      }
      final updatedBoxes = page.content.textBoxes
          .where((candidate) => candidate.id != initial.id)
          .toList(growable: false);
      final updatedContent = page.content.copyWith(textBoxes: updatedBoxes);
      _commitPageContentChange(
        pageId: pageId,
        before: page.content,
        after: updatedContent,
        clearEditingTextBox: true,
      );
      return;
    }

    if (initial != null && initial == box) {
      state = state.copyWith(
        editingTextBoxPageId: null,
        editingTextBox: null,
      );
      return;
    }

    final updatedBoxes = List<TextElement>.of(page.content.textBoxes);
    final existingIdx =
        updatedBoxes.indexWhere((candidate) => candidate.id == box.id);
    if (existingIdx == -1) {
      updatedBoxes.add(box);
    } else {
      updatedBoxes[existingIdx] = box;
    }
    final updatedContent = page.content.copyWith(textBoxes: updatedBoxes);
    _commitPageContentChange(
      pageId: pageId,
      before: page.content,
      after: updatedContent,
      clearEditingTextBox: true,
    );
  }

  void deleteEditingTextBox() {
    if (_disposed) return;
    final pageId = state.editingTextBoxPageId;
    final initial = _editingTextBoxInitial;
    _editingTextBoxInitial = null;
    if (pageId == null) return;

    final pageIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (initial == null || pageIndex == -1) {
      state = state.copyWith(
        editingTextBoxPageId: null,
        editingTextBox: null,
      );
      return;
    }
    final page = state.pages[pageIndex];
    final updatedBoxes = page.content.textBoxes
        .where((candidate) => candidate.id != initial.id)
        .toList(growable: false);
    final updatedContent = page.content.copyWith(textBoxes: updatedBoxes);
    _commitPageContentChange(
      pageId: pageId,
      before: page.content,
      after: updatedContent,
      clearEditingTextBox: true,
    );
  }

  // --- Insert Image Tool ---

  void insertImage({
    required String pageId,
    required String assetId,
    required int widthPx,
    required int heightPx,
    Offset? centerPt,
  }) {
    commitEditingTextBox();
    final pageIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (pageIndex == -1) return;
    final page = state.pages[pageIndex];
    final placement = ImageImportService.computeInitialPlacement(
      pageSizePt: page.sizePt.toSize,
      widthPx: widthPx,
      heightPx: heightPx,
      centerPt: centerPt,
    );
    final element = ImageElement(
      id: _uuid.v4(),
      assetId: assetId,
      x: placement.left,
      y: placement.top,
      widthPt: placement.width,
      heightPt: placement.height,
      rotationRad: 0.0,
    );
    final updatedImages = List<ImageElement>.of(page.content.images)
      ..add(element);
    final updatedContent = page.content.copyWith(images: updatedImages);
    _commitPageContentChange(
      pageId: pageId,
      before: page.content,
      after: updatedContent,
      lassoSelection: null,
      selectedImagePageId: pageId,
      selectedImageId: element.id,
    );
  }

  bool selectImageAt({
    required String pageId,
    required Offset pagePointPt,
  }) {
    if (!pagePointPt.dx.isFinite || !pagePointPt.dy.isFinite) return false;
    final pageIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (pageIndex == -1) {
      clearImageSelection();
      return false;
    }
    final page = state.pages[pageIndex];
    for (var i = page.content.images.length - 1; i >= 0; i--) {
      final image = page.content.images[i];
      if (_hitTestRotatedImage(image, pagePointPt)) {
        state = state.copyWith(
          lassoSelection: null,
          selectedImagePageId: pageId,
          selectedImageId: image.id,
        );
        return true;
      }
    }
    clearImageSelection();
    return false;
  }

  void clearImageSelection() {
    if (state.selectedImageId == null && state.selectedImagePageId == null) {
      return;
    }
    state = state.copyWith(
      selectedImagePageId: null,
      selectedImageId: null,
    );
  }

  void commitImageTransform({
    required String pageId,
    required ImageElement updated,
  }) {
    final pageIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (pageIndex == -1) return;
    final page = state.pages[pageIndex];
    final imageIdx =
        page.content.images.indexWhere((item) => item.id == updated.id);
    if (imageIdx == -1) return;
    if (page.content.images[imageIdx] == updated) return;
    final updatedImages = List<ImageElement>.of(page.content.images);
    updatedImages[imageIdx] = updated;
    final updatedContent = page.content.copyWith(images: updatedImages);
    _commitPageContentChange(
      pageId: pageId,
      before: page.content,
      after: updatedContent,
      selectedImagePageId: pageId,
      selectedImageId: updated.id,
    );
  }

  void duplicateSelectedImage() {
    final pageId = state.selectedImagePageId;
    final imageId = state.selectedImageId;
    if (pageId == null || imageId == null) return;
    final pageIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (pageIndex == -1) return;
    final page = state.pages[pageIndex];
    final sourceIdx =
        page.content.images.indexWhere((item) => item.id == imageId);
    if (sourceIdx == -1) return;
    final source = page.content.images[sourceIdx];
    final maxLeft = math.max(0.0, page.sizePt.width - source.widthPt);
    final maxTop = math.max(0.0, page.sizePt.height - source.heightPt);
    final offsetX =
        source.x + 16.0 <= maxLeft ? 16.0 : -16.0;
    final offsetY =
        source.y + 16.0 <= maxTop ? 16.0 : -16.0;
    final copy = source.copyWith(
      id: _uuid.v4(),
      x: (source.x + offsetX).clamp(0.0, maxLeft),
      y: (source.y + offsetY).clamp(0.0, maxTop),
    );
    final updatedImages = List<ImageElement>.of(page.content.images)..add(copy);
    final updatedContent = page.content.copyWith(images: updatedImages);
    _commitPageContentChange(
      pageId: pageId,
      before: page.content,
      after: updatedContent,
      selectedImagePageId: pageId,
      selectedImageId: copy.id,
    );
  }

  void deleteSelectedImage() {
    final pageId = state.selectedImagePageId;
    final imageId = state.selectedImageId;
    if (pageId == null || imageId == null) return;
    final pageIndex = state.pages.indexWhere((page) => page.pageId == pageId);
    if (pageIndex == -1) return;
    final page = state.pages[pageIndex];
    final updatedImages = page.content.images
        .where((item) => item.id != imageId)
        .toList(growable: false);
    if (updatedImages.length == page.content.images.length) return;
    final updatedContent = page.content.copyWith(images: updatedImages);
    _commitPageContentChange(
      pageId: pageId,
      before: page.content,
      after: updatedContent,
      selectedImagePageId: null,
      selectedImageId: null,
    );
  }

  void undo() {
    cancelStroke();
    commitEditingTextBox();
    final beforePages = state.pages;
    final updatedPages = _history.undo(beforePages);
    if (updatedPages == null) return;
    state = state.copyWith(
      pages: updatedPages,
      hasPdfPages: updatedPages.any((page) => page.isPdfPage),
      lassoSelection: null,
      selectedImagePageId: null,
      selectedImageId: null,
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
    );
    _markChangedPagesDirty(beforePages, updatedPages);
  }

  void redo() {
    cancelStroke();
    commitEditingTextBox();
    final beforePages = state.pages;
    final updatedPages = _history.redo(beforePages);
    if (updatedPages == null) return;
    state = state.copyWith(
      pages: updatedPages,
      hasPdfPages: updatedPages.any((page) => page.isPdfPage),
      lassoSelection: null,
      selectedImagePageId: null,
      selectedImageId: null,
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
    );
    _markChangedPagesDirty(beforePages, updatedPages);
  }

  void _commitPageContentChange({
    required String pageId,
    required PageContent before,
    required PageContent after,
    Object? lassoSelection = _unset,
    Object? selectedImagePageId = _unset,
    Object? selectedImageId = _unset,
    bool clearEditingTextBox = false,
  }) {
    final updatedPages = _history.execute(
      ReplacePageContentCommand(
        pageId: pageId,
        before: before,
        after: after,
      ),
      state.pages,
    );
    state = state.copyWith(
      pages: updatedPages,
      lassoSelection: lassoSelection,
      selectedImagePageId: selectedImagePageId,
      selectedImageId: selectedImageId,
      editingTextBoxPageId: clearEditingTextBox ? null : _unset,
      editingTextBox: clearEditingTextBox ? null : _unset,
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
    );
    _markPageDirty(pageId);
  }

  bool _hitTestRotatedImage(ImageElement image, Offset pointPt) {
    final c = image.center;
    final dx = pointPt.dx - c.dx;
    final dy = pointPt.dy - c.dy;
    final cosA = math.cos(-image.rotationRad);
    final sinA = math.sin(-image.rotationRad);
    final localX = dx * cosA - dy * sinA;
    final localY = dx * sinA + dy * cosA;
    return localX.abs() <= image.widthPt * 0.5 &&
        localY.abs() <= image.heightPt * 0.5;
  }

  void _clearSelectionsState() {
    if (state.lassoSelection != null ||
        state.selectedImageId != null ||
        state.selectedImagePageId != null ||
        state.activeLassoPageId != null ||
        state.activeLassoPathPt.isNotEmpty) {
      state = state.copyWith(
        activeLassoPageId: null,
        activeLassoPathPt: const <Offset>[],
        lassoSelection: null,
        selectedImagePageId: null,
        selectedImageId: null,
      );
    }
  }

  void _restartHoldToShapeTimer() {
    _cancelHoldToShapeTimer();
    _holdToShapeTimer = Timer(holdToShapeDelay, () {
      _holdToShapeTimer = null;
      trySnapActiveStrokeToShape();
    });
  }

  void _cancelHoldToShapeTimer() {
    _holdToShapeTimer?.cancel();
    _holdToShapeTimer = null;
  }

  void _markPageDirty(String pageId) {
    final notebookId = state.notebookId;
    final autoSave = _autoSave;
    if (notebookId == null || autoSave == null) return;
    final index = state.pages.indexWhere((page) => page.pageId == pageId);
    if (index == -1) return;
    autoSave.markDirty(
      notebookId: notebookId,
      pageId: pageId,
      content: state.pages[index].content,
    );
  }

  void _markChangedPagesDirty(
    List<EditorPageState> beforePages,
    List<EditorPageState> afterPages,
  ) {
    final notebookId = state.notebookId;
    final autoSave = _autoSave;
    if (notebookId == null || autoSave == null) return;
    final beforeById = <String, EditorPageState>{
      for (final page in beforePages) page.pageId: page,
    };
    for (final after in afterPages) {
      final before = beforeById[after.pageId];
      if (before != null && before.content != after.content) {
        autoSave.markDirty(
          notebookId: notebookId,
          pageId: after.pageId,
          content: after.content,
        );
      }
    }
  }

  void _resetTransientGestures() {
    _cancelHoldToShapeTimer();
    _holdAnchorPt = null;
    _holdSnapPointerPt = null;
    _snappedInitialEnd = null;
    _activeEraserPageId = null;
    _activeEraserPathPt = <Offset>[];
    _lastResolvedPressure = null;
    _lastPagePoint = null;
    _lastTimestampMs = null;
  }
}

final editorControllerProvider =
    NotifierProvider<EditorController, EditorSessionState>(
  EditorController.new,
);

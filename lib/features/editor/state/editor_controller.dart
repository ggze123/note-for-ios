import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/geometry/page_coordinate_transform.dart';
import '../../../core/models/page_elements.dart';
import '../history/editor_history.dart';
import '../ink/adaptive_pressure_resolver.dart';
import '../tools/eraser_engine.dart';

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
  })  : pages = List<EditorPageState>.unmodifiable(pages),
        colorPresets = List<int>.unmodifiable(colorPresets),
        widthPresets = List<double>.unmodifiable(widthPresets);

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
  final bool canUndo;
  final bool canRedo;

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
    bool? canUndo,
    bool? canRedo,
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
      canUndo: canUndo ?? this.canUndo,
      canRedo: canRedo ?? this.canRedo,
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
  final Uuid _uuid = const Uuid();

  late int _penColorArgb;
  late double _penWidthPt;
  late int _highlighterColorArgb;
  late double _highlighterWidthPt;
  ToolType _lastDrawingTool = ToolType.pen;

  String? _activeEraserPageId;
  List<Offset> _activeEraserPathPt = <Offset>[];

  double? _lastResolvedPressure;
  Offset? _lastPagePoint;
  int? _lastTimestampMs;

  @override
  EditorSessionState build() {
    _history.clear();
    _resetTransientGestures();
    _penColorArgb = defaultPenColors.first;
    _penWidthPt = defaultPenWidths[1];
    _highlighterColorArgb = defaultHighlighterColors.first;
    _highlighterWidthPt = defaultHighlighterWidths[1];
    _lastDrawingTool = ToolType.pen;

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
      themeMode: ThemeMode.system,
      activeStrokePageId: null,
      activeStroke: null,
      canUndo: false,
      canRedo: false,
    );
  }

  void selectTool(ToolType tool) {
    if (state.activeTool == tool) return;
    cancelStroke();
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
    if (state.themeMode == mode) return;
    state = state.copyWith(themeMode: mode);
  }

  void addBlankPage({PaperTemplate? template, PageSizePt? sizePt}) {
    cancelStroke();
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

    state = state.copyWith(
      activeStrokePageId: pageId,
      activeStroke: stroke,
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

    state = state.copyWith(
      activeStroke: current.copyWith(
        points: <StrokePoint>[...current.points, point],
      ),
    );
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
      return;
    }

    final pageId = state.activeStrokePageId;
    final stroke = state.activeStroke;
    _resetTransientGestures();

    if (pageId == null || stroke == null || stroke.points.isEmpty) {
      if (pageId != null || stroke != null) {
        state = state.copyWith(activeStrokePageId: null, activeStroke: null);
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
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
    );
  }

  void cancelStroke() {
    _resetTransientGestures();
    if (state.activeStroke != null || state.activeStrokePageId != null) {
      state = state.copyWith(activeStrokePageId: null, activeStroke: null);
    }
  }

  void undo() {
    cancelStroke();
    final updatedPages = _history.undo(state.pages);
    if (updatedPages == null) return;
    state = state.copyWith(
      pages: updatedPages,
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
    );
  }

  void redo() {
    cancelStroke();
    final updatedPages = _history.redo(state.pages);
    if (updatedPages == null) return;
    state = state.copyWith(
      pages: updatedPages,
      canUndo: _history.canUndo,
      canRedo: _history.canRedo,
    );
  }

  void _resetTransientGestures() {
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

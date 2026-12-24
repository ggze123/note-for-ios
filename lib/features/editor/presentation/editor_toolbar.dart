import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../../core/models/page_elements.dart';
import '../../../core/theme/app_theme.dart';
import '../state/editor_controller.dart';

const double _kMinTouchTarget = 44.0;
const Duration _kAnimDuration = Duration(milliseconds: 150);

Duration _motionDuration(BuildContext context) {
  return MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : _kAnimDuration;
}

enum _ExportMenuAction { exportPdf, exportBackup }

/// Minimal top navigation bar respecting the top safe area.
class EditorTopNavBar extends StatelessWidget {
  const EditorTopNavBar({
    super.key,
    required this.stylusOnlyMode,
    required this.themeMode,
    required this.focusMode,
    required this.onToggleStylusOnly,
    required this.onCycleThemeMode,
    required this.onToggleFocusMode,
    this.title = 'NoteEiei',
    this.onBackToLibrary,
    this.onOpenPageOverview,
    this.onExportBackup,
    this.onExportPdf,
    this.hasPdfPages = false,
    this.isSaving = false,
  });

  final bool stylusOnlyMode;
  final ThemeMode themeMode;
  final bool focusMode;
  final VoidCallback onToggleStylusOnly;
  final VoidCallback onCycleThemeMode;
  final VoidCallback onToggleFocusMode;
  final String title;
  final VoidCallback? onBackToLibrary;
  final VoidCallback? onOpenPageOverview;
  final VoidCallback? onExportBackup;
  final VoidCallback? onExportPdf;
  final bool hasPdfPages;
  final bool isSaving;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<NoteEieiColors>()!;
    final textTheme = Theme.of(context).textTheme;
    final duration = _motionDuration(context);

    final (themeIcon, themeTooltip) = switch (themeMode) {
      ThemeMode.system => (Icons.brightness_auto_rounded, 'Theme: System'),
      ThemeMode.light => (Icons.light_mode_rounded, 'Theme: Light'),
      ThemeMode.dark => (Icons.dark_mode_rounded, 'Theme: Dark'),
    };

    final stylusTooltip = stylusOnlyMode
        ? 'Stylus Only (palm rejection)'
        : 'Draw with Finger';

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.border, width: 1)),
      ),
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final showLabels = constraints.maxWidth >= 560;
            final showTitleIcon = onBackToLibrary == null || showLabels;
            return SizedBox(
              height: 52,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: <Widget>[
                    if (onBackToLibrary != null) ...<Widget>[
                      _ToolbarIconButton(
                        tooltip: 'Back to Library',
                        semanticLabel: 'Back to Library',
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          size: 18,
                        ),
                        isSelected: false,
                        enabled: true,
                        duration: duration,
                        colors: colors,
                        onTap: onBackToLibrary,
                      ),
                      const SizedBox(width: 4),
                    ],
                    if (showTitleIcon) ...<Widget>[
                      Icon(
                        Icons.edit_note_rounded,
                        color: colors.primary,
                        size: 24,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(
                                color: colors.textPrimary,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          if (hasPdfPages) ...<Widget>[
                            const SizedBox(width: 6),
                            _PdfBadge(colors: colors),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: AnimatedOpacity(
                        opacity: isSaving ? 1.0 : 0.0,
                        duration: duration,
                        child: isSaving
                            ? Tooltip(
                                message: 'Saving',
                                child: Semantics(
                                  liveRegion: true,
                                  label: 'Saving',
                                  child: Center(
                                    child: SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                    const SizedBox(width: 4),
                    if (onOpenPageOverview != null) ...<Widget>[
                      _ToolbarIconButton(
                        tooltip: 'Page Overview',
                        semanticLabel: 'Page Overview',
                        icon: const Icon(Icons.grid_view_rounded, size: 20),
                        isSelected: false,
                        enabled: true,
                        duration: duration,
                        colors: colors,
                        onTap: onOpenPageOverview,
                      ),
                      const SizedBox(width: 4),
                    ],
                    if (onExportPdf != null && onExportBackup != null) ...<Widget>[
                      _ExportMenuButton(
                        colors: colors,
                        onExportPdf: onExportPdf!,
                        onExportBackup: onExportBackup!,
                      ),
                      const SizedBox(width: 4),
                    ] else if (onExportBackup != null) ...<Widget>[
                      _ToolbarIconButton(
                        tooltip: 'Export Backup (.noteeiei.zip)',
                        semanticLabel: 'Export Backup (.noteeiei.zip)',
                        icon: const Icon(Icons.archive_outlined, size: 20),
                        isSelected: false,
                        enabled: true,
                        duration: duration,
                        colors: colors,
                        onTap: onExportBackup,
                      ),
                      const SizedBox(width: 4),
                    ] else if (onExportPdf != null) ...<Widget>[
                      _ToolbarIconButton(
                        tooltip: 'Export Flattened PDF (.pdf)',
                        semanticLabel: 'Export Flattened PDF (.pdf)',
                        icon: const Icon(
                          Icons.picture_as_pdf_outlined,
                          size: 20,
                        ),
                        isSelected: false,
                        enabled: true,
                        duration: duration,
                        colors: colors,
                        onTap: onExportPdf,
                      ),
                      const SizedBox(width: 4),
                    ],
                    _PillToggleButton(
                      tooltip: stylusTooltip,
                      semanticLabel: stylusTooltip,
                      isActive: stylusOnlyMode,
                      duration: duration,
                      onTap: onToggleStylusOnly,
                      colors: colors,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            stylusOnlyMode
                                ? Icons.draw_rounded
                                : Icons.touch_app_rounded,
                            size: 18,
                            color: stylusOnlyMode
                                ? colors.primary
                                : colors.textMuted,
                          ),
                          if (showLabels) ...<Widget>[
                            const SizedBox(width: 6),
                            Text(
                              stylusOnlyMode ? 'Stylus Only' : 'Finger Draw',
                              style: textTheme.labelMedium?.copyWith(
                                color: stylusOnlyMode
                                    ? colors.textPrimary
                                    : colors.textMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    _ToolbarIconButton(
                      tooltip: themeTooltip,
                      semanticLabel: themeTooltip,
                      icon: Icon(themeIcon, size: 20),
                      isSelected: false,
                      enabled: true,
                      duration: duration,
                      colors: colors,
                      onTap: onCycleThemeMode,
                    ),
                    const SizedBox(width: 4),
                    _ToolbarIconButton(
                      tooltip: 'Focus Mode',
                      semanticLabel: 'Focus Mode',
                      icon: const Icon(Icons.fullscreen_rounded, size: 22),
                      isSelected: focusMode,
                      enabled: true,
                      duration: duration,
                      colors: colors,
                      onTap: onToggleFocusMode,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Dockable Floating Pill Toolbar with pen, highlighter, eraser popover, swatches,
/// width presets, undo/redo, and dock position cycling.
class FloatingPillToolbar extends StatelessWidget {
  const FloatingPillToolbar({
    super.key,
    required this.state,
    required this.controller,
    required this.isEraserPopoverOpen,
    required this.onEraserPopoverChanged,
    this.onInsertImage,
  });

  final EditorSessionState state;
  final EditorController controller;
  final bool isEraserPopoverOpen;
  final ValueChanged<bool> onEraserPopoverChanged;
  final VoidCallback? onInsertImage;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<NoteEieiColors>()!;
    final duration = _motionDuration(context);
    final isHorizontal = state.toolbarDock == ToolbarDock.top;
    final showEraserPopover =
        isEraserPopoverOpen && state.activeTool == ToolType.eraser;

    final pill = _buildPill(
      context: context,
      colors: colors,
      duration: duration,
      isHorizontal: isHorizontal,
    );

    if (!showEraserPopover) {
      return pill;
    }

    final popover = _EraserPopover(
      state: state,
      controller: controller,
      colors: colors,
      duration: duration,
    );

    return switch (state.toolbarDock) {
      ToolbarDock.top => Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            pill,
            const SizedBox(height: 8),
            popover,
          ],
        ),
      ToolbarDock.left => Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            pill,
            const SizedBox(width: 8),
            popover,
          ],
        ),
      ToolbarDock.right => Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            popover,
            const SizedBox(width: 8),
            pill,
          ],
        ),
    };
  }

  Widget _buildPill({
    required BuildContext context,
    required NoteEieiColors colors,
    required Duration duration,
    required bool isHorizontal,
  }) {
    final isFountain = state.activeTool == ToolType.pen &&
        state.activePenKind == PenKind.fountain;
    final isBallpoint = state.activeTool == ToolType.pen &&
        state.activePenKind == PenKind.ballpoint;
    final isHighlighter = state.activeTool == ToolType.highlighter;
    final isHighlighterPalette = listEquals(
      state.colorPresets,
      EditorController.defaultHighlighterColors,
    );
    final isEraser = state.activeTool == ToolType.eraser;
    final isLasso = state.activeTool == ToolType.lasso;
    final isTextBox = state.activeTool == ToolType.textBox;
    final isImage = state.activeTool == ToolType.image;
    final isDrawingTool =
        state.activeTool == ToolType.pen ||
        state.activeTool == ToolType.highlighter;

    final dockIcon = switch (state.toolbarDock) {
      ToolbarDock.top => Icons.align_vertical_top_rounded,
      ToolbarDock.left => Icons.align_horizontal_left_rounded,
      ToolbarDock.right => Icons.align_horizontal_right_rounded,
    };

    final dockSemantic = switch (state.toolbarDock) {
      ToolbarDock.top => 'Cycle Toolbar Dock (currently Top)',
      ToolbarDock.left => 'Cycle Toolbar Dock (currently Left)',
      ToolbarDock.right => 'Cycle Toolbar Dock (currently Right)',
    };

    final undoButton = _ToolbarIconButton(
      tooltip: 'Undo',
      semanticLabel: 'Undo',
      icon: const Icon(Icons.undo_rounded, size: 20),
      isSelected: false,
      enabled: state.canUndo,
      duration: duration,
      colors: colors,
      onTap: state.canUndo ? controller.undo : null,
    );
    final redoButton = _ToolbarIconButton(
      tooltip: 'Redo',
      semanticLabel: 'Redo',
      icon: const Icon(Icons.redo_rounded, size: 20),
      isSelected: false,
      enabled: state.canRedo,
      duration: duration,
      colors: colors,
      onTap: state.canRedo ? controller.redo : null,
    );
    final toolButtons = <Widget>[
      _ToolbarIconButton(
        tooltip: 'Fountain Pen',
        semanticLabel: 'Fountain Pen',
        icon: const Icon(Icons.history_edu_rounded, size: 20),
        isSelected: isFountain,
        enabled: true,
        duration: duration,
        colors: colors,
        onTap: () {
          onEraserPopoverChanged(false);
          controller.selectPenKind(PenKind.fountain);
        },
      ),
      _ToolbarIconButton(
        tooltip: 'Ballpoint Pen',
        semanticLabel: 'Ballpoint Pen',
        icon: const Icon(Icons.edit_rounded, size: 20),
        isSelected: isBallpoint,
        enabled: true,
        duration: duration,
        colors: colors,
        onTap: () {
          onEraserPopoverChanged(false);
          controller.selectPenKind(PenKind.ballpoint);
        },
      ),
      _ToolbarIconButton(
        tooltip: 'Highlighter',
        semanticLabel: 'Highlighter',
        icon: const Icon(Icons.border_color_rounded, size: 19),
        isSelected: isHighlighter,
        enabled: true,
        duration: duration,
        colors: colors,
        onTap: () {
          onEraserPopoverChanged(false);
          controller.selectTool(ToolType.highlighter);
        },
      ),
      _ToolbarIconButton(
        tooltip: 'Eraser',
        semanticLabel: 'Eraser',
        icon: _EraserVectorIcon(
          color: isEraser ? colors.primary : colors.textPrimary,
        ),
        isSelected: isEraser,
        enabled: true,
        duration: duration,
        colors: colors,
        onTap: () {
          if (isEraser) {
            onEraserPopoverChanged(!isEraserPopoverOpen);
          } else {
            onEraserPopoverChanged(false);
            controller.selectTool(ToolType.eraser);
          }
        },
      ),
      _ToolbarIconButton(
        tooltip: 'Lasso',
        semanticLabel: 'Lasso',
        icon: _LassoVectorIcon(
          color: isLasso ? colors.primary : colors.textPrimary,
        ),
        isSelected: isLasso,
        enabled: true,
        duration: duration,
        colors: colors,
        onTap: () {
          onEraserPopoverChanged(false);
          controller.selectTool(ToolType.lasso);
        },
      ),
      _ToolbarIconButton(
        tooltip: 'Text Box',
        semanticLabel: 'Text Box',
        icon: const Icon(Icons.text_fields_rounded, size: 20),
        isSelected: isTextBox,
        enabled: true,
        duration: duration,
        colors: colors,
        onTap: () {
          onEraserPopoverChanged(false);
          controller.selectTool(ToolType.textBox);
        },
      ),
      _ToolbarIconButton(
        tooltip: 'Insert Image',
        semanticLabel: 'Insert Image',
        icon: const Icon(Icons.add_photo_alternate_outlined, size: 20),
        isSelected: isImage,
        enabled: true,
        duration: duration,
        colors: colors,
        onTap: () {
          onEraserPopoverChanged(false);
          controller.selectTool(ToolType.image);
          onInsertImage?.call();
        },
      ),
    ];
    final swatchButtons = <Widget>[
      for (var i = 0; i < state.colorPresets.length; i++)
        _ColorSwatchButton(
          colorArgb: state.colorPresets[i],
          isSelected:
              state.selectedColorArgb == state.colorPresets[i] && isDrawingTool,
          tooltip: isHighlighterPalette
              ? 'Highlighter Color ${i + 1}'
              : 'Ink Color ${i + 1}',
          duration: duration,
          colors: colors,
          onTap: () {
            onEraserPopoverChanged(false);
            controller.selectColor(state.colorPresets[i]);
          },
        ),
    ];
    final widthButtons = <Widget>[
      for (var i = 0; i < state.widthPresets.length; i++)
        _WidthDotButton(
          widthPt: state.widthPresets[i],
          dotDiameter: 5.0 + i * 4.0,
          isSelected:
              state.strokeWidthPt == state.widthPresets[i] && isDrawingTool,
          duration: duration,
          colors: colors,
          onTap: () {
            onEraserPopoverChanged(false);
            controller.selectWidth(state.widthPresets[i]);
          },
        ),
    ];
    final dockButton = _ToolbarIconButton(
      tooltip: 'Cycle Toolbar Dock',
      semanticLabel: dockSemantic,
      icon: Icon(dockIcon, size: 20),
      isSelected: false,
      enabled: true,
      duration: duration,
      colors: colors,
      onTap: controller.cycleToolbarDock,
    );

    final Widget content = isHorizontal
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                undoButton,
                redoButton,
                _PillDivider(isHorizontal: true, colors: colors),
                ...toolButtons,
                _PillDivider(isHorizontal: true, colors: colors),
                ...swatchButtons,
                _PillDivider(isHorizontal: true, colors: colors),
                ...widthButtons,
                _PillDivider(isHorizontal: true, colors: colors),
                dockButton,
              ],
            ),
          )
        : SingleChildScrollView(
            scrollDirection: Axis.vertical,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: toolButtons,
                ),
                Container(
                  width: 1,
                  height: 360,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  color: colors.border,
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    undoButton,
                    redoButton,
                    _PillDivider(isHorizontal: false, colors: colors),
                    ...swatchButtons,
                    _PillDivider(isHorizontal: false, colors: colors),
                    ...widthButtons,
                    _PillDivider(isHorizontal: false, colors: colors),
                    dockButton,
                  ],
                ),
              ],
            ),
          );

    final shadowColor = Theme.of(context).shadowColor;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: shadowColor.withValues(alpha: 0.10),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.pillBackground,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colors.border, width: 1),
            ),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}

class _EraserPopover extends StatelessWidget {
  const _EraserPopover({
    required this.state,
    required this.controller,
    required this.colors,
    required this.duration,
  });

  final EditorSessionState state;
  final EditorController controller;
  final NoteEieiColors colors;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final shadowColor = theme.shadowColor;
    final radius = state.eraserRadiusPt.clamp(
      EditorController.minEraserRadiusPt,
      EditorController.maxEraserRadiusPt,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: shadowColor.withValues(alpha: 0.12),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            width: 228,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.pillBackground,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.border, width: 1),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'Eraser Mode',
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    Text(
                      '${radius.round()} pt',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _ModeSegmentButton(
                        label: 'Stroke',
                        isSelected: state.eraserMode == EraserMode.stroke,
                        colors: colors,
                        duration: duration,
                        onTap: () =>
                            controller.selectEraserMode(EraserMode.stroke),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _ModeSegmentButton(
                        label: 'Partial',
                        isSelected: state.eraserMode == EraserMode.partial,
                        colors: colors,
                        duration: duration,
                        onTap: () =>
                            controller.selectEraserMode(EraserMode.partial),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: _kMinTouchTarget),
                  child: Semantics(
                    label: 'Eraser Radius',
                    value: '${radius.round()} points',
                    child: Slider(
                      min: EditorController.minEraserRadiusPt,
                      max: EditorController.maxEraserRadiusPt,
                      divisions: 32,
                      value: radius,
                      onChanged: controller.setEraserRadius,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeSegmentButton extends StatelessWidget {
  const _ModeSegmentButton({
    required this.label,
    required this.isSelected,
    required this.colors,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final NoteEieiColors colors;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: isSelected,
      label: '$label eraser mode',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: AnimatedContainer(
            duration: duration,
            height: _kMinTouchTarget,
            constraints: const BoxConstraints(
              minWidth: _kMinTouchTarget,
              minHeight: _kMinTouchTarget,
            ),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isSelected ? colors.primarySoft : colors.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected ? colors.primary : colors.border,
                width: isSelected ? 1.5 : 1,
              ),
            ),
            child: Text(
              label,
              style: textTheme.labelMedium?.copyWith(
                color: isSelected ? colors.textPrimary : colors.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExportMenuButton extends StatelessWidget {
  const _ExportMenuButton({
    required this.colors,
    required this.onExportPdf,
    required this.onExportBackup,
  });

  final NoteEieiColors colors;
  final VoidCallback onExportPdf;
  final VoidCallback onExportBackup;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: _kMinTouchTarget,
        minHeight: _kMinTouchTarget,
      ),
      child: PopupMenuButton<_ExportMenuAction>(
        tooltip: 'Export & Backup',
        constraints: const BoxConstraints(minWidth: 240, maxWidth: 420),
        color: colors.surface,
        popUpAnimationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.border, width: 1),
        ),
        style: IconButton.styleFrom(
          minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: Icon(
          Icons.ios_share_rounded,
          size: 20,
          color: colors.textPrimary,
        ),
        onSelected: (action) {
          switch (action) {
            case _ExportMenuAction.exportPdf:
              onExportPdf();
            case _ExportMenuAction.exportBackup:
              onExportBackup();
          }
        },
        itemBuilder: (context) => <PopupMenuEntry<_ExportMenuAction>>[
          PopupMenuItem<_ExportMenuAction>(
            value: _ExportMenuAction.exportPdf,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.picture_as_pdf_outlined,
                  size: 18,
                  color: colors.textPrimary,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Export Flattened PDF (.pdf)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem<_ExportMenuAction>(
            value: _ExportMenuAction.exportBackup,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.archive_outlined,
                  size: 18,
                  color: colors.textPrimary,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Export Backup (.noteeiei.zip)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PdfBadge extends StatelessWidget {
  const _PdfBadge({required this.colors});

  final NoteEieiColors colors;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      label: 'PDF notebook',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: colors.primarySoft,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: colors.primary, width: 1),
        ),
        child: Text(
          'PDF',
          style: textTheme.labelSmall?.copyWith(
            color: colors.textPrimary,
            fontWeight: FontWeight.w700,
            fontSize: 10,
            letterSpacing: 0.4,
          ),
        ),
      ),
    );
  }
}

class _PillDivider extends StatelessWidget {
  const _PillDivider({
    required this.isHorizontal,
    required this.colors,
  });

  final bool isHorizontal;
  final NoteEieiColors colors;

  @override
  Widget build(BuildContext context) {
    return isHorizontal
        ? Container(
            width: 1,
            height: 24,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            color: colors.border,
          )
        : Container(
            width: 24,
            height: 1,
            margin: const EdgeInsets.symmetric(vertical: 4),
            color: colors.border,
          );
  }
}

class _PillToggleButton extends StatelessWidget {
  const _PillToggleButton({
    required this.tooltip,
    required this.semanticLabel,
    required this.isActive,
    required this.duration,
    required this.onTap,
    required this.colors,
    required this.child,
  });

  final String tooltip;
  final String semanticLabel;
  final bool isActive;
  final Duration duration;
  final VoidCallback onTap;
  final NoteEieiColors colors;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      toggled: isActive,
      label: semanticLabel,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: AnimatedContainer(
              duration: duration,
              height: _kMinTouchTarget,
              constraints: const BoxConstraints(
                minWidth: _kMinTouchTarget,
                minHeight: _kMinTouchTarget,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isActive ? colors.primarySoft : colors.surfaceAlt,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isActive ? colors.primary : colors.border,
                  width: 1,
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarIconButton extends StatelessWidget {
  const _ToolbarIconButton({
    required this.tooltip,
    required this.semanticLabel,
    required this.icon,
    required this.isSelected,
    required this.enabled,
    required this.duration,
    required this.colors,
    required this.onTap,
  });

  final String tooltip;
  final String semanticLabel;
  final Widget icon;
  final bool isSelected;
  final bool enabled;
  final Duration duration;
  final NoteEieiColors colors;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final iconColor = !enabled
        ? colors.textMuted.withValues(alpha: 0.4)
        : isSelected
            ? colors.primary
            : colors.textPrimary;

    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      selected: isSelected,
      label: semanticLabel,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: enabled ? onTap : null,
            child: AnimatedContainer(
              duration: duration,
              width: _kMinTouchTarget,
              height: _kMinTouchTarget,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isSelected ? colors.primarySoft : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isSelected ? colors.primary : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: IconTheme(
                data: IconThemeData(color: iconColor, size: 20),
                child: icon,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorSwatchButton extends StatelessWidget {
  const _ColorSwatchButton({
    required this.colorArgb,
    required this.isSelected,
    required this.tooltip,
    required this.duration,
    required this.colors,
    required this.onTap,
  });

  final int colorArgb;
  final bool isSelected;
  final String tooltip;
  final Duration duration;
  final NoteEieiColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final swatchColor = Color(colorArgb).withValues(alpha: 1.0);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final unselectedBorderColor = isDark ? colors.textMuted : colors.border;
    return Semantics(
      container: true,
      button: true,
      selected: isSelected,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: SizedBox(
              width: _kMinTouchTarget,
              height: _kMinTouchTarget,
              child: Center(
                child: AnimatedContainer(
                  duration: duration,
                  width: 24,
                  height: 24,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected ? colors.primary : unselectedBorderColor,
                      width: isSelected ? 2 : 1,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: swatchColor,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WidthDotButton extends StatelessWidget {
  const _WidthDotButton({
    required this.widthPt,
    required this.dotDiameter,
    required this.isSelected,
    required this.duration,
    required this.colors,
    required this.onTap,
  });

  final double widthPt;
  final double dotDiameter;
  final bool isSelected;
  final Duration duration;
  final NoteEieiColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = 'Stroke Width ${widthPt.toStringAsFixed(1)} pt';
    return Semantics(
      container: true,
      button: true,
      selected: isSelected,
      label: label,
      child: Tooltip(
        message: label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: AnimatedContainer(
              duration: duration,
              width: _kMinTouchTarget,
              height: _kMinTouchTarget,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isSelected ? colors.primarySoft : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isSelected ? colors.primary : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: Container(
                width: dotDiameter,
                height: dotDiameter,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected ? colors.primary : colors.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EraserVectorIcon extends StatelessWidget {
  const _EraserVectorIcon({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 20,
      height: 20,
      child: CustomPaint(painter: _EraserIconPainter(color: color)),
    );
  }
}

class _EraserIconPainter extends CustomPainter {
  const _EraserIconPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.save();
    canvas.translate(size.width * 0.5, size.height * 0.5);
    canvas.rotate(-0.68);
    final body = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-7.5, -4.5, 15.0, 9.0),
      const Radius.circular(2.0),
    );
    canvas.drawRRect(body, stroke);
    canvas.drawLine(const Offset(-1.5, -4.5), const Offset(-1.5, 4.5), stroke);
    canvas.restore();

    canvas.drawLine(
      Offset(size.width * 0.42, size.height * 0.84),
      Offset(size.width * 0.88, size.height * 0.84),
      stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _EraserIconPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

class _LassoVectorIcon extends StatelessWidget {
  const _LassoVectorIcon({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 20,
      height: 20,
      child: CustomPaint(painter: _LassoVectorIconPainter(color: color)),
    );
  }
}

class _LassoVectorIconPainter extends CustomPainter {
  const _LassoVectorIconPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final rect = Rect.fromLTWH(
      size.width * 0.14,
      size.height * 0.18,
      size.width * 0.72,
      size.height * 0.54,
    );
    final ovalPath = Path()..addOval(rect);
    for (final metric in ovalPath.computeMetrics()) {
      var distance = 0.0;
      const dashLen = 3.2;
      const gapLen = 2.6;
      while (distance < metric.length) {
        final end = (distance + dashLen).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), strokePaint);
        distance += dashLen + gapLen;
      }
    }

    final knotCenter = Offset(size.width * 0.32, size.height * 0.72);
    canvas.drawCircle(
      knotCenter,
      2.0,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );
    canvas.drawLine(
      knotCenter,
      Offset(size.width * 0.24, size.height * 0.90),
      strokePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _LassoVectorIconPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'dart:ui' as ui show Image;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/page_elements.dart';
import '../../../core/theme/app_theme.dart';
import '../canvas/template_paper_painter.dart';
import '../state/editor_controller.dart';
import '../tools/lasso_engine.dart';
import '../tools/text_box_renderer.dart';

const double _kMinTouchTarget = 44.0;
const double _kHandleVisualSize = 10.0;

void _drawDashedPath(
  Canvas canvas,
  Path path,
  Paint paint, {
  double dashLength = 6.0,
  double gapLength = 4.5,
}) {
  for (final metric in path.computeMetrics()) {
    var distance = 0.0;
    while (distance < metric.length) {
      final end = (distance + dashLength).clamp(0.0, metric.length);
      canvas.drawPath(metric.extractPath(distance, end), paint);
      distance += dashLength + gapLength;
    }
  }
}

/// Live preview parameters while dragging or scaling a lasso selection.
class LassoDragPreview {
  const LassoDragPreview({
    required this.deltaPt,
    required this.scaleAnchorPt,
    required this.scaleFactor,
  });

  final Offset deltaPt;
  final Offset scaleAnchorPt;
  final double scaleFactor;

  bool get isActive => deltaPt != Offset.zero || (scaleFactor - 1.0).abs() > 1e-4;
}

/// Paints the active freehand lasso polygon or the dashed selection marquee +
/// live-transformed elements during a drag/scale gesture.
class LassoOverlayPainter extends CustomPainter {
  const LassoOverlayPainter({
    required this.pageContent,
    required this.activePathPt,
    required this.selection,
    required this.preview,
    required this.scale,
    required this.accentColor,
    required this.fillColor,
    required this.decodedImages,
    required this.placeholderBorderColor,
  });

  final PageContent pageContent;
  final List<Offset> activePathPt;
  final LassoSelection? selection;
  final LassoDragPreview? preview;
  final double scale;
  final Color accentColor;
  final Color fillColor;
  final Map<String, ui.Image> decodedImages;
  final Color placeholderBorderColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (!scale.isFinite || scale <= 0) return;

    canvas.save();
    canvas.scale(scale, scale);

    if (activePathPt.length >= 2) {
      final path = Path()..moveTo(activePathPt.first.dx, activePathPt.first.dy);
      for (var i = 1; i < activePathPt.length; i++) {
        path.lineTo(activePathPt[i].dx, activePathPt[i].dy);
      }
      if (activePathPt.length >= 3) {
        path.close();
        canvas.drawPath(
          path,
          Paint()
            ..color = fillColor
            ..style = PaintingStyle.fill,
        );
      }
      _drawDashedPath(
        canvas,
        path,
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 / scale
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
        dashLength: 6.0 / scale,
        gapLength: 4.0 / scale,
      );
      canvas.restore();
      return;
    }

    final sel = selection;
    if (sel != null && sel.isNotEmpty) {
      var marqueeRect = sel.boundsPt;
      final drag = preview;
      if (drag != null && drag.isActive) {
        const engine = LassoEngine();
        var content = pageContent;
        var nextSel = sel;
        if (drag.deltaPt != Offset.zero) {
          (content, nextSel) = engine.translate(content, nextSel, drag.deltaPt);
        } else if ((drag.scaleFactor - 1.0).abs() > 1e-4) {
          (content, nextSel) = engine.scale(
            content,
            nextSel,
            anchorPt: drag.scaleAnchorPt,
            scaleFactor: drag.scaleFactor,
          );
        }
        marqueeRect = nextSel.boundsPt;
        _paintSelectedSubset(canvas, content, nextSel);
      }

      if (!marqueeRect.isEmpty) {
        final expanded = marqueeRect.inflate(4.0 / scale);
        final rectPath = Path()..addRect(expanded);
        canvas.drawPath(
          rectPath,
          Paint()
            ..color = fillColor
            ..style = PaintingStyle.fill,
        );
        _drawDashedPath(
          canvas,
          rectPath,
          Paint()
            ..color = accentColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6 / scale,
          dashLength: 6.0 / scale,
          gapLength: 4.0 / scale,
        );
      }
    }

    canvas.restore();
  }

  void _paintSelectedSubset(
    Canvas canvas,
    PageContent content,
    LassoSelection sel,
  ) {
    final highlightStrokes = content.strokes
        .where(
          (s) =>
              sel.strokeIds.contains(s.id) &&
              s.toolType == ToolType.highlighter,
        )
        .toList(growable: false);
    final highlightShapes = content.shapes
        .where((s) => sel.shapeIds.contains(s.id) && s.isHighlighter)
        .toList(growable: false);
    if (highlightStrokes.isNotEmpty || highlightShapes.isNotEmpty) {
      final bounds = sel.boundsPt.inflate(24.0);
      canvas.saveLayer(bounds, Paint()..blendMode = BlendMode.multiply);
      for (final s in highlightStrokes) {
        CommittedPageRenderer.paintHighlighterStroke(canvas, s);
      }
      for (final s in highlightShapes) {
        CommittedPageRenderer.paintShape(canvas, s, isHighlighter: true);
      }
      canvas.restore();
    }
    for (final s in content.strokes) {
      if (sel.strokeIds.contains(s.id) && s.toolType == ToolType.pen) {
        CommittedPageRenderer.paintInkStroke(canvas, s);
      }
    }
    for (final s in content.shapes) {
      if (sel.shapeIds.contains(s.id) && !s.isHighlighter) {
        CommittedPageRenderer.paintShape(canvas, s, isHighlighter: false);
      }
    }
    for (final img in content.images) {
      if (sel.imageIds.contains(img.id)) {
        CommittedPageRenderer.paintImageElement(
          canvas,
          img,
          image: decodedImages[img.assetId],
          placeholderBorderColor: placeholderBorderColor,
        );
      }
    }
    for (final box in content.textBoxes) {
      if (sel.textBoxIds.contains(box.id)) {
        TextBoxRenderer.paint(canvas, box);
      }
    }
  }

  @override
  bool shouldRepaint(covariant LassoOverlayPainter oldDelegate) {
    return oldDelegate.pageContent != pageContent ||
        oldDelegate.activePathPt != activePathPt ||
        oldDelegate.selection != selection ||
        oldDelegate.preview?.deltaPt != preview?.deltaPt ||
        oldDelegate.preview?.scaleAnchorPt != preview?.scaleAnchorPt ||
        oldDelegate.preview?.scaleFactor != preview?.scaleFactor ||
        oldDelegate.scale != scale ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.fillColor != fillColor ||
        !identical(oldDelegate.decodedImages, decodedImages);
  }
}

/// Interactive drag-to-move, 4-corner scale handles, and floating action bar
/// for a single-page [LassoSelection].
class LassoSelectionOverlay extends StatefulWidget {
  const LassoSelectionOverlay({
    super.key,
    required this.selection,
    required this.pageOriginPx,
    required this.scale,
    required this.onPreviewChanged,
    required this.onMoveCommit,
    required this.onScaleCommit,
    required this.onRecolor,
    required this.onDuplicate,
    required this.onDelete,
    required this.onClear,
  });

  final LassoSelection selection;
  final Offset pageOriginPx;
  final double scale;
  final ValueChanged<LassoDragPreview?> onPreviewChanged;
  final ValueChanged<Offset> onMoveCommit;
  final void Function(Offset anchorPt, double scaleFactor) onScaleCommit;
  final ValueChanged<int> onRecolor;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onClear;

  @override
  State<LassoSelectionOverlay> createState() => _LassoSelectionOverlayState();
}

class _LassoSelectionOverlayState extends State<LassoSelectionOverlay> {
  bool _showRecolorPalette = false;
  Offset _dragDeltaPt = Offset.zero;
  Offset? _scaleAnchorPt;
  double _scaleFactor = 1.0;
  double? _scaleInitialDist;

  Rect get _effectiveBoundsPt {
    final base = widget.selection.boundsPt;
    if (_dragDeltaPt != Offset.zero) {
      return base.shift(_dragDeltaPt);
    }
    final anchor = _scaleAnchorPt;
    if (anchor != null && (_scaleFactor - 1.0).abs() > 1e-4) {
      Offset scalePt(Offset p) => Offset(
            anchor.dx + (p.dx - anchor.dx) * _scaleFactor,
            anchor.dy + (p.dy - anchor.dy) * _scaleFactor,
          );
      final tl = scalePt(base.topLeft);
      final br = scalePt(base.bottomRight);
      return Rect.fromPoints(tl, br);
    }
    return base;
  }

  void _emitPreview() {
    if (_dragDeltaPt != Offset.zero ||
        (_scaleAnchorPt != null && (_scaleFactor - 1.0).abs() > 1e-4)) {
      widget.onPreviewChanged(
        LassoDragPreview(
          deltaPt: _dragDeltaPt,
          scaleAnchorPt: _scaleAnchorPt ?? widget.selection.boundsPt.center,
          scaleFactor: _scaleFactor,
        ),
      );
    } else {
      widget.onPreviewChanged(null);
    }
  }

  void _finishMove() {
    final delta = _dragDeltaPt;
    setState(() {
      _dragDeltaPt = Offset.zero;
    });
    widget.onPreviewChanged(null);
    if (delta != Offset.zero) {
      widget.onMoveCommit(delta);
    }
  }

  void _startScale(Offset oppositeAnchorPt, Offset handleScreenPos) {
    final anchorScreen = widget.pageOriginPx + oppositeAnchorPt * widget.scale;
    setState(() {
      _dragDeltaPt = Offset.zero;
      _scaleAnchorPt = oppositeAnchorPt;
      _scaleFactor = 1.0;
      _scaleInitialDist = math.max(12.0, (handleScreenPos - anchorScreen).distance);
    });
    _emitPreview();
  }

  void _updateScale(Offset pointerScreenPos) {
    final anchorPt = _scaleAnchorPt;
    final initialDist = _scaleInitialDist;
    if (anchorPt == null || initialDist == null) return;
    final anchorScreen = widget.pageOriginPx + anchorPt * widget.scale;
    final currentDist = (pointerScreenPos - anchorScreen).distance;
    final nextFactor = (currentDist / initialDist)
        .clamp(LassoEngine.minScaleFactor, LassoEngine.maxScaleFactor);
    setState(() {
      _scaleFactor = nextFactor;
    });
    _emitPreview();
  }

  void _finishScale() {
    final anchor = _scaleAnchorPt;
    final factor = _scaleFactor;
    setState(() {
      _scaleAnchorPt = null;
      _scaleFactor = 1.0;
      _scaleInitialDist = null;
    });
    widget.onPreviewChanged(null);
    if (anchor != null && (factor - 1.0).abs() > 1e-3) {
      widget.onScaleCommit(anchor, factor);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<NoteEieiColors>()!;
    final shadowColor = Theme.of(context).shadowColor;
    final boundsPt = _effectiveBoundsPt;
    final rectPx = Rect.fromLTWH(
      widget.pageOriginPx.dx + boundsPt.left * widget.scale - 6,
      widget.pageOriginPx.dy + boundsPt.top * widget.scale - 6,
      math.max(_kMinTouchTarget, boundsPt.width * widget.scale + 12),
      math.max(_kMinTouchTarget, boundsPt.height * widget.scale + 12),
    );
    final rawCorners = <(Offset, Offset, String)>[
      (boundsPt.topLeft, boundsPt.bottomRight, 'Scale selection top left'),
      (boundsPt.topRight, boundsPt.bottomLeft, 'Scale selection top right'),
      (boundsPt.bottomLeft, boundsPt.topRight, 'Scale selection bottom left'),
      (boundsPt.bottomRight, boundsPt.topLeft, 'Scale selection bottom right'),
    ];

    final paletteColors = <int>[
      ...EditorController.defaultPenColors,
      colors.primary.toARGB32(),
    ];

    return Stack(
      children: <Widget>[
        // Drag-to-move region over selected elements.
        Positioned.fromRect(
          rect: rectPx,
          child: Semantics(
            label: 'Move selected elements',
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) {
                setState(() => _dragDeltaPt = Offset.zero);
                _emitPreview();
              },
              onPanUpdate: (details) {
                setState(() {
                  _dragDeltaPt += details.delta / widget.scale;
                });
                _emitPreview();
              },
              onPanEnd: (_) => _finishMove(),
              onPanCancel: _finishMove,
              child: const SizedBox.expand(),
            ),
          ),
        ),
        // Four >=44x44pt corner scale handles.
        for (final (cornerPt, oppositePt, label) in rawCorners)
          Positioned(
            left: widget.pageOriginPx.dx +
                cornerPt.dx * widget.scale -
                _kMinTouchTarget * 0.5,
            top: widget.pageOriginPx.dy +
                cornerPt.dy * widget.scale -
                _kMinTouchTarget * 0.5,
            width: _kMinTouchTarget,
            height: _kMinTouchTarget,
            child: _CornerHandle(
              label: label,
              colors: colors,
              onPanStart: (details) =>
                  _startScale(oppositePt, details.globalPosition),
              onPanUpdate: (details) => _updateScale(details.globalPosition),
              onPanEnd: _finishScale,
            ),
          ),
        // SafeArea-clamped floating action bar.
        Positioned(
          left: 16,
          right: 16,
          bottom: 72,
          child: SafeArea(
            top: false,
            child: Center(
              child: _FloatingActionPill(
                colors: colors,
                shadowColor: shadowColor,
                children: <Widget>[
                  if (widget.selection.hasRecolorableElements) ...<Widget>[
                    _OverlayIconButton(
                      tooltip: 'Recolor Selection',
                      icon: Icons.palette_outlined,
                      isSelected: _showRecolorPalette,
                      colors: colors,
                      onTap: () => setState(
                        () => _showRecolorPalette = !_showRecolorPalette,
                      ),
                    ),
                    if (_showRecolorPalette) ...<Widget>[
                      for (var i = 0; i < paletteColors.length; i++)
                        _OverlayColorDot(
                          colorArgb: paletteColors[i],
                          tooltip: 'Apply Color ${i + 1}',
                          colors: colors,
                          onTap: () => widget.onRecolor(paletteColors[i]),
                        ),
                    ],
                  ],
                  _OverlayIconButton(
                    tooltip: 'Duplicate Selection',
                    icon: Icons.copy_rounded,
                    colors: colors,
                    onTap: widget.onDuplicate,
                  ),
                  _OverlayIconButton(
                    tooltip: 'Delete Selection',
                    icon: Icons.delete_outline_rounded,
                    iconColor: colors.destructive,
                    colors: colors,
                    onTap: widget.onDelete,
                  ),
                  _OverlayIconButton(
                    tooltip: 'Clear Selection',
                    icon: Icons.close_rounded,
                    colors: colors,
                    onTap: widget.onClear,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Live in-place Text Box editor supporting Thai/Emoji input, drag-to-move,
/// width resizing, and box-wide formatting controls.
class TextBoxEditOverlay extends StatefulWidget {
  const TextBoxEditOverlay({
    super.key,
    required this.textBox,
    required this.pageSizePt,
    required this.pageOriginPx,
    required this.scale,
    required this.onChanged,
    required this.onCommit,
    required this.onDelete,
  });

  final TextElement textBox;
  final Size pageSizePt;
  final Offset pageOriginPx;
  final double scale;
  final ValueChanged<TextElement> onChanged;
  final VoidCallback onCommit;
  final VoidCallback onDelete;

  @override
  State<TextBoxEditOverlay> createState() => _TextBoxEditOverlayState();
}

class _TextBoxEditOverlayState extends State<TextBoxEditOverlay> {
  late final TextEditingController _textController;
  late final FocusNode _focusNode;
  late TextElement _latestBox;

  @override
  void initState() {
    super.initState();
    _latestBox = widget.textBox;
    _textController = TextEditingController(text: widget.textBox.text);
    _focusNode = FocusNode();
  }

  @override
  void didUpdateWidget(covariant TextBoxEditOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _latestBox = widget.textBox;
    if (oldWidget.textBox.id != widget.textBox.id ||
        _textController.text != widget.textBox.text) {
      final selection = _textController.selection;
      _textController.value = TextEditingValue(
        text: widget.textBox.text,
        selection: selection.isValid &&
                selection.end <= widget.textBox.text.length
            ? selection
            : TextSelection.collapsed(offset: widget.textBox.text.length),
      );
    }
  }

  void _emit(TextElement next) {
    _latestBox = next;
    widget.onChanged(next);
  }

  @override
  void dispose() {
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _stepFontSize(double deltaPt) {
    final next = (_latestBox.fontSizePt + deltaPt).clamp(8.0, 72.0);
    _emit(_latestBox.copyWith(fontSizePt: next));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<NoteEieiColors>()!;
    final textTheme = Theme.of(context).textTheme;
    final shadowColor = Theme.of(context).shadowColor;
    final box = widget.textBox;

    final leftPx = widget.pageOriginPx.dx + box.x * widget.scale;
    final topPx = widget.pageOriginPx.dy + box.y * widget.scale;
    final widthPx = math.max(60.0, box.widthPt * widget.scale);
    final fontSizePx = math.max(8.0, box.fontSizePt * widget.scale);

    final paletteColors = <int>[
      ...EditorController.defaultPenColors,
      colors.primary.toARGB32(),
    ];

    return Stack(
      children: <Widget>[
        // Top drag handle bar anchored immediately above the text box.
        Positioned(
          left: leftPx,
          top: topPx - 28,
          width: widthPx,
          height: _kMinTouchTarget,
          child: Semantics(
            label: 'Move Text Box',
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanUpdate: (details) {
                final deltaPt = details.delta / widget.scale;
                final maxX = math.max(0.0, widget.pageSizePt.width - box.widthPt);
                final maxY = math.max(0.0, widget.pageSizePt.height - 32.0);
                widget.onChanged(
                  box.copyWith(
                    x: (box.x + deltaPt.dx).clamp(0.0, maxX),
                    y: (box.y + deltaPt.dy).clamp(0.0, maxY),
                  ),
                );
              },
              child: Align(
                alignment: Alignment.topLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    size: 16,
                    color: colors.onPrimary,
                  ),
                ),
              ),
            ),
          ),
        ),
        // Editable multi-line TextField matching TextBoxRenderer metrics.
        Positioned(
          left: leftPx,
          top: topPx,
          width: widthPx,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.paperBase.withValues(alpha: 0.90),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: colors.primary, width: 1.5),
            ),
            child: TextField(
              key: ValueKey<String>('text_box_field_${box.id}'),
              controller: _textController,
              focusNode: _focusNode,
              autofocus: true,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textAlign: TextBoxRenderer.resolveTextAlign(box.textAlign),
              style: TextStyle(
                color: Color(box.colorArgb),
                fontSize: fontSizePx,
                fontWeight: box.isBold ? FontWeight.w700 : FontWeight.w400,
                fontStyle: box.isItalic ? FontStyle.italic : FontStyle.normal,
                height: 1.35,
              ),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: 'Type text...',
                hintStyle: TextStyle(
                  color: colors.textMuted,
                  fontSize: fontSizePx,
                ),
              ),
              onChanged: (value) => _emit(_latestBox.copyWith(text: value)),
            ),
          ),
        ),
        // Right-edge width resize handle (>=44x44pt).
        Positioned(
          left: leftPx + widthPx - _kMinTouchTarget * 0.5,
          top: topPx,
          width: _kMinTouchTarget,
          height: _kMinTouchTarget,
          child: Semantics(
            label: 'Resize Text Box Width',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) {
                final maxW = math.max(60.0, widget.pageSizePt.width - box.x);
                final nextW =
                    (box.widthPt + details.delta.dx / widget.scale)
                        .clamp(60.0, maxW);
                widget.onChanged(box.copyWith(widthPt: nextW));
              },
              child: Center(
                child: Container(
                  width: 8,
                  height: 24,
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: colors.primary, width: 1.5),
                  ),
                ),
              ),
            ),
          ),
        ),
        // Floating Box-wide Styling Bar.
        Positioned(
          left: 16,
          right: 16,
          bottom: 72,
          child: SafeArea(
            top: false,
            child: Center(
              child: _FloatingActionPill(
                colors: colors,
                shadowColor: shadowColor,
                children: <Widget>[
                  _OverlayIconButton(
                    tooltip: 'Decrease Font Size',
                    icon: Icons.remove_rounded,
                    colors: colors,
                    onTap: () => _stepFontSize(-2.0),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      '${box.fontSizePt.round()} pt',
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  _OverlayIconButton(
                    tooltip: 'Increase Font Size',
                    icon: Icons.add_rounded,
                    colors: colors,
                    onTap: () => _stepFontSize(2.0),
                  ),
                  _OverlayIconButton(
                    tooltip: 'Bold',
                    icon: Icons.format_bold_rounded,
                    isSelected: box.isBold,
                    colors: colors,
                    onTap: () =>
                        _emit(_latestBox.copyWith(isBold: !_latestBox.isBold)),
                  ),
                  _OverlayIconButton(
                    tooltip: 'Italic',
                    icon: Icons.format_italic_rounded,
                    isSelected: box.isItalic,
                    colors: colors,
                    onTap: () => _emit(
                      _latestBox.copyWith(isItalic: !_latestBox.isItalic),
                    ),
                  ),
                  _OverlayIconButton(
                    tooltip: 'Align Left',
                    icon: Icons.format_align_left_rounded,
                    isSelected: box.textAlign == 'left',
                    colors: colors,
                    onTap: () => _emit(_latestBox.copyWith(textAlign: 'left')),
                  ),
                  _OverlayIconButton(
                    tooltip: 'Align Center',
                    icon: Icons.format_align_center_rounded,
                    isSelected: box.textAlign == 'center',
                    colors: colors,
                    onTap: () =>
                        _emit(_latestBox.copyWith(textAlign: 'center')),
                  ),
                  _OverlayIconButton(
                    tooltip: 'Align Right',
                    icon: Icons.format_align_right_rounded,
                    isSelected: box.textAlign == 'right',
                    colors: colors,
                    onTap: () => _emit(_latestBox.copyWith(textAlign: 'right')),
                  ),
                  for (var i = 0; i < paletteColors.length; i++)
                    _OverlayColorDot(
                      colorArgb: paletteColors[i],
                      isSelected: box.colorArgb == paletteColors[i],
                      tooltip: 'Text Color ${i + 1}',
                      colors: colors,
                      onTap: () =>
                          _emit(_latestBox.copyWith(colorArgb: paletteColors[i])),
                    ),
                  _OverlayIconButton(
                    tooltip: 'Delete Text Box',
                    icon: Icons.delete_outline_rounded,
                    iconColor: colors.destructive,
                    colors: colors,
                    onTap: widget.onDelete,
                  ),
                  _OverlayIconButton(
                    tooltip: 'Done Editing Text',
                    icon: Icons.check_rounded,
                    iconColor: colors.primary,
                    colors: colors,
                    onTap: widget.onCommit,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Interactive drag, aspect-locked corner scale, and rotation overlay for a
/// selected [ImageElement].
class ImageTransformOverlay extends StatefulWidget {
  const ImageTransformOverlay({
    super.key,
    required this.imageElement,
    required this.decodedImage,
    required this.pageOriginPx,
    required this.scale,
    required this.onPreviewChanged,
    required this.onCommit,
    required this.onDuplicate,
    required this.onDelete,
    required this.onClear,
  });

  final ImageElement imageElement;
  final ui.Image? decodedImage;
  final Offset pageOriginPx;
  final double scale;
  final ValueChanged<ImageElement?> onPreviewChanged;
  final ValueChanged<ImageElement> onCommit;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onClear;

  @override
  State<ImageTransformOverlay> createState() => _ImageTransformOverlayState();
}

class _ImageTransformOverlayState extends State<ImageTransformOverlay> {
  ImageElement? _preview;
  double? _scaleStartDist;
  ImageElement? _scaleStartElement;
  double? _rotateStartAngle;
  double? _rotateStartRad;

  ImageElement get _effective => _preview ?? widget.imageElement;

  @override
  void didUpdateWidget(covariant ImageTransformOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageElement.id != widget.imageElement.id) {
      _preview = null;
    }
  }

  void _setPreview(ImageElement? next) {
    setState(() => _preview = next);
    widget.onPreviewChanged(next);
  }

  void _commitPreview() {
    final pending = _preview;
    setState(() {
      _preview = null;
      _scaleStartDist = null;
      _scaleStartElement = null;
      _rotateStartAngle = null;
      _rotateStartRad = null;
    });
    widget.onPreviewChanged(null);
    if (pending != null && pending != widget.imageElement) {
      widget.onCommit(pending);
    }
  }

  void _startCornerScale(Offset globalPos) {
    final current = _effective;
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final local = renderBox.globalToLocal(globalPos);
    final centerPx = widget.pageOriginPx + current.center * widget.scale;
    _scaleStartElement = current;
    _scaleStartDist = math.max(12.0, (local - centerPx).distance);
    _setPreview(current);
  }

  void _updateCornerScale(Offset globalPos) {
    final start = _scaleStartElement;
    final startDist = _scaleStartDist;
    if (start == null || startDist == null) return;
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final local = renderBox.globalToLocal(globalPos);
    final centerPx = widget.pageOriginPx + start.center * widget.scale;
    final currentDist = (local - centerPx).distance;
    final aspect = start.heightPt > 0 ? start.widthPt / start.heightPt : 1.0;
    final factor = (currentDist / startDist).clamp(0.2, 5.0);
    var nextW = start.widthPt * factor;
    var nextH = start.heightPt * factor;
    if (nextW < 24.0 || nextH < 24.0) {
      if (aspect >= 1.0) {
        nextH = 24.0;
        nextW = nextH * aspect;
      } else {
        nextW = 24.0;
        nextH = nextW / aspect;
      }
    }
    final c = start.center;
    _setPreview(
      start.copyWith(
        x: c.dx - nextW * 0.5,
        y: c.dy - nextH * 0.5,
        widthPt: nextW,
        heightPt: nextH,
      ),
    );
  }

  void _startRotate(Offset globalPos) {
    final current = _effective;
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final local = renderBox.globalToLocal(globalPos);
    final centerPx = widget.pageOriginPx + current.center * widget.scale;
    _rotateStartAngle = math.atan2(
      local.dy - centerPx.dy,
      local.dx - centerPx.dx,
    );
    _rotateStartRad = current.rotationRad;
    _setPreview(current);
  }

  void _updateRotate(Offset globalPos) {
    final startAngle = _rotateStartAngle;
    final startRad = _rotateStartRad;
    if (startAngle == null || startRad == null) return;
    final current = _effective;
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final local = renderBox.globalToLocal(globalPos);
    final centerPx = widget.pageOriginPx + current.center * widget.scale;
    final angle = math.atan2(
      local.dy - centerPx.dy,
      local.dx - centerPx.dx,
    );
    _setPreview(current.copyWith(rotationRad: startRad + (angle - startAngle)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<NoteEieiColors>()!;
    final shadowColor = Theme.of(context).shadowColor;
    final img = _effective;

    final centerPx = widget.pageOriginPx + img.center * widget.scale;
    final wPx = img.widthPt * widget.scale;
    final hPx = img.heightPt * widget.scale;
    final cosA = math.cos(img.rotationRad);
    final sinA = math.sin(img.rotationRad);
    Offset rotatedScreenPos(double dx, double dy) => Offset(
          centerPx.dx + dx * cosA - dy * sinA,
          centerPx.dy + dx * sinA + dy * cosA,
        );

    final corners = <(Offset, String)>[
      (rotatedScreenPos(-wPx * 0.5, -hPx * 0.5), 'Scale Image Top Left'),
      (rotatedScreenPos(wPx * 0.5, -hPx * 0.5), 'Scale Image Top Right'),
      (rotatedScreenPos(-wPx * 0.5, hPx * 0.5), 'Scale Image Bottom Left'),
      (rotatedScreenPos(wPx * 0.5, hPx * 0.5), 'Scale Image Bottom Right'),
    ];
    final rotateHandlePos = rotatedScreenPos(0, -hPx * 0.5 - 32.0);

    return Stack(
      children: <Widget>[
        // Rotated live image body & border.
        Positioned(
          left: centerPx.dx - wPx * 0.5,
          top: centerPx.dy - hPx * 0.5,
          width: wPx,
          height: hPx,
          child: Transform.rotate(
            angle: img.rotationRad,
            child: Semantics(
              label: 'Move Selected Image',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) {
                  final deltaPt = details.delta / widget.scale;
                  final curr = _effective;
                  _setPreview(
                    curr.copyWith(x: curr.x + deltaPt.dx, y: curr.y + deltaPt.dy),
                  );
                },
                onPanEnd: (_) => _commitPreview(),
                onPanCancel: _commitPreview,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: colors.primary, width: 1.5),
                  ),
                  child: _preview != null && widget.decodedImage != null
                      ? RawImage(
                          image: widget.decodedImage,
                          fit: BoxFit.fill,
                          filterQuality: FilterQuality.high,
                        )
                      : const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
        // Four aspect-locked >=44x44pt corner scale handles.
        for (final (pos, label) in corners)
          Positioned(
            left: pos.dx - _kMinTouchTarget * 0.5,
            top: pos.dy - _kMinTouchTarget * 0.5,
            width: _kMinTouchTarget,
            height: _kMinTouchTarget,
            child: _CornerHandle(
              label: label,
              colors: colors,
              onPanStart: (details) => _startCornerScale(details.globalPosition),
              onPanUpdate: (details) =>
                  _updateCornerScale(details.globalPosition),
              onPanEnd: _commitPreview,
            ),
          ),
        // Top rotation handle (>=44x44pt).
        Positioned(
          left: rotateHandlePos.dx - _kMinTouchTarget * 0.5,
          top: rotateHandlePos.dy - _kMinTouchTarget * 0.5,
          width: _kMinTouchTarget,
          height: _kMinTouchTarget,
          child: Semantics(
            label: 'Rotate Selected Image',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (details) => _startRotate(details.globalPosition),
              onPanUpdate: (details) => _updateRotate(details.globalPosition),
              onPanEnd: (_) => _commitPreview(),
              onPanCancel: _commitPreview,
              child: Center(
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: colors.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.primary, width: 1.5),
                  ),
                  child: Icon(
                    Icons.rotate_right_rounded,
                    size: 16,
                    color: colors.primary,
                  ),
                ),
              ),
            ),
          ),
        ),
        // Floating image action bar.
        Positioned(
          left: 16,
          right: 16,
          bottom: 72,
          child: SafeArea(
            top: false,
            child: Center(
              child: _FloatingActionPill(
                colors: colors,
                shadowColor: shadowColor,
                children: <Widget>[
                  _OverlayIconButton(
                    tooltip: 'Duplicate Image',
                    icon: Icons.copy_rounded,
                    colors: colors,
                    onTap: widget.onDuplicate,
                  ),
                  _OverlayIconButton(
                    tooltip: 'Reset Rotation',
                    icon: Icons.rotate_90_degrees_ccw_rounded,
                    colors: colors,
                    onTap: () => widget.onCommit(
                      widget.imageElement.copyWith(rotationRad: 0.0),
                    ),
                  ),
                  _OverlayIconButton(
                    tooltip: 'Delete Image',
                    icon: Icons.delete_outline_rounded,
                    iconColor: colors.destructive,
                    colors: colors,
                    onTap: widget.onDelete,
                  ),
                  _OverlayIconButton(
                    tooltip: 'Done Editing Image',
                    icon: Icons.check_rounded,
                    iconColor: colors.primary,
                    colors: colors,
                    onTap: widget.onClear,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CornerHandle extends StatelessWidget {
  const _CornerHandle({
    required this.label,
    required this.colors,
    required this.onPanStart,
    required this.onPanUpdate,
    required this.onPanEnd,
  });

  final String label;
  final NoteEieiColors colors;
  final GestureDragStartCallback onPanStart;
  final GestureDragUpdateCallback onPanUpdate;
  final VoidCallback onPanEnd;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: onPanStart,
        onPanUpdate: onPanUpdate,
        onPanEnd: (_) => onPanEnd(),
        onPanCancel: onPanEnd,
        child: Center(
          child: Container(
            width: _kHandleVisualSize,
            height: _kHandleVisualSize,
            decoration: BoxDecoration(
              color: colors.surface,
              shape: BoxShape.circle,
              border: Border.all(color: colors.primary, width: 2),
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingActionPill extends StatelessWidget {
  const _FloatingActionPill({
    required this.colors,
    required this.shadowColor,
    required this.children,
  });

  final NoteEieiColors colors;
  final Color shadowColor;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: shadowColor.withValues(alpha: 0.14),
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
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(mainAxisSize: MainAxisSize.min, children: children),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OverlayIconButton extends StatelessWidget {
  const _OverlayIconButton({
    required this.tooltip,
    required this.icon,
    required this.colors,
    required this.onTap,
    this.isSelected = false,
    this.iconColor,
  });

  final String tooltip;
  final IconData icon;
  final NoteEieiColors colors;
  final VoidCallback onTap;
  final bool isSelected;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    return Semantics(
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
            child: Container(
              width: _kMinTouchTarget,
              height: _kMinTouchTarget,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isSelected ? colors.primarySoft : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isSelected ? colors.primary : Colors.transparent,
                  width: 1.2,
                ),
              ),
              child: Icon(
                icon,
                size: 20,
                color: iconColor ??
                    (isSelected ? colors.primary : colors.textPrimary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OverlayColorDot extends StatelessWidget {
  const _OverlayColorDot({
    required this.colorArgb,
    required this.tooltip,
    required this.colors,
    required this.onTap,
    this.isSelected = false,
  });

  final int colorArgb;
  final String tooltip;
  final NoteEieiColors colors;
  final VoidCallback onTap;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final swatch = Color(colorArgb).withValues(alpha: 1.0);
    return Semantics(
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
                child: Container(
                  width: 22,
                  height: 22,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected ? colors.primary : colors.border,
                      width: isSelected ? 2 : 1,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: swatch,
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
